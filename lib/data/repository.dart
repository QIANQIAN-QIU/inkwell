import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/zip.dart';
import 'rich_text.dart';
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
    if (j == null) {
      final fresh = SyncConfig(deviceId: _newId());
      await saveSync(fresh);
      return fresh;
    }
    final c = SyncConfig.fromJson(j);
    if (c.deviceId.isEmpty) {
      // 设备标识一旦生成就要落盘，否则每次启动都换一个，
      // 远端快照的「是谁传的」就永远对不上。
      c.deviceId = _newId();
      await saveSync(c);
    }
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

  // ---------- 富文本样式（与正文分离） ----------

  static String _stylePath(String bookId, String chapterId) =>
      'books/$bookId/styles/$chapterId.json';

  static Future<List<RichSpan>> loadStyles(String bookId, String chapterId) async {
    final j = await Store.readJson(_stylePath(bookId, chapterId));
    if (j == null) return [];
    return RichSpan.listFromJson(j['spans'] as List?);
  }

  static Future<void> saveStyles(String bookId, String chapterId, List<RichSpan> spans) =>
      Store.writeJson(_stylePath(bookId, chapterId), {'v': 1, 'spans': RichSpan.listToJson(spans)});

  // ---------- 章节历史（本机时光机） ----------

  static const historyMaxVersions = 30;
  static const historyMinInterval = Duration(minutes: 3);

  static String _historyDir(String bookId, String chapterId) =>
      'history/$bookId/$chapterId';

  /// 按间隔留快照。
  ///
  /// 不在每次保存时都写：正文 900ms 就落一次盘，逐次留档会把磁盘打满，
  /// 也会让「历史」变成一堆只差几个字的版本。默认 3 分钟一份、每章最多 30 份。
  static Future<void> saveHistoryIfNeeded(
    String bookId,
    String chapterId,
    String body, {
    Duration minInterval = historyMinInterval,
    int maxVersions = historyMaxVersions,
    bool force = false,
  }) async {
    if (body.trim().isEmpty) return;
    final dir = Store.dir(_historyDir(bookId, chapterId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final files = await _historyFiles(bookId, chapterId);
    if (!force && files.isNotEmpty) {
      final newest = await files.first.lastModified();
      if (DateTime.now().difference(newest) < minInterval) return;
    }
    final stamp = DateTime.now().millisecondsSinceEpoch;
    await Store.writeText('${_historyDir(bookId, chapterId)}/$stamp.txt', body);
    final after = await _historyFiles(bookId, chapterId);
    for (var i = maxVersions; i < after.length; i++) {
      try {
        await after[i].delete();
      } catch (_) {}
    }
  }

  static Future<List<File>> _historyFiles(String bookId, String chapterId) async {
    final dir = Store.dir(_historyDir(bookId, chapterId));
    if (!await dir.exists()) return const [];
    final files = await dir
        .list()
        .where((e) => e is File && e.path.endsWith('.txt'))
        .cast<File>()
        .toList();
    // 文件名是毫秒时间戳，字符串倒序即时间倒序
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  static Future<List<HistoryEntry>> listHistory(String bookId, String chapterId) async {
    final files = await _historyFiles(bookId, chapterId);
    final out = <HistoryEntry>[];
    for (final f in files) {
      try {
        final at = await f.lastModified();
        final text = await f.readAsString();
        out.add(HistoryEntry(
          file: f,
          at: at,
          length: text.length,
          preview: HistoryEntry.previewOf(text),
        ));
      } catch (_) {}
    }
    return out;
  }

  static Future<String> readHistory(HistoryEntry entry) => entry.file.readAsString();

  static Future<void> deleteHistory(String bookId, String chapterId) =>
      Store.deleteDir(_historyDir(bookId, chapterId));

  // ---------- 备份 ----------

  /// 只属于本机、不进备份也不参与同步的东西。
  ///
  /// - `backups/`：备份里再塞备份，体积会指数增长；
  /// - `drafts/`：未确认的现场，带到另一台机器上只会制造假警报；
  /// - `history/`：章节历史是本机的「时光机」，多端同步会把两边的快照搅在一起；
  /// - `exports/`：导出的 TXT，随时能重新导出；
  /// - `trash/`：回收站，恢复语义只在产生它的那台机器上成立；
  /// - `sync.json` / `sync_history.json`：里面有服务器地址和密码，
  ///   绝不能跟着快照上传到云端。
  static const _localOnlyPrefixes = ['backups/', 'drafts/', 'history/', 'exports/', 'trash/'];
  static const _localOnlyFiles = {'sync.json', 'sync_history.json'};

  static bool isSyncedPath(String rel) {
    if (_localOnlyFiles.contains(rel)) return false;
    if (rel.endsWith('.corrupt') || rel.endsWith('.tmp')) return false;
    for (final p in _localOnlyPrefixes) {
      if (rel.startsWith(p)) return false;
    }
    return true;
  }

  /// 打包整个数据目录（含章节目录），返回生成的文件。
  static Future<File> createBackup({String tag = ''}) async {
    final files = await Store.allFiles();
    final entries = <String, List<int>>{};
    for (final f in files) {
      final rel = Store.rel(f);
      if (!isSyncedPath(rel)) continue;
      entries[rel] = await f.readAsBytes();
    }
    final bytes = ZipUtil.pack(entries);
    final dir = await Store.backupDir();
    final name = 'inkwell-${nowStamp()}${tag.isEmpty ? '' : '-$tag'}.zip';
    final out = File('${dir.path}${Platform.pathSeparator}$name');
    await out.writeAsBytes(bytes, flush: true);
    return out;
  }

  /// 同步用的快照：只含书稿与设定，不含凭据、历史、草稿。
  static Future<Uint8List> packForSync() async {
    final files = await Store.allFiles();
    final entries = <String, List<int>>{};
    for (final f in files) {
      final rel = Store.rel(f);
      if (!isSyncedPath(rel)) continue;
      entries[rel] = await f.readAsBytes();
    }
    return ZipUtil.pack(entries);
  }

  /// 快照里最新的修改时间。用于判断「本机在两次同步之间有没有动过」。
  static Future<DateTime?> newestSyncedWrite() async {
    DateTime? newest;
    for (final f in await Store.allFiles()) {
      if (!isSyncedPath(Store.rel(f))) continue;
      try {
        final m = (await f.stat()).modified;
        if (newest == null || m.isAfter(newest)) newest = m;
      } catch (_) {}
    }
    return newest;
  }

  /// 合并式同步：把快照当成"对方带来的书"，与本机书库取并集。
  ///
  /// 语义（下载 / 上传两侧共用同一份 apply，所以双向一致）：
  /// - 快照里没有的书：本机原样保留，绝不删除；
  /// - 两边都有的书（按 id）：以快照为准更新——这正是"只更改重复的书"；
  /// - 快照独有的书：新增到本机。
  ///
  /// 关键在 library.json 不能整包覆盖：它是所有书的索引，
  /// 直接写回去会让本机独有的书"目录还在、书库里消失"。所以按 id 合并。
  /// 动手前留一份 before-sync 备份，万一合并不满意还能回滚。
  static Future<void> applySync(Uint8List bytes) async {
    final entries = ZipUtil.unpack(bytes);
    if (entries.isEmpty) throw const FormatException('云端快照为空');
    if (!entries.containsKey('library.json')) {
      throw const FormatException('云端快照不完整（缺少 library.json）');
    }
    await createBackup(tag: 'before-sync');

    // 1) 合并书库索引：本机 + 快照按书 id 取并集，快照覆盖同 id 的书。
    await _mergeLibraryIndex(entries['library.json']!);

    // 2) 写入快照带来的全部文件：重复的书被覆盖更新，新的书被加入。
    //    本机独有的书目录不碰，所以不会消失。
    for (final e in entries.entries) {
      final path = e.key.replaceAll('..', '').replaceAll('\\', '/');
      if (path.isEmpty) continue;
      if (!isSyncedPath(path)) continue; // 防御：绝不写入凭据类文件
      if (path == _libraryFile) continue; // library.json 已在第 1 步合并
      await Store.writeBytes(path, e.value);
    }
  }

  /// 把快照里的 library.json 与本机现有索引按书 id 合并。
  /// 快照里的书覆盖同 id 的本地书（更新重复的书），本地独有的书保留。
  static Future<void> _mergeLibraryIndex(List<int> incomingBytes) async {
    List<dynamic> parseBooks(Map<String, dynamic>? j) {
      if (j == null) return const [];
      final v = j['books'];
      return v is List ? v : const [];
    }

    Map<String, dynamic>? localJson;
    final localRaw = await Store.readText(_libraryFile);
    if (localRaw != null && localRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(localRaw);
        if (decoded is Map) localJson = decoded.cast<String, dynamic>();
      } catch (_) {}
    }
    final incoming = jsonDecode(utf8.decode(incomingBytes));
    final incomingJson = incoming is Map ? incoming.cast<String, dynamic>() : <String, dynamic>{};

    // id -> 书；先放本机，再用快照覆盖，得到并集且快照优先。
    final merged = <String, dynamic>{};
    for (final item in parseBooks(localJson)) {
      if (item is! Map) continue;
      final id = item['id']?.toString();
      if (id != null && id.isNotEmpty) merged[id] = item;
    }
    for (final item in parseBooks(incomingJson)) {
      if (item is! Map) continue;
      final id = item['id']?.toString();
      if (id != null && id.isNotEmpty) merged[id] = item;
    }

    final books = merged.values.toList()
      ..sort((a, b) {
        final ta = (a is Map ? a['updatedAt'] : null)?.toString() ?? '';
        final tb = (b is Map ? b['updatedAt'] : null)?.toString() ?? '';
        return tb.compareTo(ta);
      });
    await Store.writeJson(_libraryFile, {
      'version': (incomingJson['version'] is num)
          ? (incomingJson['version'] as num).toInt()
          : 1,
      'books': books,
    });
  }

  /// 从本机备份文件回滚。与同步的差别是：备份里可能包含凭据，
  /// 但这里只覆盖、不删除，凭据类文件依旧以当前配置为准。
  static Future<void> restoreFromZip(Uint8List bytes) async {
    final entries = ZipUtil.unpack(bytes);
    if (entries.isEmpty) throw const FormatException('备份文件为空');
    await createBackup(tag: 'before-restore');
    for (final e in entries.entries) {
      final path = e.key.replaceAll('..', '').replaceAll('\\', '/');
      if (path.isEmpty) continue;
      await Store.writeBytes(path, e.value);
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

/// 一份章节历史快照。
class HistoryEntry {
  const HistoryEntry({
    required this.file,
    required this.at,
    required this.length,
    required this.preview,
  });

  final File file;
  final DateTime at;
  final int length;
  final String preview;

  static String previewOf(String text) {
    final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 50 ? t : '${t.substring(0, 50)}…';
  }
}
