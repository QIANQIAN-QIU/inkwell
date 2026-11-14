import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/files.dart';
import '../core/txt_import.dart';
import '../core/wordcount.dart';
import '../data/repository.dart';
import '../data/store.dart';
import '../data/sync_service.dart';
import '../data/rich_text.dart';
import '../data/sensitive.dart';
import '../data/trash.dart';
import '../data/writer_lock.dart';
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

  /// 用户自己维护的敏感词表（不同平台标准不同，不内置词库）
  List<String> sensitiveWords = [];

  /// 强制锁定与番茄钟
  WriterLock writerLock = WriterLock();
  final Set<String> _loadedFontFamilies = {};
  PomodoroState pomodoro = PomodoroState();
  Timer? _lockTicker;
  bool _foreground = true;
  int _lockSaveCounter = 0;

  /// 同步实现：真实 WebDAV。打包 / 还原由仓库注入，
  /// 这样同步层不知道「书稿存在哪」，测试里也能换成内存实现。
  SyncService syncService = WebDavSyncService(
    pack: Repository.packForSync,
    apply: Repository.applySync,
  );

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
    sensitiveWords = ((await Store.readJson('sensitive.json'))?['words'] as List?)
            ?.map((e) => '$e')
            .where((e) => e.trim().isNotEmpty)
            .toList() ??
        [];
    await ensureImportedFonts();
    writerLock = await LockStore.load();
    final pomoRaw = await Store.readText('pomodoro.json');
    if (pomoRaw != null) pomodoro = PomodoroState.fromJsonString(pomoRaw);
    _syncTicker();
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

  Book createBook({
    required String title,
    String channel = '男频',
    String genre = '玄幻',
    String synopsis = '',
    List<String> tags = const [],
    int targetWords = 0,
    String coverPath = '',
  }) {
    final book = Book(
      id: Repository.newId(),
      title: title.trim().isEmpty ? '未命名作品' : title.trim(),
      channel: channel,
      genre: genre,
      synopsis: synopsis,
      tags: tags,
      targetWords: targetWords,
      coverPath: coverPath,
      volumes: [
        Volume(id: Repository.newId(), title: '第一卷', chapters: []),
      ],
    );
    books.insert(0, book);
    _persist();
    return book;
  }

  Future<void> updateBook(
    Book book, {
    String? title,
    String? channel,
    String? genre,
    String? synopsis,
    List<String>? tags,
    int? targetWords,
    String? coverPath,
  }) async {
    if (title != null) book.title = title;
    if (channel != null) book.channel = channel;
    if (genre != null) book.genre = genre;
    if (synopsis != null) book.synopsis = synopsis;
    if (tags != null) book.tags = tags;
    if (targetWords != null) book.targetWords = targetWords;
    if (coverPath != null) book.coverPath = coverPath;
    book.updatedAt = DateTime.now();
    await _persist();
  }

  /// 删书进回收站：目录整体搬到 trash/books/，结构存进索引，
  /// 30 天内都能连卷章一起恢复。
  Future<void> deleteBook(String bookId) async {
    final book = bookById(bookId);
    if (book == null) return;
    await TrashStore.putBook(book);
    books.removeWhere((b) => b.id == bookId);
    _extrasCache.remove(bookId);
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
    final v = book.volumes.where((e) => e.id == volumeId).firstOrNull;
    if (v == null) return;
    for (final c in [...v.chapters]) {
      await _trashChapter(book, v, c);
    }
    book.volumes.removeWhere((e) => e.id == volumeId);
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

  /// 删除章节 = 放进回收站，正文与元信息都留着，能原样恢复。
  Future<void> deleteChapter(Book book, String chapterId) async {
    Volume? target;
    ChapterMeta? chapter;
    for (final v in book.volumes) {
      for (final c in v.chapters) {
        if (c.id == chapterId) {
          target = v;
          chapter = c;
        }
      }
    }
    if (target == null || chapter == null) return;
    await _trashChapter(book, target, chapter);
    target.chapters.removeWhere((e) => e.id == chapterId);
    await _persist();
  }

  Future<void> _trashChapter(Book book, Volume volume, ChapterMeta chapter) async {
    final body = await Store.readChapter(book.id, chapter.id);
    await TrashStore.putChapter(
      bookId: book.id,
      bookTitle: book.title,
      volumeId: volume.id,
      volumeTitle: volume.title,
      chapter: chapter,
      body: body,
    );
    await Store.deleteRelative(Store.chapterPath(book.id, chapter.id));
    await Repository.clearDraft(book.id, chapter.id);
  }

  // ---------------- 敏感词 ----------------

  Future<void> saveSensitiveWords(List<String> words) async {
    sensitiveWords = words
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    await Store.writeJson('sensitive.json', {'words': sensitiveWords});
    notifyListeners();
  }

  List<SensitiveHit> scanSensitive(String text) => findHits(text, sensitiveWords);

  // ---------------- 回收站 ----------------

  Future<List<TrashEntry>> trashItems() async {
    await TrashStore.purgeExpired();
    return TrashStore.load();
  }

  Future<String> restoreTrash(TrashEntry entry) async {
    final msg = await TrashStore.restore(entry, books);
    await _persist();
    notifyListeners();
    return msg;
  }

  Future<void> purgeTrash(TrashEntry entry) async {
    await TrashStore.purge(entry);
    notifyListeners();
  }

  Future<void> clearTrash() async {
    await TrashStore.clear();
    notifyListeners();
  }

  /// 导入整卷章节。
  ///
  /// 刻意不走 [saveBody]：导入的字数属于「存量」，记进今日统计
  /// 会把打卡数据刷成假的。这里只写正文与索引。
  Future<int> importChapters(Book book, String volumeId, List<ImportedChapter> chapters) async {
    final volume = book.volumes.where((e) => e.id == volumeId).firstOrNull;
    if (volume == null || chapters.isEmpty) return 0;
    for (final c in chapters) {
      final ch = ChapterMeta(
        id: Repository.newId(),
        title: c.title.trim().isEmpty ? '未命名' : c.title.trim(),
        words: TextCounter.count(c.body, countPunctuation: prefs.countPunctuation),
      );
      volume.chapters.add(ch);
      await Store.writeChapter(book.id, ch.id, c.body);
    }
    book.updatedAt = DateTime.now();
    await _persist();
    return chapters.length;
  }

  /// 拖动排序：按 ReorderableListView 的语义把被拖的那章插到新位置。
  Future<void> reorderChapters(Book book, String volumeId, int oldIndex, int newIndex) async {
    final volume = book.volumes.where((v) => v.id == volumeId).firstOrNull;
    if (volume == null) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex < 0 || oldIndex >= volume.chapters.length) return;
    final item = volume.chapters.removeAt(oldIndex);
    volume.chapters.insert(newIndex.clamp(0, volume.chapters.length), item);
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

  Future<List<RichSpan>> loadChapterStyles(String bookId, String chapterId) =>
      Repository.loadStyles(bookId, chapterId);

  Future<void> saveChapterStyles(String bookId, String chapterId, List<RichSpan> spans) =>
      Repository.saveStyles(bookId, chapterId, spans);

  Future<List<HistoryEntry>> chapterHistory(String bookId, String chapterId) =>
      Repository.listHistory(bookId, chapterId);

  Future<String> readHistory(HistoryEntry entry) => Repository.readHistory(entry);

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
    // 历史快照按间隔留，不阻塞这次的保存
    unawaited(Repository.saveHistoryIfNeeded(book.id, chapterId, body));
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

  /// 启动时把已导入的字体重新注册一遍，否则重启后字体 family 找不到会回退。
  Future<void> ensureImportedFonts() async {
    for (final f in prefs.importedFonts) {
      final path = f['path'] ?? '';
      final family = f['family'] ?? '';
      final name = f['name'] ?? '';
      if (path.isEmpty || family.isEmpty || name.isEmpty) continue;
      if (_loadedFontFamilies.contains(family)) continue;
      try {
        await File(path).exists() ? await FilePick.registerFont(path, name) : null;
        _loadedFontFamilies.add(family);
      } catch (_) {
        // 文件被删/损坏就跳过，不阻塞启动
      }
    }
  }

  Future<String?> importFontFromPicker() async {
    final picked = await FilePick.pickFont();
    if (picked == null) return null;
    try {
      final family = await FilePick.registerFont(picked.path, picked.name);
      _loadedFontFamilies.add(family);
      await updatePrefs((p) {
        p.importedFonts = [
          ...p.importedFonts,
          {'name': picked.name, 'path': picked.path, 'family': family},
        ];
        p.fontFamily = family;
      });
      return picked.name;
    } catch (_) {
      return null;
    }
  }

  Future<void> removeImportedFont(String family) async {
    await updatePrefs((p) {
      p.importedFonts = p.importedFonts.where((e) => e['family'] != family).toList();
      if (p.fontFamily == family) p.fontFamily = 'PuHuiTi';
    });
  }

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

  /// 本机这份快照的说明书。
  SyncMeta localMeta() {
    var chapters = 0;
    var words = 0;
    for (final b in books) {
      chapters += b.chapterCount;
      words += b.words;
    }
    return SyncMeta(
      deviceId: sync.deviceId,
      deviceName: generateDeviceName(),
      at: DateTime.now(),
      books: books.length,
      chapters: chapters,
      words: words,
    );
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

  /// 测连接：真的发 PROPFIND，顺手把远端快照的摘要读回来。
  Future<SyncResult> testSync() async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    _setProgress(const SyncProgress(SyncStage.connecting, ratio: 0.3, message: '探测服务器'));
    final probe = await syncService.probe(sync);
    _setProgress(const SyncProgress(SyncStage.idle));

    SyncResult r;
    if (!probe.ok) {
      r = SyncResult(ok: false, message: probe.error!, stage: SyncStage.failed);
    } else if (!probe.exists) {
      r = const SyncResult(ok: true, message: '连接正常，云端还没有快照', stage: SyncStage.done);
    } else {
      final m = probe.meta;
      final at = probe.remoteAt;
      r = SyncResult(
        ok: true,
        message: '连接正常 · 云端${m == null ? '有快照（无说明）' : '：${m.summary}'}'
            '${at == null ? '' : ' · ${_agoLabel(at)}'}',
        stage: SyncStage.done,
      );
    }
    _cacheProbe(probe);
    await _record('test', r);
    return r;
  }

  void _cacheProbe(SyncProbe probe) {
    if (!probe.ok || !probe.exists) return;
    final at = probe.remoteAt;
    if (at != null) sync.remoteAt = at.toIso8601String();
    sync.remoteWords = probe.meta?.words ?? sync.remoteWords;
    sync.remoteBooks = probe.meta?.books ?? sync.remoteBooks;
  }

  Future<SyncResult> syncPush({String direction = 'push'}) async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    final meta = localMeta();
    final r = await syncService.push(sync, meta: meta, onProgress: _setProgress);
    _setProgress(const SyncProgress(SyncStage.idle));
    if (r.ok) {
      sync.lastPushAt = meta.at.toIso8601String();
      sync.remoteAt = meta.at.toIso8601String();
      sync.remoteWords = meta.words;
      sync.remoteBooks = meta.books;
    }
    await _record(direction, r);
    return r;
  }

  Future<SyncResult> syncPull({String direction = 'pull'}) async {
    if (syncing) return const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed);
    final r = await syncService.pull(sync, onProgress: _setProgress);
    _setProgress(const SyncProgress(SyncStage.idle));
    if (r.ok) {
      await reloadFromDisk();
      // 刚拉下来的内容就是远端那份，记成本机已推送，
      // 否则下次同步会把自己刚下载的文件当成「本机新改动」再传回去。
      final now = DateTime.now();
      sync.lastPushAt = now.toIso8601String();
      sync.remoteAt = sync.remoteAt.isEmpty ? now.toIso8601String() : sync.remoteAt;
    }
    await _record(direction, r);
    return r;
  }

  /// 智能同步：先看两边谁动过，再决定推还是拉。
  ///
  /// 返回 [SyncChoice.needsChoice] 为 true 时，说明两边都改过，
  /// 必须由用户选一边；这里绝不替用户做「丢掉哪份稿子」的决定。
  Future<SyncChoice> syncSmart() async {
    if (syncing) {
      return SyncChoice(
        plan: SyncPlan.upToDate,
        result: const SyncResult(ok: false, message: '正在同步中', stage: SyncStage.failed),
      );
    }
    _setProgress(const SyncProgress(SyncStage.preparing, ratio: 0.1, message: '读取远端状态'));
    final probe = await syncService.probe(sync);
    if (!probe.ok) {
      _setProgress(const SyncProgress(SyncStage.idle));
      final r = SyncResult(ok: false, message: probe.error!, stage: SyncStage.failed);
      await _record('auto', r);
      return SyncChoice(plan: SyncPlan.upToDate, result: r);
    }
    _cacheProbe(probe);
    _setProgress(const SyncProgress(SyncStage.idle));

    final localAt = await Repository.newestSyncedWrite();
    final plan = planSync(
      localAt: localAt,
      lastPushAt: DateTime.tryParse(sync.lastPushAt),
      remoteAt: probe.remoteAt,
      remoteExists: probe.exists,
      hasLocalBooks: books.isNotEmpty,
    );

    switch (plan) {
      case SyncPlan.conflict:
        return SyncChoice(plan: plan, remote: probe.meta, needsChoice: true);
      case SyncPlan.upload:
        return SyncChoice(plan: plan, result: await syncPush(direction: 'auto'));
      case SyncPlan.download:
        return SyncChoice(plan: plan, result: await syncPull(direction: 'auto'));
      case SyncPlan.upToDate:
        const r = SyncResult(ok: true, message: '已是最新，无需同步', stage: SyncStage.done);
        await _record('auto', r);
        return SyncChoice(plan: plan, result: r);
    }
  }

  /// 自动同步：只在「开启了同步 + 开了自动」且本机确实有改动时上传。
  ///
  /// 刻意不做自动下载 —— 后台悄悄把用户正在写的书换掉，
  /// 是这类工具能犯的最严重的错误。
  Future<void> autoSync() async {
    if (!sync.enabled || !sync.autoSync || !sync.configured) return;
    if (syncing || loading) return;
    final lastPush = DateTime.tryParse(sync.lastPushAt);
    if (lastPush == null) return; // 第一次同步必须由用户手动发起
    final localAt = await Repository.newestSyncedWrite();
    if (localAt == null || !localAt.isAfter(lastPush.add(const Duration(seconds: 3)))) return;
    final r = await syncPush(direction: 'auto');
    if (!r.ok) {
      // 后台失败不弹窗，留在历史里，避免写作中途被打断
      notifyListeners();
    }
  }

  void cancelSync() {
    syncService.cancel();
    _setProgress(const SyncProgress(SyncStage.cancelled));
    notifyListeners();
  }

  String _agoLabel(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  // ---------------- 强制锁定（小黑屋） ----------------

  int get todayWords => stats.wordsOn(DateTime.now());

  bool get lockActive => writerLock.active;

  int get lockDoneWords => writerLock.doneWords(todayWords);

  bool get lockSatisfied => writerLock.active && writerLock.isSatisfied(todayWords);

  double get lockProgress {
    if (!writerLock.active) return 0;
    return switch (writerLock.mode) {
      LockMode.time => writerLock.timeRatio,
      LockMode.mixed => math.min(writerLock.wordsRatio, writerLock.timeRatio),
      _ => writerLock.wordsRatio,
    };
  }

  Future<void> startLock(WriterLock lock) async {
    lock
      ..active = true
      ..startedAt = DateTime.now()
      ..baseWords = stats.wordsOn(DateTime.now())
      ..activeSeconds = 0;
    writerLock = lock;
    await LockStore.save(lock);
    _syncTicker();
    notifyListeners();
  }

  /// 用密码提前解除。没设密码时必须完成目标（由界面拦住），
  /// 传进来的 password 只用于校验，不会落进日志。
  Future<bool> unlockWithPassword(String password) async {
    if (!writerLock.active) return true;
    if (writerLock.needsPassword && password.trim() != writerLock.password) return false;
    await endLock();
    return true;
  }

  Future<void> endLock() async {
    writerLock.active = false;
    await LockStore.save(writerLock);
    _syncTicker();
    notifyListeners();
  }

  /// 应用是否在前台。时间锁定只累计前台时间，
  /// 否则「最小化一晚上」也能白嫖解锁。
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (writerLock.active) unawaited(LockStore.save(writerLock));
  }

  void _syncTicker() {
    final need = writerLock.active || pomodoro.running;
    if (need && _lockTicker == null) {
      _lockTicker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } else if (!need) {
      _lockTicker?.cancel();
      _lockTicker = null;
    }
  }

  void _tick() {
    var changed = false;

    if (writerLock.active) {
      if (_foreground) {
        writerLock.activeSeconds++;
        changed = true;
      }
      if (writerLock.isSatisfied(todayWords)) {
        // 目标达成立即解锁，和原版一致
        writerLock.active = false;
        unawaited(LockStore.save(writerLock));
        _syncTicker();
        lastUnlockAt = DateTime.now();
        changed = true;
      }
    }

    if (pomodoro.running) {
      pomodoro.remainingSeconds--;
      if (pomodoro.remainingSeconds <= 0) {
        if (pomodoro.resting) {
          pomodoro
            ..resting = false
            ..remainingSeconds = pomodoro.workMinutes * 60
            ..baseWords = stats.wordsOn(DateTime.now());
        } else {
          pomodoro
            ..resting = true
            ..remainingSeconds = pomodoro.restMinutes * 60
            ..rounds += 1;
        }
        unawaited(_savePomodoro());
      }
      changed = true;
    }

    if (changed) {
      _lockSaveCounter++;
      if (_lockSaveCounter % 15 == 0) {
        unawaited(LockStore.save(writerLock));
        if (pomodoro.running) unawaited(_savePomodoro());
      }
      notifyListeners();
    }
  }

  /// 最近一次自动解锁时间，用于界面提示「目标完成」。
  DateTime? lastUnlockAt;

  // ---------------- 番茄钟 ----------------

  Future<void> startPomodoro() async {
    if (pomodoro.remainingSeconds <= 0) {
      pomodoro.remainingSeconds = pomodoro.workMinutes * 60;
    }
    if (!pomodoro.running) pomodoro.baseWords = stats.wordsOn(DateTime.now());
    pomodoro.running = true;
    _syncTicker();
    await _savePomodoro();
    notifyListeners();
  }

  void pausePomodoro() {
    pomodoro.running = false;
    _syncTicker();
    unawaited(_savePomodoro());
    notifyListeners();
  }

  void resetPomodoro() {
    pomodoro
      ..running = false
      ..resting = false
      ..remainingSeconds = pomodoro.workMinutes * 60;
    _syncTicker();
    unawaited(_savePomodoro());
    notifyListeners();
  }

  Future<void> configurePomodoro({int? work, int? rest}) async {
    if (work != null && work > 0) pomodoro.workMinutes = work;
    if (rest != null && rest > 0) pomodoro.restMinutes = rest;
    if (!pomodoro.running && !pomodoro.resting) {
      pomodoro.remainingSeconds = pomodoro.workMinutes * 60;
    }
    await _savePomodoro();
    notifyListeners();
  }

  /// 本轮（当前番茄）写了多少字。
  int get pomodoroWords => math.max(0, stats.wordsOn(DateTime.now()) - pomodoro.baseWords);

  Future<void> _savePomodoro() =>
      Store.writeText('pomodoro.json', const JsonEncoder.withIndent('  ').convert(pomodoro.toJson()));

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

/// 智能同步的结果：走哪条路、结果如何，以及是否卡在「两边都改过」。
class SyncChoice {
  const SyncChoice({
    required this.plan,
    this.result,
    this.remote,
    this.needsChoice = false,
  });

  final SyncPlan plan;
  final SyncResult? result;
  final SyncMeta? remote;
  final bool needsChoice;

  bool get ok => result?.ok ?? false;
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
