import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import 'store.dart';

/// 回收站里的一条记录。
///
/// 章节正文单独落一个 txt，书籍则整目录搬进 `trash/books/`；
/// 索引只存元信息，避免一个几万字的 JSON 在每次删除时被整体重写。
class TrashEntry {
  const TrashEntry({
    required this.id,
    required this.kind,
    required this.deletedAt,
    required this.bookId,
    required this.bookTitle,
    this.volumeId = '',
    this.volumeTitle = '',
    this.chapterId = '',
    this.chapterTitle = '',
    this.words = 0,
    this.bookJson,
  });

  final String id;

  /// chapter | book
  final String kind;
  final DateTime deletedAt;
  final String bookId;
  final String bookTitle;
  final String volumeId;
  final String volumeTitle;
  final String chapterId;
  final String chapterTitle;
  final int words;

  /// 删书时把整本书的结构存下来，恢复时不用猜卷章关系。
  final String? bookJson;

  bool get isBook => kind == 'book';

  String get label => isBook ? bookTitle : chapterTitle;

  String get subtitle => isBook
      ? '$bookTitle · ${_wordsLabel(words)}'
      : '$bookTitle${volumeTitle.isEmpty ? '' : ' · $volumeTitle'} · ${_wordsLabel(words)}';

  static String _wordsLabel(int n) => n >= 10000
      ? '${(n / 10000).toStringAsFixed(1)} 万字'
      : '$n 字';

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'deletedAt': deletedAt.toIso8601String(),
        'bookId': bookId,
        'bookTitle': bookTitle,
        'volumeId': volumeId,
        'volumeTitle': volumeTitle,
        'chapterId': chapterId,
        'chapterTitle': chapterTitle,
        'words': words,
        'bookJson': bookJson,
      };

  factory TrashEntry.fromJson(Map<String, dynamic> j) => TrashEntry(
        id: (j['id'] ?? '') as String,
        kind: (j['kind'] ?? 'chapter') as String,
        deletedAt: DateTime.tryParse((j['deletedAt'] ?? '') as String) ?? DateTime.now(),
        bookId: (j['bookId'] ?? '') as String,
        bookTitle: (j['bookTitle'] ?? '') as String,
        volumeId: (j['volumeId'] ?? '') as String,
        volumeTitle: (j['volumeTitle'] ?? '') as String,
        chapterId: (j['chapterId'] ?? '') as String,
        chapterTitle: (j['chapterTitle'] ?? '') as String,
        words: (j['words'] as num?)?.toInt() ?? 0,
        bookJson: j['bookJson'] as String?,
      );
}

/// 回收站存储。保留 30 天，过期在下次打开时清掉。
class TrashStore {
  static const _indexFile = 'trash/index.json';
  static const retentionDays = 30;

  static Future<List<TrashEntry>> load() async {
    final j = await Store.readJson(_indexFile);
    if (j == null) return [];
    return ((j['items'] as List?) ?? const [])
        .map((e) {
          try {
            return TrashEntry.fromJson((e as Map).cast<String, dynamic>());
          } catch (_) {
            return null;
          }
        })
        .whereType<TrashEntry>()
        .toList();
  }

  static Future<void> _save(List<TrashEntry> items) => Store.writeJson(_indexFile, {
        'version': 1,
        'items': items.map((e) => e.toJson()).toList(),
      });

  static String _chapterFile(String id) => 'trash/chapters/$id.txt';

  static Future<void> putChapter({
    required String bookId,
    required String bookTitle,
    required String volumeId,
    required String volumeTitle,
    required ChapterMeta chapter,
    required String body,
  }) async {
    final items = await load();
    final id = 'c${DateTime.now().microsecondsSinceEpoch}';
    items.insert(
      0,
      TrashEntry(
        id: id,
        kind: 'chapter',
        deletedAt: DateTime.now(),
        bookId: bookId,
        bookTitle: bookTitle,
        volumeId: volumeId,
        volumeTitle: volumeTitle,
        chapterId: chapter.id,
        chapterTitle: chapter.title,
        words: chapter.words,
      ),
    );
    await Store.writeText(_chapterFile(id), body);
    await _save(items);
  }

  static Future<void> putBook(Book book) async {
    final items = await load();
    items.insert(
      0,
      TrashEntry(
        id: 'b${DateTime.now().microsecondsSinceEpoch}',
        kind: 'book',
        deletedAt: DateTime.now(),
        bookId: book.id,
        bookTitle: book.title,
        words: book.words,
        bookJson: jsonEncode(book.toJson()),
      ),
    );
    final src = Store.dir('books/${book.id}');
    final dst = Store.dir('trash/books/${book.id}');
    if (await src.exists()) {
      await dst.parent.create(recursive: true);
      try {
        await src.rename(dst.path);
      } catch (_) {
        // 跨盘改名会失败，退回逐文件复制
        await _copyDir(src, dst);
        await src.delete(recursive: true);
      }
    }
    await _save(items);
  }

  static Future<void> _copyDir(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final e in src.list(recursive: true)) {
      final rel = e.path.substring(src.path.length + 1);
      final target = '${dst.path}${Platform.pathSeparator}$rel';
      if (e is File) {
        final f = File(target);
        await f.parent.create(recursive: true);
        await f.writeAsBytes(await e.readAsBytes(), flush: true);
      } else if (e is Directory) {
        await Directory(target).create(recursive: true);
      }
    }
  }

  /// 恢复一条。返回给界面看的说明；失败时抛 [StateError]。
  static Future<String> restore(TrashEntry entry, List<Book> books) async {
    final items = await load();
    if (entry.isBook) {
      final book = Book.fromJson(
        (jsonDecode(entry.bookJson ?? '{}') as Map).cast<String, dynamic>(),
      );
      if (books.any((b) => b.id == book.id)) {
        // id 撞了（极少见）：换一个 id，把目录也搬过去
        final dir = Store.dir('trash/books/${book.id}');
        final newId = '${book.id}-${DateTime.now().millisecondsSinceEpoch}';
        final dst = Store.dir('books/$newId');
        if (await dir.exists()) await dir.rename(dst.path);
        final restored = Book.fromJson(book.toJson());
        restored.id = newId;
        books.insert(0, restored);
      } else {
        final src = Store.dir('trash/books/${book.id}');
        final dst = Store.dir('books/${book.id}');
        if (await src.exists()) await src.rename(dst.path);
        books.insert(0, book);
      }
      await _remove(items, entry);
      return '已恢复《${book.title}》';
    }

    final body = await Store.readText(_chapterFile(entry.id)) ?? '';
    final book = books.where((b) => b.id == entry.bookId).firstOrNull;
    if (book == null) {
      throw StateError('原作品已不在书架，先把作品恢复出来');
    }
    Volume? volume;
    for (final v in book.volumes) {
      if (v.id == entry.volumeId) volume = v;
    }
    volume ??= book.volumes.isEmpty ? null : book.volumes.first;
    if (volume == null) {
      volume = Volume(id: entry.volumeId.isEmpty ? 'v${DateTime.now().millisecondsSinceEpoch}' : entry.volumeId, title: '第一卷');
      book.volumes.add(volume);
    }
    if (volume.chapters.any((c) => c.id == entry.chapterId)) {
      throw StateError('这一章已经回到了目录里');
    }
    volume.chapters.add(ChapterMeta(
      id: entry.chapterId,
      title: entry.chapterTitle,
      words: entry.words,
      status: 'draft',
      updatedAt: DateTime.now(),
    ));
    await Store.writeText(Store.chapterPath(book.id, entry.chapterId), body);
    await _remove(items, entry);
    return '已恢复《${entry.chapterTitle}》';
  }

  /// 彻底删除（同时清掉正文/目录）。
  static Future<void> purge(TrashEntry entry) async {
    final items = await load();
    await _remove(items, entry);
  }

  static Future<void> _remove(List<TrashEntry> items, TrashEntry entry) async {
    items.removeWhere((e) => e.id == entry.id);
    if (entry.isBook) {
      await Store.deleteDir('trash/books/${entry.bookId}');
    } else {
      await Store.deleteRelative(_chapterFile(entry.id));
    }
    await _save(items);
  }

  static Future<void> clear() async {
    await Store.deleteDir('trash');
    await _save(const []);
  }

  /// 清掉超过保留期的条目。返回清掉的条数。
  static Future<int> purgeExpired() async {
    final items = await load();
    final now = DateTime.now();
    final expired = items.where((e) => now.difference(e.deletedAt).inDays >= retentionDays).toList();
    for (final e in expired) {
      await _remove(items, e);
    }
    return expired.length;
  }
}
