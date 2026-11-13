import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/names.dart';
import '../core/wordcount.dart';
import '../data/repository.dart';
import '../data/sensitive.dart';
import '../data/store.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'common.dart';
import 'lock_page.dart';

/// 沉浸写作页。
///
/// 设计上有三个硬约束：
/// 1. 打字路径上不能碰磁盘 —— 全部走防抖，输入法组字期间也不触发统计；
/// 2. 任何退出路径都必须先落盘，包括返回键、切后台、被系统杀掉前的最后一帧；
/// 3. 正文只在编辑器内持有，不往全局状态里灌，避免每次 input 重建整棵树。
class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.bookId,
    required this.chapterId,
    this.initialQuery,
  });

  final String bookId;
  final String chapterId;

  /// 从搜索结果跳转时带上的关键词，进入后自动定位到第一处。
  final String? initialQuery;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> with WidgetsBindingObserver {
  final _controller = _SensitiveController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _undo = UndoHistoryController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  EditorPrefs _prefs = EditorPrefs();
  EditorPalette _palette = EditorPalette.paper;

  bool _loading = true;
  bool _saving = false;
  String _savedAt = '';
  bool _dirty = false;
  bool _immersive = false;

  int _words = 0;
  int _baseWords = 0;
  int _sessionSeconds = 0;
  int _unflushedSeconds = 0;
  Timer? _saveTimer;
  Timer? _draftTimer;
  Timer? _clock;

  double _textWidth = 700;
  double _viewportHeight = 600;

  // 查找替换
  bool _findOpen = false;
  bool _replaceVisible = false;
  final _findController = TextEditingController();
  final _replaceController = TextEditingController();
  List<int> _hits = const [];
  int _hitIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final state = AppScope.read(context);
    _state = state;
    _book = state.bookById(widget.bookId);
    _chapter = state.chapterOf(_book!, widget.chapterId);
    _prefs = state.prefs;
    _palette = EditorPalette.byId(_prefs.theme);
    _immersive = _prefs.focusLine;

    // 资料随编辑器一起加载，写作中途查设定不再等 IO
    _extras = await state.extras(widget.bookId);
    _controller.cardNames = _extras!.characters
        .map((e) => e.name.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    _controller.words = state.sensitiveWords;
    _controller.markCards = _prefs.autoMarkCards;
    _controller.paragraphFocus = _prefs.paragraphFocus;

    final body = await state.loadBody(widget.bookId, widget.chapterId);
    if (!mounted) return;
    _controller.text = body;
    _baseWords = TextCounter.count(body, countPunctuation: _prefs.countPunctuation);
    _words = _baseWords;
    setState(() => _loading = false);

    final q = widget.initialQuery;
    if (q != null && q.isNotEmpty && body.isNotEmpty) {
      final idx = body.indexOf(q);
      if (idx >= 0) {
        _controller.selection = TextSelection(baseOffset: idx, extentOffset: idx + q.length);
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToOffset(idx));
      }
    }

    _controller.addListener(_onTextChanged);

    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!_focus.hasFocus) return;
      _sessionSeconds++;
      _unflushedSeconds++;
      setState(() {});
    });

    // 草稿快照：与正文保存错开，避免同一时刻写两份大文件
    _draftTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_dirty || _loading) return;
      state.saveDraft(widget.bookId, widget.chapterId, _controller.text);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _flush(force: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _draftTimer?.cancel();
    _clock?.cancel();
    _controller.removeListener(_onTextChanged);
    // 兜底：即便上层忘了 await，也要把最后一段文字送出去
    _flush(force: true);
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    _undo.dispose();
    _findController.dispose();
    _replaceController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final w = TextCounter.count(_controller.text, countPunctuation: _prefs.countPunctuation);
    if (w != _words) {
      setState(() => _words = w);
    }
    if (_findOpen) _recomputeHits();
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 900), () => _flush());
    if (_prefs.typewriter) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _typewriterScroll());
    }
  }

  Future<void> _flush({bool force = false}) async {
    if (!force && !_dirty) return;
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    _dirty = false;
    if (mounted) setState(() => _saving = true);
    await state.saveBody(book, widget.chapterId, _controller.text);
    // 正文已落盘，草稿没有存在意义了；留着只会在下次启动时制造假警报
    await state.clearDraft(widget.bookId, widget.chapterId);
    if (_unflushedSeconds > 0) {
      state.addWritingSeconds(_unflushedSeconds);
      _unflushedSeconds = 0;
      await state.flushStats();
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      final now = DateTime.now();
      _savedAt = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    });
  }

  /// 把某个字符偏移滚到视口上部三分之一处（搜索定位 / 查找命中用）。
  void _scrollToOffset(int offset) {
    if (!_scroll.hasClients) return;
    final text = _controller.text;
    if (text.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(text: text, style: _textStyle()),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: _textWidth);
    final pos = tp.getOffsetForCaret(TextPosition(offset: offset.clamp(0, text.length)), Rect.zero);
    final target = pos.dy - _viewportHeight * 0.3;
    _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  void _typewriterScroll() {
    if (!_scroll.hasClients) return;
    final text = _controller.text;
    if (text.isEmpty) return;
    final selection = _controller.selection;
    final offset = selection.isValid ? selection.baseOffset : text.length;
    final tp = TextPainter(
      text: TextSpan(text: text, style: _textStyle()),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: _textWidth);
    final caret = tp.getOffsetForCaret(TextPosition(offset: offset), Rect.zero);
    final lineHeight = _prefs.fontSize * _prefs.lineHeight;
    final target = caret.dy - (_viewportHeight - lineHeight) / 2;
    _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  TextStyle _textStyle() {
    return TextStyle(
      fontSize: _prefs.fontSize,
      height: _prefs.lineHeight,
      color: _palette.text,
      fontFamily: _prefs.fontFamily.isEmpty ? 'PuHuiTi' : _prefs.fontFamily,
      letterSpacing: 0.3,
    );
  }

  // ---------------- 构建 ----------------

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        backgroundColor: _palette.bg,
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () => _flush(force: true),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _openFind,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): _openReplace,
        const SingleActivator(LogicalKeyboardKey.escape): _onEscape,
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (_immersive) {
            setState(() => _immersive = false);
            return;
          }
          await _close();
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: _palette.bg,
          resizeToAvoidBottomInset: true,
          drawer: _catalogDrawer(),
          endDrawer: _referenceDrawer(),
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      alignment: Alignment.topCenter,
                      child: _immersive ? const SizedBox(width: double.infinity) : _topBar(),
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, c) {
                          _viewportHeight = c.maxHeight;
                          final width = c.maxWidth;
                          final contentWidth =
                              width > _prefs.contentWidth + 88 ? _prefs.contentWidth : width - 48;
                          _textWidth = contentWidth;
                          return Center(
                            child: SizedBox(
                              width: contentWidth,
                              child: Stack(
                                children: [
                                  if (_prefs.gridLines)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          painter: _GridPainter(
                                            lineHeight: _prefs.fontSize * _prefs.lineHeight,
                                            color: _palette.divider.withValues(alpha: 0.5),
                                            top: 14,
                                          ),
                                        ),
                                      ),
                                    ),
                                  TextField(
                                controller: _controller,
                                focusNode: _focus,
                                scrollController: _scroll,
                                undoController: _undo,
                                maxLines: null,
                                expands: true,
                                textAlignVertical: TextAlignVertical.top,
                                keyboardType: TextInputType.multiline,
                                textInputAction: TextInputAction.newline,
                                cursorColor: _palette.caret,
                                cursorWidth: 1.6,
                                cursorRadius: const Radius.circular(1),
                                style: _textStyle(),
                                strutStyle: StrutStyle(
                                  fontSize: _prefs.fontSize,
                                  height: _prefs.lineHeight,
                                  forceStrutHeight: true,
                                ),
                                inputFormatters: [
                                  _WriteFormatter(
                                    autoIndent: _prefs.autoIndent,
                                    blankLine: _prefs.blankLineBetweenParagraphs,
                                    autoPair: _prefs.autoPairPunctuation,
                                    cnEnSpace: _prefs.spaceBetweenCnEn,
                                  ),
                                ],
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                                  hintText: '从这一句开始……',
                                  hintStyle: TextStyle(
                                    color: _palette.faint.withValues(alpha: 0.7),
                                    fontSize: _prefs.fontSize,
                                    height: _prefs.lineHeight,
                                  ),
                                ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (_findOpen) _findPanel(),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      alignment: Alignment.bottomCenter,
                      child: _immersive ? const SizedBox(width: double.infinity) : _bottomBar(),
                    ),
                  ],
                ),
                if (_immersive) _immersiveExit(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------- 顶栏 ----------------

  Widget _topBar() {
    final todayWords = _state?.stats.wordsOn(DateTime.now()) ?? 0;
    final goal = _state?.stats.dailyGoal ?? 3000;
    final progress = goal <= 0 ? 0.0 : (todayWords / goal).clamp(0.0, 1.0);
    final grown = _words - _baseWords;
    // 窄屏把次要入口收进「更多」，否则 6 个按钮 + 标题在手机上必然挤爆
    final compact = MediaQuery.sizeOf(context).width < 600;

    return Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(bottom: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_ios_new, size: 17, color: _palette.text),
            onPressed: _close,
            tooltip: '返回（自动保存）',
          ),
          if (!compact)
            IconButton(
              icon: Icon(Icons.list_alt, size: 19, color: _palette.text),
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              tooltip: '章节目录',
            ),
          Expanded(
            child: GestureDetector(
              onTap: _renameChapter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _chapter?.title ?? '未命名章节',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: _palette.text,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      _saveDot(),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '${groupDigits(_words)} 字'
                          '${grown == 0 ? '' : ' · 本次 ${grown > 0 ? '+' : ''}$grown'}'
                          '${_saving ? ' · 保存中' : (_savedAt.isEmpty ? '' : ' · 已存 $_savedAt')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: _palette.faint),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (!compact)
            Tooltip(
              message: '今日 $todayWords / $goal 字',
              child: SizedBox(
                width: 30,
                height: 30,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 2.4,
                      backgroundColor: _palette.divider,
                      valueColor: AlwaysStoppedAnimation(_palette.caret),
                    ),
                    Text(
                      '${(progress * 100).round()}',
                      style: TextStyle(fontSize: 8, color: _palette.faint),
                    ),
                  ],
                ),
              ),
            ),
          if (!compact)
            IconButton(
              icon: Icon(Icons.menu_book_outlined, size: 19, color: _palette.text),
              tooltip: '资料速查',
              onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
            ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_horiz, size: 20, color: _palette.text),
            tooltip: '更多',
            onSelected: _onMenu,
            itemBuilder: (_) => [
              if (compact)
                const PopupMenuItem(value: 'catalog', child: Text('章节目录')),
              if (compact)
                const PopupMenuItem(value: 'ref', child: Text('资料速查')),
              const PopupMenuItem(value: 'prev', child: Text('上一章')),
              const PopupMenuItem(value: 'next', child: Text('下一章')),
              const PopupMenuItem(value: 'find', child: Text('查找替换')),
              const PopupMenuItem(value: 'selectAll', child: Text('全选')),
              const PopupMenuItem(value: 'cut', child: Text('剪切')),
              const PopupMenuItem(value: 'copy', child: Text('复制')),
              const PopupMenuItem(value: 'paste', child: Text('粘贴')),
              const PopupMenuItem(value: 'bottom', child: Text('定位到末尾')),
              const PopupMenuItem(value: 'reformat', child: Text('一键排版')),
              const PopupMenuItem(value: 'divider', child: Text('插入分割线')),
              const PopupMenuItem(value: 'layout', child: Text('排版设置')),
              const PopupMenuItem(value: 'names', child: Text('随机取名')),
              const PopupMenuItem(value: 'royalty', child: Text('稿费预测')),
              const PopupMenuItem(value: 'done', child: Text('标记完成 / 取消')),
              const PopupMenuItem(value: 'export', child: Text('导出本章')),
              const PopupMenuItem(value: 'history', child: Text('历史版本')),
              const PopupMenuItem(value: 'sensitive', child: Text('敏感词检查')),
              const PopupMenuItem(value: 'lock', child: Text('强制锁定')),
              const PopupMenuItem(value: 'pomodoro', child: Text('番茄钟')),
              const PopupMenuItem(value: 'focus', child: Text('专注模式')),
            ],
          ),
        ],
      ),
    );
  }

  /// 保存状态：一个小圆点比一句「已保存」更快被眼睛捕捉。
  Widget _saveDot() {
    final color = _saving
        ? _palette.caret
        : _dirty
            ? Colors.orangeAccent
            : _palette.faint.withValues(alpha: 0.5);
    return Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  // ---------------- 底栏 ----------------

  Widget _bottomBar() {
    return Container(
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(top: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _tb(Icons.undo, '撤销', () {
                _undo.undo();
                _focus.requestFocus();
              }),
              _tb(Icons.redo, '重做', () {
                _undo.redo();
                _focus.requestFocus();
              }),
              _sep(),
              _tb(Icons.text_decrease, '字号 -', () => _bumpFont(-1)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  '${_prefs.fontSize.round()}',
                  style: TextStyle(fontSize: 11, color: _palette.faint),
                ),
              ),
              _tb(Icons.text_increase, '字号 +', () => _bumpFont(1)),
              _sep(),
              _tb(Icons.palette_outlined, '底色', _pickTheme),
              _tb(Icons.format_line_spacing, '行距', _pickLineHeight),
              _tb(Icons.font_download_outlined, '字体', _pickFont),
              _tb(Icons.search, '查找', _openFind),
              _tb(Icons.format_quote, '插入', _insertMenu),
              _sep(),
              _tb(
                Icons.timer_outlined,
                '计时 ${formatDuration(_sessionSeconds)}',
                null,
                labelIsText: true,
              ),
              _tb(Icons.fullscreen, '专注', () => setState(() => _immersive = true)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tb(IconData icon, String tip, VoidCallback? onTap, {bool labelIsText = false}) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17.5, color: _palette.text.withValues(alpha: 0.82)),
              if (labelIsText) ...[
                const SizedBox(width: 5),
                Text(tip.split(' ').last, style: TextStyle(fontSize: 10.5, color: _palette.faint)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _sep() => Container(
        width: 0.7,
        height: 18,
        color: _palette.divider,
        margin: const EdgeInsets.symmetric(horizontal: 4),
      );

  // ---------------- 专注模式 ----------------

  Widget _immersiveExit() {
    return Positioned(
      top: 10,
      right: 12,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: 0.32,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() => _immersive = false),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: _palette.uiBar.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _palette.divider, width: 0.7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_fullscreen, size: 14, color: _palette.faint),
                  const SizedBox(width: 5),
                  Text('退出专注', style: TextStyle(fontSize: 11, color: _palette.faint)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------- 抽屉：目录 ----------------

  Widget _catalogDrawer() {
    final book = _book;
    return Drawer(
      backgroundColor: AppColors.paper,
      width: 292,
      child: SafeArea(
        child: book == null
            ? const SizedBox()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 18, 14, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                        const SizedBox(height: 4),
                        Text('${book.volumes.length} 卷 · ${book.chapterCount} 章 · ${shortNumber(book.words)} 字',
                            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        for (final v in book.volumes) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(v.title,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.inkSoft)),
                                ),
                                Text('${v.chapters.length}',
                                    style: const TextStyle(
                                        fontSize: 10.5, color: AppColors.inkSoft)),
                              ],
                            ),
                          ),
                          for (final c in v.chapters)
                            _catalogTile(c),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _catalogTile(ChapterMeta c) {
    final active = c.id == widget.chapterId;
    return InkWell(
      onTap: active
          ? () => _scaffoldKey.currentState?.closeDrawer()
          : () => _switchChapter(c.id),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
        color: active ? AppColors.accentSoft : null,
        child: Row(
          children: [
            Expanded(
              child: Text(
                c.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: active ? AppColors.accent : AppColors.ink,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (c.words > 0)
              Text(shortNumber(c.words),
                  style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
            if (c.status == 'done') ...[
              const SizedBox(width: 5),
              const Icon(Icons.check_circle, size: 12, color: AppColors.ok),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------- 抽屉：资料速查 ----------------

  Widget _referenceDrawer() {
    final extras = _extras;
    return Drawer(
      backgroundColor: AppColors.paper,
      width: 320,
      child: SafeArea(
        child: DefaultTabController(
          length: 4,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 18, 18, 6),
                child: Row(
                  children: [
                    Icon(Icons.menu_book_outlined, size: 17, color: AppColors.accent),
                    SizedBox(width: 6),
                    Text('资料速查',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const TabBar(
                labelColor: AppColors.accent,
                unselectedLabelColor: AppColors.inkSoft,
                indicatorColor: AppColors.accent,
                indicatorSize: TabBarIndicatorSize.label,
                labelStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                unselectedLabelStyle: TextStyle(fontSize: 12.5),
                tabs: [
                  Tab(text: '人物'),
                  Tab(text: '设定'),
                  Tab(text: '大纲'),
                  Tab(text: '随笔'),
                ],
              ),
              Expanded(
                child: extras == null
                    ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                    : TabBarView(
                        children: [
                          _refList(
                            count: extras.characters.length,
                            empty: '还没有人物卡',
                            builder: (i) {
                              final c = extras.characters[i];
                              final detail = [
                                c.role,
                                c.age,
                                c.personality,
                                c.background,
                                c.relations,
                                c.notes,
                              ].where((e) => e.trim().isNotEmpty).join(' · ');
                              return _refTile(c.name, detail);
                            },
                          ),
                          _refList(
                            count: extras.world.length,
                            empty: '还没有设定',
                            builder: (i) {
                              final w = extras.world[i];
                              return _refTile(w.title, '${w.category} · ${w.content}');
                            },
                          ),
                          _refList(
                            count: extras.outline.length,
                            empty: '还没有大纲',
                            builder: (i) {
                              final o = extras.outline[i];
                              return _refTile(
                                o.title,
                                [
                                  if (o.done) '已完成',
                                  if (o.content.trim().isNotEmpty) o.content,
                                ].join(' · '),
                              );
                            },
                          ),
                          _refList(
                            count: extras.notes.length,
                            empty: '还没有随笔，去作品页记一条',
                            builder: (i) {
                              final n = extras.notes[i];
                              return _refTile(
                                n.preview,
                                n.tags.isEmpty ? '点一下插入正文' : '${n.tags.join(' · ')} · 点一下插入正文',
                                onTap: () => _insertNote(n.text),
                              );
                            },
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _refList({
    required int count,
    required String empty,
    required Widget Function(int index) builder,
  }) {
    if (count == 0) {
      return Center(
        child: Text(empty, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: count,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) => builder(i),
    );
  }

  Widget _refTile(String title, String detail, {VoidCallback? onTap}) {
    final body = Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          if (detail.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(detail,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, height: 1.55, color: AppColors.inkSoft)),
          ],
        ],
      ),
    );
    if (onTap == null) return body;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: body,
    );
  }

  /// 把一条随笔按正文格式插到光标处（两个全角缩进 + 换行）。
  void _insertNote(String text) {
    final raw = _controller.text;
    final sel = _controller.selection;
    final start = sel.isValid ? sel.start : raw.length;
    final end = sel.isValid ? sel.end : raw.length;
    final prefix = start > 0 && !raw.substring(0, start).endsWith('\n') ? '\n' : '';
    final insert = '$prefix　　${text.replaceAll('\n', '\n　　')}\n';
    _controller.value = TextEditingValue(
      text: raw.replaceRange(start, end, insert),
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    Navigator.of(context).maybePop();
    _focus.requestFocus();
    toast(context, '已插入随笔');
  }

  // ---------------- 查找替换 ----------------

  void _openFind() {
    setState(() {
      _findOpen = true;
      _replaceVisible = false;
    });
    _recomputeHits();
  }

  void _openReplace() {
    setState(() {
      _findOpen = true;
      _replaceVisible = true;
    });
    _recomputeHits();
  }

  void _onEscape() {
    if (_findOpen) {
      setState(() => _findOpen = false);
      _focus.requestFocus();
      return;
    }
    if (_immersive) {
      setState(() => _immersive = false);
    }
  }

  void _recomputeHits() {
    final q = _findController.text;
    if (q.isEmpty) {
      _hits = const [];
      _hitIndex = 0;
      return;
    }
    final text = _controller.text;
    final out = <int>[];
    var i = text.indexOf(q);
    // 上限保护：几百万字的稿子里搜单个字，没必要全部枚举
    while (i >= 0 && out.length < 2000) {
      out.add(i);
      i = text.indexOf(q, i + q.length);
    }
    _hits = out;
    if (_hitIndex >= out.length) _hitIndex = 0;
  }

  Widget _findPanel() {
    final hasQuery = _findController.text.isNotEmpty;
    return Container(
      color: _palette.uiBar,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _findController,
                    autofocus: true,
                    style: TextStyle(fontSize: 13, color: _palette.text),
                    decoration: InputDecoration(
                      hintText: '查找内容',
                      isDense: true,
                      filled: true,
                      fillColor: _palette.bg,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      hintStyle: TextStyle(fontSize: 12, color: _palette.faint),
                    ),
                    onChanged: (_) => setState(_recomputeHits),
                    onSubmitted: (_) => _gotoHit(1),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (hasQuery)
                Text(
                  _hits.isEmpty ? '无匹配' : '${_hitIndex + 1}/${_hits.length}',
                  style: TextStyle(fontSize: 11, color: _palette.faint),
                ),
              IconButton(
                onPressed: () => _gotoHit(-1),
                icon: Icon(Icons.keyboard_arrow_up, size: 20, color: _palette.text),
                tooltip: '上一个',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => _gotoHit(1),
                icon: Icon(Icons.keyboard_arrow_down, size: 20, color: _palette.text),
                tooltip: '下一个',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => setState(() => _replaceVisible = !_replaceVisible),
                icon: Icon(Icons.find_replace, size: 18, color: _palette.text),
                tooltip: '替换',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => setState(() => _findOpen = false),
                icon: Icon(Icons.close, size: 18, color: _palette.text),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          if (_replaceVisible) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      controller: _replaceController,
                      style: TextStyle(fontSize: 13, color: _palette.text),
                      decoration: InputDecoration(
                        hintText: '替换为（留空即删除）',
                        isDense: true,
                        filled: true,
                        fillColor: _palette.bg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        hintStyle: TextStyle(fontSize: 12, color: _palette.faint),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: _replaceOne,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('替换', style: TextStyle(fontSize: 12)),
                ),
                TextButton(
                  onPressed: _replaceAll,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('全部', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _gotoHit(int direction) {
    if (_hits.isEmpty) {
      if (_findController.text.isNotEmpty) toast(context, '没有找到「${_findController.text}」');
      return;
    }
    _hitIndex = (_hitIndex + direction) % _hits.length;
    if (_hitIndex < 0) _hitIndex = _hits.length - 1;
    final start = _hits[_hitIndex];
    final q = _findController.text;
    setState(() {});
    _controller.selection = TextSelection(baseOffset: start, extentOffset: start + q.length);
    _scrollToOffset(start);
    _focus.requestFocus();
  }

  void _replaceOne() {
    final q = _findController.text;
    if (q.isEmpty || _hits.isEmpty) return;
    final start = _hits[_hitIndex.clamp(0, _hits.length - 1)];
    final next = _controller.text.replaceRange(start, start + q.length, _replaceController.text);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + _replaceController.text.length),
    );
    _recomputeHits();
    setState(() {});
  }

  void _replaceAll() {
    final q = _findController.text;
    if (q.isEmpty) return;
    final count = q.allMatches(_controller.text).length;
    if (count == 0) {
      toast(context, '没有可替换的内容');
      return;
    }
    final next = _controller.text.replaceAll(q, _replaceController.text);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _recomputeHits();
    setState(() {});
    toast(context, '已替换 $count 处');
  }

  // ---------------- 交互 ----------------

  Future<void> _close() async {
    await _flush(force: true);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _switchChapter(String chapterId) async {
    await _flush(force: true);
    if (!mounted) return;
    _scaffoldKey.currentState?.closeDrawer();
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => EditorPage(bookId: widget.bookId, chapterId: chapterId)),
    );
  }

  void _bumpFont(double delta) {
    final next = (_prefs.fontSize + delta).clamp(12.0, 32.0);
    setState(() => _prefs.fontSize = next);
    _state?.updatePrefs((p) => p.fontSize = next);
  }

  void _pickTheme() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _palette.uiBar,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('写作底色',
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600, color: _palette.text)),
              const SizedBox(height: 14),
              Row(
                children: EditorPalette.all.map((p) {
                  final selected = p.id == _prefs.theme;
                  return Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          _prefs.theme = p.id;
                          _palette = p;
                        });
                        _state?.updatePrefs((x) => x.theme = p.id);
                        Navigator.pop(ctx);
                      },
                      child: Column(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: p.bg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected ? _palette.caret : p.divider,
                                width: selected ? 2 : 1,
                              ),
                            ),
                            child: Center(
                              child: Text('文', style: TextStyle(color: p.text, fontSize: 18)),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(p.label,
                              style: TextStyle(fontSize: 11, color: _palette.faint)),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _pickLineHeight() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _palette.uiBar,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final h in [1.5, 1.7, 1.9, 2.1, 2.4])
              ListTile(
                title: Text(
                  h == _prefs.lineHeight ? '行距 $h ✓' : '行距 $h',
                  style: TextStyle(fontSize: 13.5, color: _palette.text),
                ),
                onTap: () {
                  setState(() => _prefs.lineHeight = h);
                  _state?.updatePrefs((p) => p.lineHeight = h);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _pickFont() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _palette.uiBar,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in EditorFonts.options)
              ListTile(
                title: Text(
                  f.value,
                  style: TextStyle(
                    fontSize: 14,
                    color: _palette.text,
                    fontFamily: f.key.isEmpty ? null : f.key,
                  ),
                ),
                trailing: _prefs.fontFamily == f.key
                    ? Icon(Icons.check, size: 18, color: _palette.caret)
                    : null,
                onTap: () {
                  setState(() => _prefs.fontFamily = f.key);
                  _state?.updatePrefs((p) => p.fontFamily = f.key);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _insertMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _palette.uiBar,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _insertTile(ctx, '分隔符　◆　◆　◆', '\n◇◇◇\n'),
            _insertTile(ctx, '星号分隔　* * *', '\n* * *\n'),
            _insertTile(ctx, '时间戳', '\n${DateTime.now().toString().substring(0, 16)}\n'),
            _insertTile(ctx, '省略号', '……'),
            _insertTile(ctx, '破折号', '——'),
            _insertTile(ctx, '场景切换（空行 + 分隔）', '\n\n　　　　　　　　　　\n\n'),
          ],
        ),
      ),
    );
  }

  Widget _insertTile(BuildContext ctx, String label, String text) {
    return ListTile(
      title: Text(label, style: TextStyle(fontSize: 13.5, color: _palette.text)),
      onTap: () {
        Navigator.pop(ctx);
        _insertText(text);
      },
    );
  }

  void _insertText(String text) {
    final sel = _controller.selection;
    final base = sel.isValid ? sel.start : _controller.text.length;
    final end = sel.isValid ? sel.end : _controller.text.length;
    final current = _controller.text;
    final next = current.replaceRange(base, end, text);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: base + text.length),
    );
  }

  Future<void> _renameChapter() async {
    final name = await promptText(context, title: '章节名', initial: _chapter?.title ?? '');
    if (name == null || name.trim().isEmpty) return;
    final book = _book;
    if (book == null) return;
    await _state!.renameChapter(book, widget.chapterId, name.trim());
    setState(() {});
  }

  void _onMenu(String value) async {
    switch (value) {
      case 'catalog':
        _scaffoldKey.currentState?.openDrawer();
      case 'ref':
        _scaffoldKey.currentState?.openEndDrawer();
      case 'prev':
      case 'next':
        await _jumpChapter(value == 'prev' ? -1 : 1);
      case 'find':
        _openFind();
      case 'selectAll':
        _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
        _focus.requestFocus();
      case 'cut':
        await _copySelection(cut: true);
      case 'copy':
        await _copySelection();
      case 'paste':
        await _pasteFromClipboard();
      case 'bottom':
        _scrollToBottom();
      case 'divider':
        _insertDivider();
      case 'layout':
        await _openLayoutSettings();
      case 'names':
        await _quickNames();
      case 'royalty':
        await _showRoyalty();
      case 'reformat':
        _reformat();
      case 'done':
        final ch = _chapter;
        if (ch == null) return;
        ch.status = ch.status == 'done' ? 'draft' : 'done';
        await _state?.updateBook(_book!);
        setState(() {});
        if (mounted) toast(context, ch.status == 'done' ? '已标记完成' : '已改回未完成');
      case 'export':
        await _exportChapter();
      case 'history':
        await _openHistory();
      case 'sensitive':
        await _openSensitive();
      case 'lock':
        await _flush(force: true);
        if (mounted) await showLockDialog(context);
      case 'pomodoro':
        await _flush(force: true);
        if (mounted) await showPomodoroSheet(context);
      case 'focus':
        setState(() => _immersive = true);
    }
  }

  // ---------------- 编辑辅助 ----------------

  Future<void> _copySelection({bool cut = false}) async {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) {
      toast(context, '先选中一段文字');
      return;
    }
    final text = _controller.text.substring(sel.start, sel.end);
    await Clipboard.setData(ClipboardData(text: text));
    if (cut) {
      _controller.value = TextEditingValue(
        text: _controller.text.replaceRange(sel.start, sel.end, ''),
        selection: TextSelection.collapsed(offset: sel.start),
      );
      _focus.requestFocus();
    }
    if (mounted) toast(context, cut ? '已剪切' : '已复制 ${text.length} 字');
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    final sel = _controller.selection;
    final start = sel.isValid ? sel.start : _controller.text.length;
    final end = sel.isValid ? sel.end : _controller.text.length;
    _controller.value = TextEditingValue(
      text: _controller.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _focus.requestFocus();
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
    _focus.requestFocus();
  }

  void _insertDivider() {
    final sel = _controller.selection;
    final at = sel.isValid ? sel.start : _controller.text.length;
    final raw = _controller.text;
    final prefix = at > 0 && !raw.substring(0, at).endsWith('\n') ? '\n' : '';
    final insert = '$prefix　　　　＊　　＊　　＊\n';
    _controller.value = TextEditingValue(
      text: raw.replaceRange(at, sel.isValid ? sel.end : at, insert),
      selection: TextSelection.collapsed(offset: at + insert.length),
    );
    _focus.requestFocus();
  }

  Future<void> _showRoyalty() async {
    final state = _state;
    if (state == null) return;
    final book = _book;
    final ctrl = TextEditingController(text: '50');
    final price = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('稿费预测'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('本章 $_words 字 · 全书 ${book?.words ?? 0} 字',
                  style: const TextStyle(fontSize: 12.5, height: 1.7)),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '千字单价（元）', isDense: true),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 8),
              const Text('按签约保底/买断单价估算，不含平台分成与税。',
                  style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim()) ?? 50),
            child: const Text('算一下'),
          ),
        ],
      ),
    );
    if (price == null || !mounted) return;
    final chapterFee = _words / 1000 * price;
    final bookFee = (book?.words ?? 0) / 1000 * price;
    final days = _words <= 0 ? 0 : (book?.targetWords ?? 0) / (_words == 0 ? 1 : _words);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('稿费预测'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _feeRow('本章', '¥ ${chapterFee.toStringAsFixed(1)}'),
            _feeRow('全书', '¥ ${bookFee.toStringAsFixed(0)}'),
            if (days > 0) _feeRow('按本章日更写满目标', '约 ${days.toStringAsFixed(0)} 天'),
            const SizedBox(height: 8),
            const Text('仅供参考，实际以合同为准。',
                style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
      ),
    );
  }

  Widget _feeRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Future<void> _quickNames() async {
    final gen = NameGen();
    var mode = '人名';
    var names = gen.generate(mode);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('随机取名'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  children: NameGen.modes
                      .map((m) => ChoiceChip(
                            label: Text(m, style: const TextStyle(fontSize: 11)),
                            selected: mode == m,
                            showCheckmark: false,
                            selectedColor: AppColors.accent,
                            labelStyle: TextStyle(
                                fontSize: 11, color: mode == m ? Colors.white : AppColors.inkSoft),
                            onSelected: (_) => setLocal(() {
                              mode = m;
                              names = gen.generate(mode);
                            }),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: names
                      .map((n) => ActionChip(
                            label: Text(n, style: const TextStyle(fontSize: 12.5, letterSpacing: 1)),
                            onPressed: () {
                              final sel = _controller.selection;
                              final at = sel.isValid ? sel.start : _controller.text.length;
                              _controller.value = TextEditingValue(
                                text: _controller.text.replaceRange(
                                    at, sel.isValid ? sel.end : at, n),
                                selection: TextSelection.collapsed(offset: at + n.length),
                              );
                              Navigator.pop(ctx);
                              _focus.requestFocus();
                            },
                          ))
                      .toList(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => setLocal(() => names = gen.generate(mode)),
              child: const Text('换一批'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
          ],
        ),
      ),
    );
  }

  Future<void> _openLayoutSettings() async {
    final state = _state;
    if (state == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Widget sw(String title, String hint, bool value, ValueChanged<bool> onChanged) {
            return SwitchListTile.adaptive(
              dense: true,
              title: Text(title, style: const TextStyle(fontSize: 13)),
              subtitle: Text(hint, style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
              value: value,
              activeThumbColor: AppColors.accent,
              onChanged: (v) async {
                setLocal(() {});
                await state.updatePrefs((p) {
                  onChanged(v);
                });
                _prefs = state.prefs;
                setState(() {});
              },
            );
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(left: 12, bottom: 4),
                    child: Text('排版与写作辅助',
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  ),
                  sw('段间空一行', '回车后两段之间自动留空行', _prefs.blankLineBetweenParagraphs,
                      (v) => _prefs.blankLineBetweenParagraphs = v),
                  sw('自动配对标点', '键入 “ （ 《 时自动补右半边', _prefs.autoPairPunctuation,
                      (v) => _prefs.autoPairPunctuation = v),
                  sw('中英文之间加空格', '「他说OK」变成「他说 OK」', _prefs.spaceBetweenCnEn,
                      (v) => _prefs.spaceBetweenCnEn = v),
                  sw('段落聚焦', '当前段之外整体变淡', _prefs.paragraphFocus, (v) {
                    _prefs.paragraphFocus = v;
                    _controller.paragraphFocus = v;
                  }),
                  sw('背景网格线', '按行距画横线', _prefs.gridLines, (v) => _prefs.gridLines = v),
                  sw('标记人物卡姓名', '正文里的角色名加虚线下划线', _prefs.autoMarkCards, (v) {
                    _prefs.autoMarkCards = v;
                    _controller.markCards = v;
                  }),
                  sw('打字机模式', '输入时保持光标行居中', _prefs.typewriter,
                      (v) => _prefs.typewriter = v),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        const Text('敏感词处理', style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        DropdownButton<String>(
                          value: _prefs.sensitiveMode,
                          underline: const SizedBox.shrink(),
                          style: const TextStyle(fontSize: 12, color: AppColors.ink),
                          items: const [
                            DropdownMenuItem(value: 'highlight', child: Text('只高亮')),
                            DropdownMenuItem(value: 'mask', child: Text('替换为＊')),
                            DropdownMenuItem(value: 'split', child: Text('加分隔线')),
                          ],
                          onChanged: (v) async {
                            if (v == null) return;
                            await state.updatePrefs((p) => p.sensitiveMode = v);
                            setLocal(() {});
                            setState(() => _prefs = state.prefs);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 历史版本：每 3 分钟留一份，恢复前先把「现在」也存进历史，
  /// 这样「恢复错了」本身还能再被恢复回来。
  Future<void> _openHistory() async {
    final state = _state;
    if (state == null) return;
    await _flush(force: true);
    if (!mounted) return;
    final list = await state.chapterHistory(widget.bookId, widget.chapterId);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 440,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 10, 6),
                child: Row(
                  children: [
                    const Icon(Icons.history, size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    const Text('历史版本',
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Text('${list.length} 份 · 每 3 分钟自动留一份',
                        style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: list.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            '还没有历史版本。\n继续写几分钟，系统会按间隔自动留一份；\n这里不会记录每一次敲键。',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, height: 1.8, color: AppColors.inkSoft),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final h = list[i];
                          return InkWell(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () => _restoreHistory(ctx, h),
                            child: Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: AppColors.line, width: 0.7),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(_historyTime(h.at),
                                          style: const TextStyle(
                                              fontSize: 12, fontWeight: FontWeight.w600)),
                                      const SizedBox(width: 8),
                                      Text('${h.length} 字符',
                                          style: const TextStyle(
                                              fontSize: 10.5, color: AppColors.inkSoft)),
                                      const Spacer(),
                                      const Text('点击恢复',
                                          style: TextStyle(
                                              fontSize: 10, color: AppColors.accent)),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(h.preview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11.5, height: 1.55, color: AppColors.inkSoft)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _restoreHistory(BuildContext sheetContext, HistoryEntry entry) async {
    final state = _state;
    if (state == null) return;
    final ok = await confirm(
      sheetContext,
      title: '恢复到这个版本？',
      message: '当前正文会先存成一份新的历史版本，恢复后仍可再找回。',
      confirm: '恢复',
    );
    if (!ok) return;
    await Repository.saveHistoryIfNeeded(
      widget.bookId,
      widget.chapterId,
      _controller.text,
      force: true,
    );
    final text = await state.readHistory(entry);
    if (!mounted) return;
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    await _flush(force: true);
    if (!mounted) return;
    if (sheetContext.mounted) Navigator.pop(sheetContext);
    toast(context, '已恢复');
  }

  String _historyTime(DateTime t) {
    final d = DateTime.now().difference(t);
    String two(int v) => v.toString().padLeft(2, '0');
    final clock = '${two(t.hour)}:${two(t.minute)}';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前 · $clock';
    if (d.inHours < 24) return '${d.inHours} 小时前 · $clock';
    return '${t.month} 月 ${t.day} 日 $clock';
  }

  // ---------------- 敏感词 ----------------

  Future<void> _openSensitive() async {
    final state = _state;
    if (state == null) return;
    if (state.sensitiveWords.isEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('还没有词表'),
          content: const Text(
            '敏感词表由你自己维护：各平台尺度不同，内置一份「通用词库」只会误伤。'
            '先在「工具 → 敏感词」里加几个词，再回来检查。',
            style: TextStyle(fontSize: 12.5, height: 1.7),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('知道了')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('现在添加')),
          ],
        ),
      );
      if (go == true) await _manageWords();
      return;
    }

    var hits = findHits(_controller.text, state.sensitiveWords);
    if (hits.isEmpty) {
      toast(context, '这一章没有命中词表里的词');
      return;
    }
    final words = state.sensitiveWords;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 10, 6),
                child: Row(
                  children: [
                    const Icon(Icons.gpp_maybe_outlined, size: 18, color: AppColors.danger),
                    const SizedBox(width: 6),
                    Text('命中 ${hits.length} 处',
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Text('词表 ${words.length} 个', style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _manageWords();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.accent,
                          side: const BorderSide(color: AppColors.line),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('管理词表', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          final masked = applySensitiveMode(
                            _controller.text,
                            hits,
                            _prefs.sensitiveMode,
                          );
                          _controller.text = masked;
                          _controller.selection =
                              TextSelection.collapsed(offset: masked.length);
                          await _flush(force: true);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            toast(context, _prefs.sensitiveMode == 'split'
                                ? '已用分隔符打断 ${hits.length} 处'
                                : '已屏蔽 ${hits.length} 处');
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.danger,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('全部替换为＊', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  itemCount: hits.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final h = hits[i];
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        Navigator.pop(ctx);
                        _controller.selection = TextSelection(baseOffset: h.start, extentOffset: h.end);
                        _scrollToOffset(h.start);
                        _focus.requestFocus();
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.line, width: 0.6),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.danger.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Text(h.word,
                                  style: const TextStyle(fontSize: 10.5, color: AppColors.danger)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                hitContext(_controller.text, h),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _manageWords() async {
    final state = _state;
    if (state == null) return;
    final ctrl = TextEditingController(text: state.sensitiveWords.join('\n'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('敏感词表'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '一行一个词，也可以用顿号、逗号分隔。只存本机，不会上传。',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                minLines: 6,
                maxLines: 10,
                decoration: const InputDecoration(
                  hintText: '例如：\n违禁词A\n违禁词B',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5, height: 1.6),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final words = ctrl.text
        .split(RegExp(r'[\n,，、;；]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await state.saveSensitiveWords(words);
    if (!mounted) return;
    setState(() => _controller.words = state.sensitiveWords);
    toast(context, '词表已更新（${state.sensitiveWords.length} 个）');
  }

  Future<void> _jumpChapter(int direction) async {
    final book = _book;
    final state = _state;
    if (book == null || state == null) return;
    final flat = state.flatChapters(book);
    final idx = flat.indexWhere((e) => e.id == widget.chapterId);
    final next = idx + direction;
    if (idx < 0 || next < 0 || next >= flat.length) {
      toast(context, direction < 0 ? '已经是第一章' : '已经是最后一章');
      return;
    }
    await _switchChapter(flat[next].id);
  }

  void _reformat() {
    final text = _controller.text;
    final lines = text.split('\n');
    var changed = 0;
    final paragraphs = <String>[];
    for (final l in lines) {
      final t = l.trim();
      if (t.isEmpty) continue;
      if (!t.startsWith('　　')) changed++;
      paragraphs.add('　　$t');
    }
    if (paragraphs.isEmpty) {
      toast(context, '正文是空的');
      return;
    }
    // 段间空一行：原版的「段落之间自动空一行」，排版时一并规范
    final formatted = paragraphs.join(_prefs.blankLineBetweenParagraphs ? '\n\n' : '\n');
    if (changed == 0 && formatted == text) {
      toast(context, '段落格式已经是标准格式');
      return;
    }
    _controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    setState(() {});
    toast(context, '已整理 $changed 段');
  }

  Future<void> _exportChapter() async {
    final book = _book;
    final ch = _chapter;
    if (book == null || ch == null) return;
    await _flush(force: true);
    await Store.ensureDir('exports');
    final safe = '${book.title}-${ch.title}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = Store.file('exports/$safe.txt');
    await file.writeAsString('${ch.title}\n\n${_controller.text}', flush: true);
    if (!mounted) return;
    toast(context, '已导出：${file.path}');
  }
}

/// 写作输入时的实时排版：
/// - 回车补两个全角空格（可再空一行）
/// - 键入 “ （ 《 【 「 『 自动补右半边
/// - 中文与英文/数字之间自动补空格
///
/// 这些都在 formatter 里做，而不是在 onChange 里回写 controller ——
/// 后者会让输入法组字中断，中文输入体验直接报废。
class _WriteFormatter extends TextInputFormatter {
  _WriteFormatter({
    required this.autoIndent,
    required this.blankLine,
    required this.autoPair,
    required this.cnEnSpace,
  });

  final bool autoIndent;
  final bool blankLine;
  final bool autoPair;
  final bool cnEnSpace;

  static const _pairs = {
    '“': '”',
    '‘': '’',
    '（': '）',
    '《': '》',
    '【': '】',
    '「': '」',
    '『': '』',
    '〔': '〕',
  };

  static bool _isAsciiWord(int c) =>
      (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isHan(int c) =>
      (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF);

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final added = newValue.text.length - oldValue.text.length;
    if (added != 1 || !newValue.selection.isCollapsed) return newValue;
    final offset = newValue.selection.baseOffset;
    if (offset <= 0 || offset > newValue.text.length) return newValue;

    final inserted = newValue.text[offset - 1];
    var text = newValue.text;
    var caret = offset;

    // 自动配对括号/引号
    if (autoPair && _pairs.containsKey(inserted)) {
      final closer = _pairs[inserted]!;
      final next = offset < text.length ? text[offset] : '';
      if (next != closer) {
        text = '${text.substring(0, offset)}$closer${text.substring(offset)}';
        caret = offset;
      }
    }

    // 中英文之间补空格
    if (cnEnSpace && caret > 0 && caret <= text.length) {
      final prev = caret > 1 ? text.codeUnitAt(caret - 2) : 0;
      final cur = text.codeUnitAt(caret - 1);
      final prevChar = prev == 0 ? '' : String.fromCharCode(prev);
      if ((_isHan(prev) && _isAsciiWord(cur)) || (_isAsciiWord(prev) && _isHan(cur))) {
        if (prevChar != ' ' && prevChar != '\u3000') {
          text = '${text.substring(0, caret - 1)} ${text.substring(caret - 1)}';
          caret += 1;
        }
      }
    }

    // 回车补缩进
    if (autoIndent && text[caret - 1] == '\n') {
      final before = text.substring(0, caret - 1);
      final atLineStart = before.isEmpty || before.endsWith('\n');
      if (atLineStart) {
        final indent = blankLine ? '\n　　' : '　　';
        text = '${text.substring(0, caret)}$indent${text.substring(caret)}';
        caret += indent.length;
      }
    }

    if (text == newValue.text && caret == offset) return newValue;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: caret));
  }
}

/// 带标注的输入控制器：敏感词、人物卡姓名、段落聚焦都在这里合成。
///
/// 只用一个 TextSpan 树，而不是叠几层 Widget —— 叠层会让光标、
/// 选区和输入法候选框全部错位。
///
/// 组字期间一律回退默认实现：这个阶段替换样式会让候选框乱跳。
class _SensitiveController extends TextEditingController {
  List<String> words = const [];
  List<String> cardNames = const [];
  bool markCards = true;
  bool paragraphFocus = false;
  Color highlight = const Color(0x2EE06A5E);
  Color cardColor = const Color(0xFF8A6A3B);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = this.text;
    final composing = value.composing;
    if (text.isEmpty || (composing.isValid && !composing.isCollapsed)) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }

    final ranges = <_MarkRange>[];

    for (final h in findHits(text, words)) {
      ranges.add(_MarkRange(h.start, h.end, bg: highlight));
    }

    if (markCards) {
      final names = cardNames.where((e) => e.trim().length >= 2).toSet().toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      for (final name in names) {
        var from = 0;
        while (from < text.length) {
          final i = text.indexOf(name, from);
          if (i < 0) break;
          ranges.add(_MarkRange(
            i,
            i + name.length,
            color: cardColor,
            decoration: TextDecoration.underline,
            decorationStyle: TextDecorationStyle.dotted,
          ));
          from = i + name.length;
        }
      }
    }

    final caret = value.selection.isValid ? value.selection.baseOffset : -1;
    if (paragraphFocus && caret >= 0 && caret <= text.length) {
      final start = text.lastIndexOf('\n', caret == 0 ? 0 : caret - 1) + 1;
      var end = text.indexOf('\n', caret);
      if (end < 0) end = text.length;
      final dimColor = (style?.color ?? Colors.black).withValues(alpha: 0.28);
      if (start > 0) ranges.add(_MarkRange(0, start, color: dimColor));
      if (end < text.length) ranges.add(_MarkRange(end, text.length, color: dimColor));
    }

    if (ranges.isEmpty) return TextSpan(text: text, style: style);

    final bounds = <int>{0, text.length};
    for (final r in ranges) {
      bounds.add(r.start);
      bounds.add(r.end);
    }
    final points = bounds.toList()..sort();

    final children = <TextSpan>[];
    for (var i = 0; i + 1 < points.length; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (b <= a) continue;
      Color? bg;
      Color? color;
      TextDecoration? deco;
      TextDecorationStyle? decoStyle;
      for (final r in ranges) {
        if (r.start <= a && r.end >= b) {
          if (r.bg != null) bg = r.bg;
          if (r.color != null) color = r.color;
          if (r.decoration != null) {
            deco = r.decoration;
            decoStyle = r.decorationStyle;
          }
        }
      }
      children.add(TextSpan(
        text: text.substring(a, b),
        style: (bg == null && color == null && deco == null)
            ? null
            : TextStyle(
                backgroundColor: bg,
                color: color,
                decoration: deco,
                decorationStyle: decoStyle,
                decorationColor: cardColor,
              ),
      ));
    }
    return TextSpan(style: style, children: children);
  }
}

class _MarkRange {
  const _MarkRange(
    this.start,
    this.end, {
    this.bg,
    this.color,
    this.decoration,
    this.decorationStyle,
  });

  final int start;
  final int end;
  final Color? bg;
  final Color? color;
  final TextDecoration? decoration;
  final TextDecorationStyle? decorationStyle;
}

/// 编辑区背景网格线。
class _GridPainter extends CustomPainter {
  _GridPainter({required this.lineHeight, required this.color, required this.top});

  final double lineHeight;
  final Color color;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    if (lineHeight <= 0) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.5;
    var y = top + lineHeight;
    while (y < size.height) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      y += lineHeight;
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.lineHeight != lineHeight || old.color != color || old.top != top;
}
