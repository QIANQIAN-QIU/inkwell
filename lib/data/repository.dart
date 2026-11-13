import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/zip.dart';
import '../models/models.dart';
import 'store.dart';

/// 纯粹的持久化层：不持状态，只读写磁盘。
class Repository {
  static const _libraryFile = 'library.json';
  static const _prefsFile = 'prefs.json';
  static const _statsFile = 'stats.json';
  static const _syncFile = 'sync.json';

  // ---------- 书库 ----------

  static Future<List<Book>> loadBooks() async {
    final j = await Store.readJson(_libraryFile);
    if (j == null) {
      final legacy = await _loadLegacyBooks();
      if (legacy.isNotEmpty) {
        await saveBooks(legacy);
        return legacy;
      }
      return [];
    }
    final books = ((j['books'] as List?) ?? const [])
        .map((e) => Book.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
    books.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return books;
  }

  /// 只写索引（书名/卷章结构），正文在各自文件里。
  static Future<void> saveBooks(List<Book> books) =>
      Store.writeJson(_libraryFile, {'version': 1, 'books': books.map((e) => e.toJson()).toList()});

  static Future<List<Book>> _loadLegacyBooks() async {
    // 兼容早期把书放在 books/<id>/meta.json 的布局
    final out = <Book>[];
    final d = Store.dir('books');
    if (!await d.exists()) return out;
    await for (final e in d.list()) {
      if (e is Directory) {
        final j = await Store.readJson('books/${e.path.split(Platform.pathSeparator).last}/meta.json');
        if (j != null && j['id'] != null) {
          try {
            out.add(Book.fromJson(j));
          } catch (_) {}
        }
      }
    }
    return out;
  }

  // ---------- 书内扩展资料 ----------

  static Future<BookExtras> loadExtras(String bookId) async {
    final j = await Store.readJson('books/$bookId/extras.json');
    if (j == null) return BookExtras();
    try {
      return BookExtras.fromJson(j);
    } catch (_) {
      return BookExtras();
    }
  }

  static Future<void> saveExtras(String bookId, BookExtras extras) =>
      Store.writeJson('books/$bookId/extras.json', extras.toJson());

  // ---------- 统计 / 偏好 / 同步 ----------

  static Future<StatsData> loadStats() async {
    final j = await Store.readJson(_statsFile);
    return j == null ? StatsData() : StatsData.fromJson(j);
  }

  static Future<void> saveStats(StatsData s) => Store.writeJson(_statsFile, s.toJson());

  static Future<EditorPrefs> loadPrefs() async {
    final j = await Store.readJson(_prefsFile);
    return j == null ? EditorPrefs() : EditorPrefs.fromJson(j);
  }

  static Future<void> savePrefs(EditorPrefs p) => Store.writeJson(_prefsFile, p.toJson());

  static Future<SyncConfig> loadSync() async {
    final j = await Store.readJson(_syncFile);
    if (j == null) return SyncConfig(deviceId: _newId());
    final c = SyncConfig.fromJson(j);
    if (c.deviceId.isEmpty) c.deviceId = _newId();
    return c;
  }

  static Future<void> saveSync(SyncConfig c) => Store.writeJson(_syncFile, c.toJson());

  // ---------- 草稿（崩溃/断电恢复） ----------

  /// 草稿与正文分开存放：
  /// 正文按 900ms 防抖落盘，草稿按更长间隔写一份，
  /// 两者都写失败的概率极低，用来兜住「写到一半进程没了」。
  static String _draftPath(String bookId, String chapterId) =>
      'drafts/${bookId}_$chapterId.txt';

  static Future<void> saveDraft(String bookId, String chapterId, String body) =>
      Store.writeText(_draftPath(bookId, chapterId), body);

  static Future<String?> loadDraft(String bookId, String chapterId) =>
      Store.readText(_draftPath(bookId, chapterId));

  static Future<void> clearDraft(String bookId, String chapterId) =>
      Store.deleteRelative(_draftPath(bookId, chapterId));

  /// 扫描残留草稿。正常退出时草稿会被清掉，
  /// 所以还能扫到的，基本就是上次异常退出的现场。
  static Future<List<DraftInfo>> listDrafts() async {
    final d = Store.dir('drafts');
    if (!await d.exists()) return const [];
    final out = <DraftInfo>[];
    await for (final e in d.list()) {
      if (e is! File || !e.path.endsWith('.txt')) continue;
      final name = e.path.split(Platform.pathSeparator).last;
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name;
      final sep = stem.indexOf('_');
      if (sep <= 0 || sep >= stem.length - 1) continue;
      try {
        final stat = await e.stat();
        final body = await e.readAsString();
        out.add(DraftInfo(
          bookId: stem.substring(0, sep),
          chapterId: stem.substring(sep + 1),
          savedAt: stat.modified,
          body: body,
        ));
      } catch (_) {
        // 单个草稿读不动不影响其它草稿
      }
    }
    out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return out;
  }

  // ---------- 备份 ----------

  /// 打包整个数据目录（含章节目录），返回生成的文件。
  static Future<File> createBackup({String tag = ''}) async {
    final files = await Store.allFiles();
    final entries = <String, List<int>>{};
    for (final f in files) {
      final rel = Store.rel(f);
      if (rel.startsWith('backups/')) continue;
      // 草稿是「未确认的现场」，不进备份也不参与同步，
      // 否则恢复旧备份时会把别的设备的半成品带进来。
      if (rel.startsWith('drafts/')) continue;
      entries[rel] = await f.readAsBytes();
    }
    final bytes = ZipUtil.pack(entries);
    final dir = await Store.backupDir();
    final name = 'inkwell-${nowStamp()}${tag.isEmpty ? '' : '-$tag'}.zip';
    final out = File('${dir.path}${Platform.pathSeparator}$name');
    await out.writeAsBytes(bytes, flush: true);
    return out;
  }

  /// 恢复：先备份当前数据，再覆盖解包。
  static Future<void> restoreFromZip(Uint8List bytes) async {
    final entries = ZipUtil.unpack(bytes);
    if (entries.isEmpty) throw const FormatException('备份文件为空');
    await createBackup(tag: 'before-restore');
    for (final e in entries.entries) {
      final path = e.key.replaceAll('..', '').replaceAll('\\', '/');
      if (path.isEmpty) continue;
      await Store.writeText(path, utf8.decode(e.value, allowMalformed: true));
    }
  }

  static Future<List<File>> listBackups() async {
    final d = await Store.backupDir();
    final files = await d
        .list()
        .where((e) => e is File && e.path.endsWith('.zip'))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  static Future<String> latestBackupName() async {
    final list = await listBackups();
    if (list.isEmpty) return '';
    return list.first.path.split(Platform.pathSeparator).last;
  }

  static String _newId() {
    final r = math.Random.secure();
    const chars = '0123456789abcdef';
    return List.generate(16, (_) => chars[r.nextInt(16)]).join();
  }

  static String newId() => _newId();
}

/// 一份残留草稿。用于启动时询问用户是否恢复。
class DraftInfo {
  const DraftInfo({
    required this.bookId,
    required this.chapterId,
    required this.savedAt,
    required this.body,
  });

  final String bookId;
  final String chapterId;
  final DateTime savedAt;
  final String body;

  int get length => body.length;

  /// 正文开头，用于让用户认出这是哪一章的哪一段。
  String get preview {
    final t = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 40 ? t : '${t.substring(0, 40)}…';
  }
}
