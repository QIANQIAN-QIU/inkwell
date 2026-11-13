import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/wordcount.dart';
import '../data/repository.dart';
import '../data/store.dart';
import '../data/sync_service.dart';
import '../models/models.dart';

/// 全局状态：书库、统计、偏好、同步。
///
/// 章节正文不进这里 —— 编辑器自己持有，避免每次敲键盘都 notify 整棵树。
class AppState extends ChangeNotifier {
  List<Book> books = [];
  StatsData stats = StatsData();
  EditorPrefs prefs = EditorPrefs();
  SyncConfig sync = SyncConfig();
  SyncHistory syncHistory = SyncHistory.empty();
  SyncProgress syncProgress = const SyncProgress(SyncStage.idle);
  bool loading = true;

  /// 同步实现。当前默认是「不联网」的空壳，
  /// 接后端时只替换这一处，界面和状态机都不动。
  SyncService syncService = StubSyncService();

  final Map<String, BookExtras> _extrasCache = {};
  Timer? _persistTimer;

  bool get syncing => syncProgress.isBusy;

  Future<void> init() async {
    await Store.init();
    books = await Repository.loadBooks();
    stats = await Repository.loadStats();
    prefs = await Repository.loadPrefs();
    sync = await Repository.loadSync();
    syncHistory = SyncHistory.fromJson(
      await Store.readJson('sync_history.json') ?? const {},
    );
    loading = false;
    notifyListeners();
  }

  Book? bookById(String id) {
    for (final b in books) {
      if (b.id == id) return b;
    }
    return null;
  }

  // ---------------- 书 ----------------

  Book createBook({required String title, String genre = '玄幻', String synopsis = ''}) {
    final book = Book(
      id: Repository.newId(),
      title: title.trim().isEmpty ? '未命名作品' : title.trim(),
      genre: genre,
      synopsis: synopsis,
      volumes: [
        Volume(id: Repository.newId(), title: '第一卷', chapters: []),
      ],
    );
    books.insert(0, book);
    _persist();
    return book;
  }

  Future<void> updateBook(Book book, {String? title, String? genre, String? synopsis}) async {
    if (title != null) book.title = title;
    if (genre != null) book.genre = genre;
    if (synopsis != null) book.synopsis = synopsis;
    book.updatedAt = DateTime.now();
    await _persist();
  }

  Future<void> deleteBook(String bookId) async {
    books.removeWhere((b) => b.id == bookId);
    _extrasCache.remove(bookId);
    await Store.deleteBookDir(bookId);
    await _persist();
  }

  // ---------------- 卷 / 章 ----------------

  Volume addVolume(String bookId, String title) {
    final book = bookById(bookId)!;
    final v = Volume(id: Repository.newId(), title: title);
    book.volumes.add(v);
    _persist();
    return v;
  }

  Future<void> renameVolume(String bookId, String volumeId, String title) async {
    final v = bookById(bookId)!.volumes.firstWhere((e) => e.id == volumeId);
    v.title = title;
    await _persist();
  }

  Future<void> deleteVolume(String bookId, String volumeId) async {
    final book = bookById(bookId)!;
    final idx = book.volumes.indexWhere((e) => e.id == volumeId);
    if (idx < 0) return;
    for (final c in book.volumes[idx].chapters) {
      await Store.deleteRelative(Store.chapterPath(bookId, c.id));
      await Repository.clearDraft(bookId, c.id);
    }
    book.volumes.removeAt(idx);
    await _persist();
  }

  ChapterMeta addChapter(String bookId, String volumeId, {String title = ''}) {
    final book = bookById(bookId)!;
    final v = book.volumes.firstWhere((e) => e.id == volumeId);
    final ch = ChapterMeta(
      id: Repository.newId(),
      title: title.isEmpty ? '第${_cnNum(v.chapters.length + 1)}章' : title,
    );
    v.chapters.add(ch);
    book.updatedAt = DateTime.now();
    _persist();
    return ch;
  }

  Future<void> renameChapter(Book book, String chapterId, String title) async {
    final ch = _findChapter(book, chapterId);
    if (ch == null) return;
    ch.title = title;
    ch.updatedAt = DateTime.now();
    await _persist();
  }

  Future<void> deleteChapter(Book book, String chapterId) async {
    for (final v in book.volumes) {
      final i = v.chapters.indexWhere((e) => e.id == chapterId);
      if (i >= 0) {
        v.chapters.removeAt(i);
        break;
      }
    }
    await Store.deleteRelative(Store.chapterPath(book.id, chapterId));
    await Repository.clearDraft(book.id, chapterId);
    await _persist();
  }

  Future<void> moveChapter(Book book, String chapterId, int direction) async {
    for (final v in book.volumes) {
      final i = v.chapters.indexWhere((e) => e.id == chapterId);
      if (i < 0) continue;
      final j = i + direction;
      if (j < 0 || j >= v.chapters.length) return;
      final tmp = v.chapters[i];
      v.chapters[i] = v.chapters[j];
      v.chapters[j] = tmp;
      await _persist();
      return;
    }
  }

  ChapterMeta? _findChapter(Book book, String chapterId) {
    for (final v in book.volumes) {
      for (final c in v.chapters) {
        if (c.id == chapterId) return c;
      }
    }
    return null;
  }

  ChapterMeta? chapterOf(Book book, String chapterId) => _findChapter(book, chapterId);

  /// 全书章节的扁平顺序，用于上一章 / 下一章与跳转。
  List<ChapterMeta> flatChapters(Book book) {
    final out = <ChapterMeta>[];
    for (final v in book.volumes) {
      out.addAll(v.chapters);
    }
    return out;
  }

  // ---------------- 正文读写 ----------------

  Future<String> loadBody(String bookId, String chapterId) =>
      Store.readChapter(bookId, chapterId);

  /// 保存正文，并把字数变化计入今日统计。
  Future<void> saveBody(Book book, String chapterId, String body) async {
    final ch = _findChapter(book, chapterId);
    if (ch == null) return;
    final newWords = TextCounter.count(body, countPunctuation: prefs.countPunctuation);
    final delta = newWords - ch.words;
    ch.words = newWords;
    ch.updatedAt = DateTime.now();
    book.updatedAt = DateTime.now();
    await Store.writeChapter(book.id, chapterId, body);
    if (delta != 0) {
      stats.addWords(DateTime.now(), delta);
      await Repository.saveStats(stats);
    }
    await _persistThrottled();
  }

  void addWritingSeconds(int seconds) {
    if (seconds <= 0) return;
    stats.addSeconds(DateTime.now(), seconds);
    // 秒级数据随正文保存一起落盘，这里不额外写盘
  }

  Future<void> flushStats() => Repository.saveStats(stats);

  // ---------------- 草稿 ----------------

  Future<void> saveDraft(String bookId, String chapterId, String body) =>
      Repository.saveDraft(bookId, chapterId, body);

  Future<String?> loadDraft(String bookId, String chapterId) =>
      Repository.loadDraft(bookId, chapterId);

  Future<void> clearDraft(String bookId, String chapterId) =>
      Repository.clearDraft(bookId, chapterId);

  Future<List<DraftInfo>> pendingDrafts() => Repository.listDrafts();

  /// 把草稿内容正式写回正文章节，并清掉草稿。
  Future<void> acceptDraft(DraftInfo draft) async {
    final book = bookById(draft.bookId);
    if (book == null) {
      await Repository.clearDraft(draft.bookId, draft.chapterId);
      return;
    }
    await saveBody(book, draft.chapterId, draft.body);
    await Repository.clearDraft(draft.bookId, draft.chapterId);
    notifyListeners();
  }

  Future<void> discardDraft(DraftInfo draft) async {
    await Repository.clearDraft(draft.bookId, draft.chapterId);
    notifyListeners();
  }

  // ---------------- 扩展资料 ----------------

  Future<BookExtras> extras(String bookId) async {
    final cached = _extrasCache[bookId];
    if (cached != null) return cached;
    final loaded = await Repository.loadExtras(bookId);
    _extrasCache[bookId] = loaded;
    return loaded;
  }

  BookExtras? extrasSync(String bookId) => _extrasCache[bookId];

  Future<void> saveExtras(String bookId) async {
    final e = _extrasCache[bookId];
    if (e == null) return;
    await Repository.saveExtras(bookId, e);
  }

  // ---------------- 偏好 ----------------

  Future<void> updatePrefs(void Function(EditorPrefs p) change) async {
    change(prefs);
    await Repository.savePrefs(prefs);
    notifyListeners();
  }

  Future<void> setDailyGoal(int goal) async {
    stats.dailyGoal = goal;
    await Repository.saveStats(stats);
    notifyListeners();
  }

  // ---------------- 备份 ----------------

  Future<File> backupNow() => Repository.createBackup();

  Future<int> backupCount() async => (await Repository.listBackups()).length;

  Future<List<File>> backups() => Repository.listBackups();

  Future<void> restoreFromFile(File file) async {
    final bytes = await file.readAsBytes();
    await Repository.restoreFromZip(bytes);
    await reloadFromDisk();
  }

  Future<void> restoreFromBytes(Uint8List bytes) async {
    await Repository.restoreFromZip(bytes);
    await reloadFromDisk();
  }

  Future<void> reloadFromDisk() async {
    books = await Repository.loadBooks();
    stats = await Repository.loadStats();
    prefs = await Repository.loadPrefs();
    _extrasCache.clear();
    notifyListeners();
  }

  // ---------------- 同步 ----------------

  Future<void> saveSyncConfig(SyncConfig c) async {
    sync = c;
    await Repository.saveSync(c);
    notifyListeners();
  }

  void _setProgress(SyncProgress p) {
    syncProgress = p;
    notifyListeners();
  }

  Future<void> _record(String direction, SyncResult r) async {
    syncHistory.add(SyncRecord(
      at: DateTime.now(),
      direction: direction,
      ok: r.ok,
      message: r.message,
    ));
    if (r.stage == SyncStage.done) {
      sync.lastSyncAt = DateTime.now().toIso8601String();
    }
    sync.lastResult = r.message;
    await Repository.saveSync(sync);
    await Store.writeJson('sync_history.json', syncHistory.toJson());
    notifyListeners();
  }

  Future<SyncResult> testSync() async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    _setProgress(const SyncProgress(SyncStage.preparing, ratio: 0.2, message: '检查配置'));
    final r = await syncService.test(sync);
    _setProgress(const SyncProgress(SyncStage.idle));
    await _record('test', r);
    return r;
  }

  Future<SyncResult> syncPush() async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    final r = await syncService.push(sync, onProgress: _setProgress);
    _setProgress(const SyncProgress(SyncStage.idle));
    await _record('push', r);
    return r;
  }

  Future<SyncResult> syncPull() async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    final r = await syncService.pull(sync, onProgress: _setProgress);
    _setProgress(const SyncProgress(SyncStage.idle));
    await _record('pull', r);
    return r;
  }

  void cancelSync() {
    syncService.cancel();
    _setProgress(const SyncProgress(SyncStage.cancelled));
    notifyListeners();
  }

  // ---------------- 内部 ----------------

  Future<void> _persist() async {
    await Repository.saveBooks(books);
    notifyListeners();
  }

  /// 编辑器高频保存时合并写索引，降低磁盘压力。
  /// 用 debounce 而不是「丢弃窗口内的写入」，否则最后几次字数变化会丢。
  Future<void> _persistThrottled() async {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 350), () async {
      await Repository.saveBooks(books);
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    super.dispose();
  }
}

const _cnNums = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];

String _cnNum(int n) {
  if (n <= 10) return n == 10 ? '十' : _cnNums[n];
  if (n < 20) return '十${_cnNums[n - 10]}';
  if (n < 100) {
    final t = n ~/ 10;
    final o = n % 10;
    return '${_cnNums[t]}十${o == 0 ? '' : _cnNums[o]}';
  }
  if (n < 1000) {
    final h = n ~/ 100;
    final rest = n % 100;
    return '${_cnNums[h]}百${rest == 0 ? '' : _cnNum(rest)}';
  }
  return '$n';
}

String cnNum(int n) => _cnNum(n);
