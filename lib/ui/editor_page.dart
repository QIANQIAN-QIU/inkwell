import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/files.dart';
import '../core/fonts.dart';
import '../core/typing.dart';
import 'book_info_dialog.dart';
import 'book_page.dart';
import 'generators.dart';
import 'import_page.dart';
import '../core/wordcount.dart';
import '../data/repository.dart';
import '../data/rich_text.dart';
import '../data/sensitive.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_collab_tab.dart';
import 'common.dart';
import 'reference_viewer.dart';
import 'trash_page.dart';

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
    this.scratchBody,
    this.scratchTitle,
    this.onScratchChanged,
    this.initialReading = false,
    this.readingExitLabel,
    this.readingExitPops = false,
  });

  final String bookId;
  final String chapterId;

  /// 从搜索结果跳转时带上的关键词，进入后自动定位到第一处。
  final String? initialQuery;

  /// 临时内容模式：编辑一段不属于章节正文的文本（如小节正文）。
  /// 非空时走与正文完全相同的编辑界面，但只读入 [scratchBody]、保存只回调
  /// [onScratchChanged]，不写章节文件、不写草稿、不记写作时长。
  final String? scratchBody;
  final String? scratchTitle;
  final ValueChanged<String>? onScratchChanged;

  /// 进入即打开阅读模式（只读、隐藏工具栏），用于预览修订后的正文。
  final bool initialReading;
  /// 阅读模式右上角退出按钮的文案；配合 [readingExitPops] 可一步关闭页面。
  final String? readingExitLabel;
  final bool readingExitPops;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> with WidgetsBindingObserver {
  bool get _scratch => widget.scratchBody != null;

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
  List<RichSpan> _styles = [];
  String _lastText = '';
  bool _quickBarOpen = false;
  bool _showNames = false;
  /// 抽屉排序：custom | created | name
  String _sortMode = 'custom';
  final Set<String> _collapsedVolumes = {};
  int? _panel;
  bool _reading = false;
  String _savedAt = '';
  bool _dirty = false;
  bool _discard = false;
  bool _immersive = false;
  /// 正在销毁：dispose 里兜底落盘时不能再 setState。
  bool _disposing = false;

  /// 宽屏工作区（左侧章节栏 + 右侧功能栏）状态。
  bool _wideInit = false;
  bool _wideLeftOpen = true;
  bool _wideRightOpen = true;
  bool _widePunctOpen = false;
  /// 实时统计：码字时间、空闲时间与最近一次输入时刻。
  int _activeSeconds = 0;
  int _idleSeconds = 0;
  DateTime? _lastInputAt;

  int _words = 0;
  int _baseWords = 0;
  int _unflushedSeconds = 0;
  Timer? _draftTimer;
  Timer? _clock;

  double _textWidth = 700;
  double _viewportHeight = 600;
  /// 平板 / 大屏的界面放大系数（手机为 1），见 [uiScaleFor]。
  double _s = 1;
  /// 实际生效的文字缩放：系统字号设置 × 大屏放大系数。
  TextScaler _scaler = TextScaler.noScaling;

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

  /// 宽屏工作区：桌面 / 横屏大平板才常驻左右侧栏，手机与窄屏保持抽屉式。
  bool get _wide => MediaQuery.sizeOf(context).width >= 1100;
  /// 侧栏宽度固定（约 200），文字与按钮放大幅度比正文克制，避免挤爆。
  double get _railS => _s > 1.15 ? 1.15 : _s;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = _wide;
    if (wide && !_wideInit) {
      _wideInit = true;
      _wideRightOpen = MediaQuery.sizeOf(context).width >= 1400;
    } else if (!wide) {
      _wideInit = false;
    }
  }

  Future<void> _bootstrap() async {
    final state = AppScope.read(context);
    _state = state;
    _book = state.bookById(widget.bookId);
    _chapter = _scratch ? null : state.chapterOf(_book!, widget.chapterId);
    _prefs = state.prefs;
    _palette = EditorPalette.byId(_prefs.theme);
    _immersive = _prefs.focusLine;

    // 资料随编辑器一起加载，写作中途查设定不再等 IO
    _extras = await state.extras(widget.bookId);
    _controller.styledNames = [
      for (final c in _extras!.characters)
        if (c.name.trim().isNotEmpty) (c.name.trim(), c.bgColor, c.textColor, c.underline),
      for (final e in _extras!.world)
        if (e.title.trim().isNotEmpty) (e.title.trim(), e.bgColor, e.textColor, e.underline),
    ];
    _controller.words = state.sensitiveWords;
    _controller.markCards = _prefs.autoMarkCards;

    final body = _scratch
        ? widget.scratchBody ?? ''
        : await state.loadBody(widget.bookId, widget.chapterId);
    _styles = _scratch
        ? const <RichSpan>[]
        : await state.loadChapterStyles(widget.bookId, widget.chapterId);
    if (!mounted) return;
    _controller.text = body;
    final q = widget.initialQuery;
    final hasQuery = q != null && q.isNotEmpty;
    // 跳到文末＝上次写作的地方；搜索进入时优先落到命中处
    final caret = (!hasQuery && _prefs.jumpToLastPosition) ? body.length : 0;
    _controller.selection = TextSelection.collapsed(offset: caret);
    _controller.richSpans = _styles;
    _lastText = body;
    _baseWords = TextCounter.count(body, countPunctuation: _prefs.countPunctuation);
    _words = _baseWords;
    if (widget.initialReading) _reading = true;
    setState(() => _loading = false);

    if (hasQuery && body.isNotEmpty) {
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
      _unflushedSeconds++;
      final typing = _lastInputAt != null &&
          DateTime.now().difference(_lastInputAt!) < const Duration(seconds: 5);
      if (typing) {
        _activeSeconds++;
      } else {
        _idleSeconds++;
      }
    });

    // 草稿快照：与正文保存错开，避免同一时刻写两份大文件
    // 临时内容不属于章节，不写草稿，免得下次启动误报
    if (!_scratch) {
      _draftTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (!_dirty || _loading) return;
        state.saveDraft(widget.bookId, widget.chapterId, _controller.text);
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!hasQuery && _prefs.jumpToLastPosition) {
        // 等 TextField 完成一次布局，maxScrollExtent 才有值
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
      } else if (!hasQuery && _scroll.hasClients) {
        _scroll.jumpTo(0);
      }
      _focus.requestFocus();
    });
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
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _draftTimer?.cancel();
    _clock?.cancel();
    _controller.removeListener(_onTextChanged);
    // 兜底：只有不是主动放弃修改时才落盘
    if (!_discard) _flush(force: true);
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    _undo.dispose();
    _findController.dispose();
    _replaceController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final text = _controller.text;
    if (text != _lastText) {

      // 兜底补缩进：部分平台的回车提交不经过 inputFormatters
      final fixed = indentOnInsertedNewline(
        _lastText,
        text,
        _controller.selection.baseOffset,
        enabled: _prefs.autoIndent,
        blankLine: _prefs.blankLineBetweenParagraphs,
      );
      if (fixed.text != text) {
        _lastText = fixed.text;
        _controller.value = TextEditingValue(
          text: fixed.text,
          selection: TextSelection.collapsed(offset: fixed.caret),
        );
        return;
      }
      // 正文一变就同步位移样式区间，否则加粗会粘在错误的字上
      _styles = adjustForEdit(_styles, _lastText, text);
      _controller.richSpans = _styles;
      _lastText = text;
      _lastInputAt = DateTime.now();
    }
    final w = TextCounter.count(text, countPunctuation: _prefs.countPunctuation);
    if (w != _words) {
      setState(() => _words = w);
    }
    if (_findOpen) _recomputeHits();
    _dirty = true;
    // 不再自动落盘：由右上角「保存」、返回时的提示或切章时统一保存
    if (mounted) setState(() {});
  }

  Future<void> _flush({bool force = false}) async {
    if (!force && !_dirty) return;
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    _dirty = false;
    if (mounted && !_disposing) setState(() => _saving = true);
    if (_scratch) {
      widget.onScratchChanged?.call(_controller.text);
      if (mounted && !_disposing) {
        setState(() {
          _saving = false;
          final now = DateTime.now();
          _savedAt = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
        });
      }
      return;
    }
    await state.saveBody(book, widget.chapterId, _controller.text);
    await state.saveChapterStyles(widget.bookId, widget.chapterId, _styles);
    // 正文已落盘，草稿没有存在意义了；留着只会在下次启动时制造假警报
    await state.clearDraft(widget.bookId, widget.chapterId);
    if (_unflushedSeconds > 0) {
      state.addWritingSeconds(_unflushedSeconds);
      _unflushedSeconds = 0;
      await state.flushStats();
    }
    if (!mounted || _disposing) return;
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
      textScaler: _scaler,
      maxLines: null,
    )..layout(maxWidth: _textWidth);
    final pos = tp.getOffsetForCaret(TextPosition(offset: offset.clamp(0, text.length)), Rect.zero);
    final target = pos.dy - _viewportHeight * 0.3;
    _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  TextStyle _textStyle() {
    return TextStyle(
      fontSize: _prefs.fontSize,
      height: _prefs.lineHeight,
      color: _palette.text,
      fontFamily: resolveFontFamily(_prefs.fontFamily),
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

    // 平板 / 大屏：按短边整体放大文字与控件，正文栏同步放宽
    final mq = MediaQuery.of(context);
    _s = uiScaleFor(mq.size);
    final sysScale = mq.textScaler.scale(1.0).clamp(0.5, 3.0).toDouble();
    _scaler = TextScaler.linear(sysScale * _s);

    return MediaQuery(
      data: mq.copyWith(textScaler: _scaler),
      child: CallbackShortcuts(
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
          if (widget.readingExitPops) {
            if (mounted) Navigator.of(context).pop();
            return;
          }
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
          drawer: _wide ? null : _catalogDrawer(),
          body: SafeArea(
            child: Stack(
              children: [
                if (_prefs.editorBgPath.trim().isNotEmpty && File(_prefs.editorBgPath.trim()).existsSync())
                  Positioned.fill(
                    child: Opacity(
                      opacity: 0.16,
                      child: Image.file(
                        File(_prefs.editorBgPath.trim()),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                _wide && !_immersive && !_reading
                    ? _wideWorkspace()
                    : _centerColumn(),
                if (_immersive) _immersiveExit(),
                if (_reading) _readingExit(),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// 中间写作区（窄屏为整页，宽屏位于左右侧栏之间）。
  Widget _centerColumn() {
    return Column(
  children: [
    AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.topCenter,
      child: (_immersive || _reading)
          ? const SizedBox(width: double.infinity)
          : (_wide ? _wideTopBar() : _topBar()),
    ),
    AnimatedSize(
      duration: const Duration(milliseconds: 160),
      child: (_quickBarOpen && !_immersive && !_reading && !_wide)
          ? _featureStrip()
          : const SizedBox(width: double.infinity),
    ),
    Expanded(
      child: LayoutBuilder(
        builder: (context, c) {
          _viewportHeight = c.maxHeight;
          final width = c.maxWidth;
          // 平板 / 大屏按比例放宽正文栏，但最多占屏宽的 88%
          final preferred = _prefs.contentWidth * _s;
          final maxContent = width * 0.88;
          final contentWidth = preferred < maxContent ? preferred : maxContent;
          _textWidth = contentWidth;
          return Center(
            child: SizedBox(
              width: contentWidth,
              child: Column(
                children: [
                  _chapterHeader(),
                  Expanded(
                    child: Stack(
                      children: [
                  if (_prefs.gridLines)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _GridPainter(
                            lineHeight:
                                _scaler.scale(_prefs.fontSize) * _prefs.lineHeight,
                            color: _palette.divider.withValues(alpha: 0.5),
                            top: 14 * _s,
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
                readOnly: _reading,
                textAlign: _alignValue(),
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
                  WriteFormatter(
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
                  contentPadding: EdgeInsets.symmetric(vertical: 14 * _s),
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
                ],
              ),
            ),
          );
        },
      ),
    ),
    if (_findOpen) _findPanel(),
    if (_showNames && _wide) _nameStrip(),
    if (_wide && _panel != null) _panelBody(),
    AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.bottomCenter,
      child: (_immersive || _reading)
          ? const SizedBox(width: double.infinity)
          : (_wide
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_widePunctOpen) _bottomBar(),
                    _wideStatusBar(),
                  ],
                )
              : _bottomBar()),
    ),
  ],
    );
  }


  // ---------------- 宽屏工作区（桌面 / 横屏大平板） ----------------

  Widget _wideWorkspace() {
    final screenW = MediaQuery.sizeOf(context).width;
    final leftW = screenW < 1400 ? 196.0 : 210.0;
    final rightW = screenW < 1400 ? 236.0 : 260.0;
    return Row(
      children: [
        if (_wideLeftOpen) SizedBox(width: leftW, child: _wideLeftRail()),
        Expanded(
          child: Stack(
            children: [
              _centerColumn(),
              Positioned(
                left: 0,
                bottom: 36 * _s,
                child: _railToggle(
                  icon: _wideLeftOpen ? Icons.chevron_left : Icons.chevron_right,
                  tip: _wideLeftOpen ? '收起目录' : '展开目录',
                  onTap: () => setState(() => _wideLeftOpen = !_wideLeftOpen),
                ),
              ),
              Positioned(
                right: 0,
                bottom: 36 * _s,
                child: _railToggle(
                  icon: _wideRightOpen ? Icons.chevron_right : Icons.chevron_left,
                  tip: _wideRightOpen ? '收起功能' : '展开功能',
                  onTap: () => setState(() => _wideRightOpen = !_wideRightOpen),
                ),
              ),
            ],
          ),
        ),
        if (_wideRightOpen) SizedBox(width: rightW, child: _wideRightRail()),
      ],
    );
  }

  Widget _railToggle({
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: _palette.uiBar,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: _palette.divider, width: 0.7),
          ),
          child: Center(child: Icon(icon, size: 16, color: _palette.faint)),
        ),
      ),
    );
  }

  Widget _wideToolIcon({
    required IconData icon,
    required String tip,
    required VoidCallback onTap,
    bool active = false,
    double size = 18,
    double? scale,
  }) {
    final k = scale ?? _s;
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: SizedBox(
          width: 34 * k,
          height: 34 * k,
          child: Center(
            child: Icon(
              icon,
              size: size * k,
              color: active ? _toolActive : _palette.text.withValues(alpha: 0.85),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wideDropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    required double width,
  }) {
    return SizedBox(
      width: width * _s,
      height: 34 * _s,
      child: DropdownButton<T>(
        value: value,
        items: items,
        onChanged: onChanged,
        isExpanded: true,
        isDense: true,
        underline: const SizedBox(),
        iconSize: 15 * _s,
        dropdownColor: _palette.uiBar,
        borderRadius: BorderRadius.circular(8),
        style: TextStyle(fontSize: 13, color: _palette.text),
        padding: EdgeInsets.symmetric(horizontal: 7 * _s),
      ),
    );
  }

  Widget _wideTopBar() {
    final sel = _controller.selection;
    final hasSel = sel.isValid && !sel.isCollapsed;
    final fontOptions = <String, String>{
      '': 'PuHuiTi',
      for (final f in kBuiltInFonts) f.$2: f.$1,
      for (final f in _prefs.importedFonts)
        '${f['family']}': '${f['name']}',
    };
    final fontValue = fontOptions.containsKey(_prefs.fontFamily) ? _prefs.fontFamily : '';
    final sizeOptions = [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 32, 36, 40, 48];
    final sizeValue = sizeOptions.contains(_prefs.fontSize.round())
        ? _prefs.fontSize.round()
        : 18;
    final lineOptions = [1.2, 1.4, 1.6, 1.8, 1.9, 2.0, 2.2, 2.4, 2.6, 2.8, 3.0];
    final lineValue = lineOptions.contains(_prefs.lineHeight) ? _prefs.lineHeight : 1.9;

    Widget sep() => Container(
          width: 0.7,
          height: 20 * _s,
          color: _palette.divider,
          margin: EdgeInsets.symmetric(horizontal: 5 * _s),
        );

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 8 * _s, vertical: 5 * _s),
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(bottom: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          height: 36 * _s,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _wideToolIcon(
                icon: Icons.arrow_back_ios_new,
                tip: '返回（有修改会提示保存）',
                size: 17,
                onTap: _close,
              ),
              sep(),
              _wideDropdown<String>(
                value: fontValue,
                width: 92,
                items: [
                  for (final e in fontOptions.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) {
                  if (v != null) _updatePrefs((p) => p.fontFamily = v);
                },
              ),
              SizedBox(width: 4 * _s),
              _wideDropdown<int>(
                value: sizeValue,
                width: 56,
                items: [
                  for (final v in sizeOptions)
                    DropdownMenuItem(value: v, child: Text('$v')),
                ],
                onChanged: (v) {
                  if (v != null) _updatePrefs((p) => p.fontSize = v.toDouble());
                },
              ),
              SizedBox(width: 4 * _s),
              _wideDropdown<double>(
                value: lineValue,
                width: 78,
                items: [
                  for (final v in lineOptions)
                    DropdownMenuItem(value: v, child: Text('${v.toStringAsFixed(1)}倍行距')),
                ],
                onChanged: (v) {
                  if (v != null) _updatePrefs((p) => p.lineHeight = v);
                },
              ),
              sep(),
              _wideToolIcon(
                icon: Icons.format_bold,
                tip: '加粗',
                active: hasSel && hasStyleAt(_styles, sel.start, sel.end, RichStyle.bold),
                onTap: () => _applyRich(RichStyle.bold),
              ),
              _wideToolIcon(
                icon: Icons.format_italic,
                tip: '斜体',
                active: hasSel && hasStyleAt(_styles, sel.start, sel.end, RichStyle.italic),
                onTap: () => _applyRich(RichStyle.italic),
              ),
              _wideToolIcon(
                icon: Icons.format_underlined,
                tip: '下划线',
                active: hasSel && hasStyleAt(_styles, sel.start, sel.end, RichStyle.underline),
                onTap: () => _applyRich(RichStyle.underline),
              ),
              sep(),
              _wideToolIcon(
                icon: Icons.format_align_left,
                tip: '左对齐',
                active: _prefs.textAlign == 'left',
                onTap: () => _updatePrefs((p) => p.textAlign = 'left'),
              ),
              _wideToolIcon(
                icon: Icons.format_align_center,
                tip: '居中',
                active: _prefs.textAlign == 'center',
                onTap: () => _updatePrefs((p) => p.textAlign = 'center'),
              ),
              _wideToolIcon(
                icon: Icons.format_align_right,
                tip: '右对齐',
                active: _prefs.textAlign == 'right',
                onTap: () => _updatePrefs((p) => p.textAlign = 'right'),
              ),
              sep(),
              _wideToolIcon(
                icon: Icons.search,
                tip: '查找替换（Ctrl+F）',
                onTap: _openFind,
              ),
              _wideToolIcon(
                icon: Icons.person_add_alt_1_outlined,
                tip: '插入名称',
                active: _showNames,
                onTap: _toggleNames,
              ),
              _wideToolIcon(
                icon: Icons.undo,
                tip: '撤销',
                onTap: () {
                  _undo.undo();
                  _focus.requestFocus();
                },
              ),
              _wideToolIcon(
                icon: Icons.redo,
                tip: '重做',
                onTap: () {
                  _undo.redo();
                  _focus.requestFocus();
                },
              ),
              _wideToolIcon(
                icon: Icons.format_list_bulleted,
                tip: '一键排版',
                onTap: _reformat,
              ),
              _wideToolIcon(
                icon: Icons.settings_ethernet,
                tip: '标点工具条',
                active: _widePunctOpen,
                onTap: () => setState(() => _widePunctOpen = !_widePunctOpen),
              ),
              sep(),
              _wideToolIcon(
                icon: _prefs.theme == EditorPalette.night.id
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
                tip: '夜间 / 日间',
                onTap: _toggleTheme,
              ),
              _wideToolIcon(
                icon: Icons.save_outlined,
                tip: '保存',
                active: _dirty,
                onTap: _manualSave,
              ),
              _wideToolIcon(
                icon: Icons.more_horiz,
                tip: '更多',
                onTap: _openMoreSheet,
              ),
              SizedBox(width: 10 * _s),
              _wordPill(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wideRailButton(IconData icon, String label, VoidCallback onTap) {
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 34 * _railS,
          decoration: BoxDecoration(
            color: _palette.text,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: _palette.bg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wideLeftRail() {
    final book = _book;
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(_scaler.scale(1.0) / _s * _railS),
      ),
      child: Container(
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(right: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Row(
              children: [
                Expanded(
                  child: _wideRailButton(Icons.library_add_outlined, '新建卷', _newVolumeFromEditor),
                ),
                SizedBox(width: 6),
                Expanded(
                  child: _wideRailButton(Icons.add_circle_outline, '新建章', _newChapterFromEditor),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _wideToolIcon(
                  icon: Icons.arrow_circle_down_outlined,
                  tip: '导入章节',
                  scale: _railS,
                  onTap: _importChapterFromEditor),
              _wideToolIcon(
                  icon: Icons.delete_outline,
                  tip: '回收站',
                  scale: _railS,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TrashPage()),
                  )),
              _wideToolIcon(icon: Icons.sync, tip: '同步', scale: _railS, onTap: _syncFromEditor),
              _wideToolIcon(
                  icon: Icons.info_outlined,
                  tip: '作品信息',
                  scale: _railS,
                  onTap: book == null
                      ? () {}
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => BookInfoPage(book: book)),
                          )),
            ],
          ),
          Divider(height: 0.7, color: _palette.divider),
          SizedBox(
            height: 38 * _s,
            child: Row(
              children: [
                Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: _sortTab('custom', '自定义'))),
                _sortDivider(),
                Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: _sortTab('created', '创建时间'))),
                _sortDivider(),
                Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: _sortTab('name', '名称'))),
              ],
            ),
          ),
          Divider(height: 0.7, color: _palette.divider),
          Expanded(
            child: book == null
                ? const SizedBox()
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      for (final v in book.volumes) ...[
                        _volumeTile(v),
                        if (!_collapsedVolumes.contains(v.id))
                          for (final c in _sortedChapters(v.chapters)) _catalogTile(c),
                      ],
                    ],
                  ),
          ),
        ],
      ),
      ),
    );
  }

  Future<void> _newVolumeFromEditor() async {
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    final suggested = '第${cnNum(book.volumes.length + 1)}卷';
    final name = await promptText(context, title: '新增卷', initial: suggested, hint: suggested);
    if (name == null) return;
    final v = state.addVolume(book.id, name.trim().isEmpty ? suggested : name.trim());
    if (!mounted) return;
    setState(() => _book = state.bookById(book.id));
    toast(context, '已新建「${v.title}」');
  }

  Future<void> _syncFromEditor() async {
    final state = _state;
    if (state == null) return;
    if (!state.sync.configured) {
      toast(context, '同步未开启，请到「设置」里配置');
      return;
    }
    await _flush(force: true);
    if (!mounted) return;
    await state.autoSync();
    if (!mounted) return;
    toast(context, '同步检查完成');
  }

  Widget _wideRightRail() {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(_scaler.scale(1.0) / _s * _railS),
      ),
      child: _wideRightRailBody(),
    );
  }

  Widget _wideRightRailBody() {
    // 与窄屏「功能」快捷条一一对应，并补上资料速查
    final items = <({IconData icon, String label, VoidCallback onTap})>[
      (icon: Icons.psychology_alt_outlined, label: '生成器', onTap: () {
        showGeneratorMenu(context, onInsert: (text) => _insertRaw(text));
      }),
      (icon: Icons.edit_outlined, label: '灵感随笔', onTap: _openNotesSheet),
      (icon: Icons.history, label: '时光机', onTap: _openHistory),
      (icon: Icons.find_replace, label: '查找替换', onTap: _openFind),
      (icon: Icons.article_outlined, label: '排版设置', onTap: _openLayoutSettings),
      (icon: Icons.content_copy, label: '复制标题', onTap: _copyTitle),
      (icon: Icons.content_copy_outlined, label: '复制正文', onTap: _copyBody),
      (icon: Icons.manage_search, label: '敏感词检测', onTap: _openSensitive),
      (icon: Icons.menu_book_outlined, label: '资料速查', onTap: _openReference),
    ];
    return Container(
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(left: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Text('功能',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _palette.text)),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final item = items[i];
                return Tooltip(
                  message: item.label,
                  child: InkWell(
                    onTap: item.onTap,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      decoration: BoxDecoration(
                        color: _palette.bg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _palette.divider, width: 0.7),
                      ),
                      child: Center(
                        child: Icon(item.icon, size: 20 * _railS, color: _palette.text),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Divider(height: 16, color: _palette.divider),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Text('实时统计',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _palette.text)),
                const Spacer(),
                InkWell(
                  onTap: () => _updatePrefs((p) => p.showStats = !p.showStats),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                    child: Text(
                      _prefs.showStats ? '隐藏' : '显示',
                      style: TextStyle(fontSize: 11, color: _palette.faint),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_prefs.showStats)
            Padding(
              padding: EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: _WideStatsCard(
                palette: _palette,
                supplier: () {
                  final words = (_words - _baseWords).clamp(0, 1 << 30);
                  return (
                    words: words,
                    speed: _activeSeconds > 0 ? words * 60.0 / _activeSeconds : 0.0,
                    active: _activeSeconds,
                    idle: _idleSeconds,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _wideStatusBar() {
    final state = _state;
    final total = state?.books.fold<int>(0, (s, b) => s + b.words) ?? 0;
    final rec = state?.syncHistory.records.firstOrNull;
    final syncText = rec == null
        ? '未同步'
        : '${rec.ok ? '同步成功' : '同步失败'} ${rec.at.toString().substring(0, 19).replaceAll('T', ' ')}';
    return Container(
      width: double.infinity,
      height: 28 * _s,
      padding: EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(top: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: Row(
        children: [
          Text('全书 $total 字 · 本章 $_words 字',
              style: TextStyle(fontSize: 11, color: _palette.faint)),
          const Spacer(),
          Text(syncText, style: TextStyle(fontSize: 11, color: _palette.faint)),
        ],
      ),
    );
  }

  // ---------------- 顶栏 ----------------

  Future<void> _manualSave() async {
    if (!_dirty && !_saving) {
      toast(context, '没有需要保存的修改');
      return;
    }
    await _flush(force: true);
    if (mounted) toast(context, '已保存');
  }

  Future<void> _resetContent() async {
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    final ok = await confirm(
      context,
      title: '重置为上次保存的内容？',
      message: '当前还没保存的修改会全部丢失。',
      confirm: '重置',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final body = _scratch
        ? widget.scratchBody ?? ''
        : await state.loadBody(widget.bookId, widget.chapterId);
    if (!mounted) return;
    _styles = _scratch
        ? const <RichSpan>[]
        : await state.loadChapterStyles(widget.bookId, widget.chapterId);
    if (!mounted) return;
    _controller.value = TextEditingValue(
      text: body,
      selection: TextSelection.collapsed(offset: body.length),
    );
    _controller.richSpans = _styles;
    setState(() => _dirty = false);
    if (!_scratch) unawaited(state.clearDraft(widget.bookId, widget.chapterId));
    toast(context, _scratch ? '已重置为打开时的内容' : '已重置为上次保存的内容');
  }

  Widget _topBar() {
    final compact = MediaQuery.sizeOf(context).width < 520;
    final box = (compact ? 34.0 : 42.0) * _s;
    return Container(
      padding: EdgeInsets.fromLTRB(8 * _s, 6 * _s, 10 * _s, 6 * _s),
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(bottom: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: Row(
        children: [
          _topIcon(
            icon: Icons.arrow_back_ios_new,
            size: 18,
            tip: '返回（有修改会提示保存）',
            onTap: _close,
            box: box,
          ),
          if (!_scratch)
            _topIcon(
              tip: '卷和章',
              onTap: () => _scaffoldKey.currentState?.openDrawer(),
              child: _chapterListIcon(),
              box: box,
            ),
          _topIcon(
            icon: _prefs.theme == EditorPalette.night.id
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            size: 23,
            tip: '夜间 / 日间',
            onTap: _toggleTheme,
            box: box,
          ),
          _topIcon(
            tip: '功能',
            active: _quickBarOpen,
            onTap: () => setState(() => _quickBarOpen = !_quickBarOpen),
            child: _featureGridIcon(),
            box: box,
          ),
          SizedBox(width: 12 * _s),
          _wordPill(),
          const Spacer(),
          _topIcon(
            icon: Icons.restore,
            size: 21,
            tip: _scratch ? '重置为打开时的内容' : '重置为上次保存',
            onTap: _resetContent,
            box: box,
          ),
          _topIcon(
            icon: Icons.save_outlined,
            size: 21,
            tip: '保存',
            active: _dirty,
            onTap: _manualSave,
            box: box,
          ),
          if (!compact && !_scratch)
            _topIcon(
              icon: Icons.add_circle_outline,
              size: 24,
              tip: '新增章节',
              onTap: _newChapterFromEditor,
              box: box,
            ),
          if (!_scratch)
            _topIcon(
              tip: '更多',
              onTap: _openMoreSheet,
              child: _moreCircleIcon(),
              box: box,
            ),
        ],
      ),
    );
  }

  Widget _topIcon({
    IconData? icon,
    double size = 20,
    required String tip,
    required VoidCallback onTap,
    bool active = false,
    Widget? child,
    double box = 42,
  }) {
    final color = active ? _toolActive : _palette.text;
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: box,
          height: 40 * _s,
          child: Center(
            child: Transform.scale(
              scale: _s,
              child: child ?? Icon(icon, size: size, color: color),
            ),
          ),
        ),
      ),
    );
  }

  /// 卷和章：圆角方框里三条横线，末行短一截
  Widget _chapterListIcon() {
    final c = _palette.text;
    Widget line(double w) => Container(width: w, height: 1.7, color: c);
    return Container(
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        border: Border.all(color: c, width: 1.6),
        borderRadius: BorderRadius.circular(3.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(left: 3.4), child: line(11.5)),
          const SizedBox(height: 2.4),
          Padding(padding: const EdgeInsets.only(left: 3.4), child: line(11.5)),
          const SizedBox(height: 2.4),
          Padding(padding: const EdgeInsets.only(left: 3.4), child: line(6.5)),
        ],
      ),
    );
  }

  /// 功能：四个小方块，右下角是菱形
  Widget _featureGridIcon() {
    final c = _quickBarOpen ? _toolActive : _palette.text;
    Widget sq(double s, {bool diamond = false}) => Transform.rotate(
          angle: diamond ? 0.7854 : 0,
          child: Container(
            width: s,
            height: s,
            decoration: BoxDecoration(
              border: Border.all(color: c, width: 1.6),
              borderRadius: BorderRadius.circular(2.4),
            ),
          ),
        );
    return SizedBox(
      width: 21,
      height: 21,
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, child: sq(8)),
          Positioned(right: 0, top: 0, child: sq(8)),
          Positioned(left: 0, bottom: 0, child: sq(8)),
          Positioned(right: 0.6, bottom: 0.6, child: sq(6.6, diamond: true)),
        ],
      ),
    );
  }

  /// 更多：圆圈里三个点
  Widget _moreCircleIcon() {
    final c = _palette.text;
    return Container(
      width: 21,
      height: 21,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: c, width: 1.6),
      ),
      child: Center(child: Icon(Icons.more_horiz, size: 12, color: c)),
    );
  }

  Widget _wordPill() {
    final status = _saving ? '保存中' : (_dirty ? '有未保存的修改' : (_savedAt.isEmpty ? '已保存' : '已存 $_savedAt'));
    return Tooltip(
      message: status,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 9 * _s, vertical: 3 * _s),
        decoration: BoxDecoration(
          color: _toolActive,
          borderRadius: BorderRadius.circular(11 * _s),
        ),
        child: Text(
          '${groupDigits(_words)}字',
          style: const TextStyle(fontSize: 11.5, color: Colors.white, height: 1.2),
        ),
      ),
    );
  }

  Future<void> _toggleTheme() async {
    final state = _state;
    if (state == null) return;
    final next = nextThemeId(_prefs.theme);
    // 先本地切换，别让一次落盘失败拖住界面反馈
    setState(() {
      _prefs.theme = next;
      _palette = EditorPalette.byId(next);
    });
    unawaited(state.updatePrefs((p) => p.theme = next).catchError((_) {}));
  }

  // ---------------- 底栏 ----------------

  static const Color _toolActive = Color(0xFFF07A2E);

  /// 最近一次点过的文字颜色（颜色卡上打勾用，纯展示）
  Color _colorMark = const Color(0xFF1F1F1F);

  Color _toolInk(bool active) =>
      active ? _toolActive : _palette.text.withValues(alpha: 0.82);

  Widget _bottomBar() {
    final showTabs = _panel != null;
    return Container(
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(top: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_panel != null) _panelBody(),
            if (_showNames) _nameStrip(),
            // 整条工具条永远水平居中：窄屏整体等比缩小，不换行、也不靠左
            Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  height: 44 * _s,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _toolBtn(
                        tip: '文字设置',
                        active: showTabs,
                        onTap: () => _togglePanel(0),
                        child: _gearIcon(showTabs),
                      ),
                      _toolBtn(
                        tip: '插入名称',
                        active: _showNames,
                        onTap: _toggleNames,
                        child: _nameIcon(_showNames),
                      ),
                      _toolBtn(
                        tip: '一键排版',
                        active: false,
                        onTap: _reformat,
                        child: Icon(
                          Icons.format_list_bulleted,
                          size: 20,
                          color: _toolInk(false),
                        ),
                      ),
                      _sep(),
                      if (showTabs) ...[
                        _letterBtn('A', 0),
                        _letterBtn('字', 1),
                        _letterBtn('版', 2),
                        _letterBtn('…', 3),
                      ] else ...[
                        _punct('，'),
                        _punct('。'),
                        _punct('“”'),
                        _punct('：'),
                        _punct('…'),
                        _punct('！'),
                      ],
                      _sep(),
                      _toolBtn(
                        tip: '撤销',
                        active: false,
                        icon: Icons.undo,
                        iconSize: 22,
                        onTap: () {
                          _undo.undo();
                          _focus.requestFocus();
                        },
                      ),
                      _toolBtn(
                        tip: '重做',
                        active: false,
                        icon: Icons.redo,
                        iconSize: 22,
                        onTap: () {
                          _undo.redo();
                          _focus.requestFocus();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolBtn({
    required String tip,
    required bool active,
    required VoidCallback onTap,
    IconData? icon,
    double iconSize = 20,
    Widget? child,
  }) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 38 * _s,
          height: 44 * _s,
          child: Center(
            child: Transform.scale(
              scale: _s,
              child: child ?? Icon(icon, size: iconSize, color: _toolInk(active)),
            ),
          ),
        ),
      ),
    );
  }

  /// 六边形套圆点（设置）
  Widget _gearIcon(bool active) {
    final color = _toolInk(active);
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.hexagon_outlined, size: 22, color: color),
          Container(
            width: 4.5,
            height: 4.5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        ],
      ),
    );
  }

  /// 人像 + 笔（插入名称），对齐参考图里的「小人带笔」
  Widget _nameIcon(bool active) {
    final color = _toolInk(active);
    return SizedBox(
      width: 24,
      height: 24,
      child: Stack(
        children: [
          Positioned(
            left: 1,
            top: 1,
            child: Icon(Icons.person_outline, size: 21, color: color),
          ),
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: _palette.uiBar,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.edit, size: 11, color: color),
            ),
          ),
        ],
      ),
    );
  }

  void _toggleNames() {
    setState(() {
      _showNames = !_showNames;
      if (_showNames) _panel = null;
    });
  }

  Widget _nameStrip() {
    final names = _state?.prefs.quickNames ?? const <QuickName>[];
    return Container(
      height: 46 * _s,
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(
          top: BorderSide(color: _palette.divider, width: 0.7),
          bottom: BorderSide(color: _palette.divider, width: 0.7),
        ),
      ),
      child: Row(
        children: [
          Tooltip(
            message: '添加快捷名称',
            child: InkWell(
              onTap: _addQuickName,
              child: SizedBox(
                width: 42 * _s,
                height: 46 * _s,
                child: Center(
                  child: Icon(Icons.add_circle_outline,
                      size: 22 * _s, color: AppColors.inkSoft),
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final n in names)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        label: Text(n.name, style: TextStyle(fontSize: 13, color: _palette.text)),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        backgroundColor: _palette.bg,
                        side: BorderSide(color: _palette.divider, width: 0.7),
                        onPressed: () {
                          _insertRaw(n.name);
                          _focus.requestFocus();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          Tooltip(
            message: '管理快捷名称',
            child: InkWell(
              onTap: _openQuickNames,
              child: SizedBox(
                width: 36 * _s,
                height: 46 * _s,
                child: Center(
                  child: Icon(Icons.more_vert, size: 19 * _s, color: AppColors.inkSoft),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _togglePanel(int index) {
    setState(() {
      _panel = _panel == index ? null : index;
      if (_panel != null) _showNames = false;
    });
  }

  Widget _letterBtn(String label, int index) {
    final active = _panel == index;
    return InkWell(
      onTap: () => _togglePanel(index),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: (MediaQuery.sizeOf(context).width < 430 ? 7 : 13) * _s,
          vertical: 8 * _s,
        ),
        decoration: BoxDecoration(
          color: active ? _palette.divider.withValues(alpha: 0.35) : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: active ? _palette.text : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            color: active ? _palette.text : _palette.text.withValues(alpha: 0.82),
          ),
        ),
      ),
    );
  }

  Widget _punct(String chars) {
    return InkWell(
      onTap: () {
        if (chars.length == 2) {
          final sel = _controller.selection;
          final at = sel.isValid ? sel.start : _controller.text.length;
          final end = sel.isValid ? sel.end : at;
          _controller.value = TextEditingValue(
            text: _controller.text.replaceRange(at, end, chars),
            selection: TextSelection.collapsed(offset: at + 1),
          );
        } else {
          _insertRaw(chars);
        }
        _focus.requestFocus();
      },
      child: SizedBox(
        width: (MediaQuery.sizeOf(context).width < 430 ? 27 : 31) * _s,
        height: 44 * _s,
        child: Center(
          child: Text(chars,
              style: TextStyle(
                fontSize: MediaQuery.sizeOf(context).width < 430 ? 14 : 15,
                color: _palette.text,
              )),
        ),
      ),
    );
  }

  Widget _panelBody() {
    final screenH = MediaQuery.sizeOf(context).height;
    final maxH = (330 * _s) < screenH * 0.48 ? 330 * _s : screenH * 0.48;
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: BoxDecoration(
        color: _palette.uiBar,
        border: Border(bottom: BorderSide(color: _palette.divider, width: 0.7)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(12 * _s, 10 * _s, 12 * _s, 12 * _s),
        child: switch (_panel) {
          0 => _stylePanel(),
          1 => _fontPanel(),
          2 => _layoutPanel(),
          _ => _morePanel(),
        },
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets? padding}) {
    return Container(
      width: double.infinity,
      padding: padding ?? EdgeInsets.symmetric(vertical: 4 * _s, horizontal: 10 * _s),
      decoration: BoxDecoration(
        color: _palette.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _palette.divider, width: 0.7),
      ),
      child: child,
    );
  }

  Widget _cellDivider() =>
      Container(width: 0.7, height: 26, color: _palette.divider);

  Widget _markCell(String label, RichStyle style, TextStyle textStyle) {
    final sel = _controller.selection;
    final hasSel = sel.isValid && !sel.isCollapsed;
    final on = hasSel && hasStyleAt(_styles, sel.start, sel.end, style);
    return Expanded(
      child: InkWell(
        onTap: () => _applyRich(style),
        child: Container(
          height: 48 * _s,
          alignment: Alignment.center,
          color: on ? _palette.caret.withValues(alpha: 0.10) : Colors.transparent,
          child: Text(
            label,
            style: textStyle.copyWith(color: on ? _palette.caret : _palette.text),
          ),
        ),
      ),
    );
  }

  /// 分割线图标：实线 / 虚线 / 实线
  Widget _dividerIcon(Color color) {
    Widget solid() => Container(width: 18, height: 1.8, color: color);
    Widget dashed() => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 5; i++)
              Container(
                width: 2.4,
                height: 1.8,
                margin: EdgeInsets.only(right: i == 4 ? 0 : 1.6),
                color: color,
              ),
          ],
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        solid(),
        const SizedBox(height: 2.6),
        dashed(),
        const SizedBox(height: 2.6),
        solid(),
      ],
    );
  }

  Widget _stylePanel() {
    final sel = _controller.selection;
    final hasSel = sel.isValid && !sel.isCollapsed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // B / I / U / 分割线：等宽四格
        _card(
          padding: EdgeInsets.zero,
          child: Row(
            children: [
              _markCell('B', RichStyle.bold,
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              _cellDivider(),
              _markCell('I', RichStyle.italic,
                  const TextStyle(fontStyle: FontStyle.italic, fontSize: 16)),
              _cellDivider(),
              _markCell('U', RichStyle.underline,
                  const TextStyle(decoration: TextDecoration.underline, fontSize: 16)),
              _cellDivider(),
              Expanded(
                child: InkWell(
                  onTap: _insertDivider,
                  child: SizedBox(
                    height: 48 * _s,
                    child: Center(
                      child: _dividerIcon(_palette.text.withValues(alpha: 0.8)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 文字大小
        _card(
          padding: const EdgeInsets.fromLTRB(12, 2, 2, 2),
          child: Row(
            children: [
              Text('文字大小', style: TextStyle(fontSize: 14, color: _palette.text)),
              const Spacer(),
              _miniIcon(Icons.remove, () => _applySizeDelta(-1)),
              SizedBox(
                width: 30 * _s,
                child: Text(
                  '${_prefs.fontSize.round()}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, color: _palette.text),
                ),
              ),
              _miniIcon(Icons.add, () => _applySizeDelta(1)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 颜色：两排六色，当前色打勾
        _card(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            children: [
              for (var row = 0; row < 2; row++) ...[
                if (row > 0)
                  Divider(height: 1, thickness: 0.7, color: _palette.divider),
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 8 * _s),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final c in _paletteColors.skip(row * 6).take(6))
                        InkWell(
                          onTap: () => _applyColor(c),
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 28 * _s,
                            height: 28 * _s,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(color: _palette.divider, width: 0.8),
                            ),
                            child: c.toARGB32() == _colorMark.toARGB32()
                                ? Icon(
                                    Icons.check,
                                    size: 15 * _s,
                                    color: c.computeLuminance() > 0.55
                                        ? Colors.black54
                                        : Colors.white,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!hasSel)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '先选中一段文字，再加粗 / 改色 / 调字号',
              style: TextStyle(fontSize: 10.5, color: _palette.faint),
            ),
          ),
      ],
    );
  }

  static const _paletteColors = [
    Color(0xFFD94A3D), Color(0xFFE08A3C), Color(0xFFE3C33F), Color(0xFF4E9E5C),
    Color(0xFF3F7FD1), Color(0xFF8B5FBF), Color(0xFF1F1F1F), Color(0xFF4A4A4A),
    Color(0xFF8A8A8A), Color(0xFFBFBFBF), Color(0xFFE8E8E8), Color(0xFFFFFFFF),
  ];

  Widget _miniIcon(IconData icon, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Padding(
        padding: EdgeInsets.all(7 * _s),
        child: Icon(icon, size: 17 * _s, color: _palette.text),
      ),
    );
  }

  Widget _alignCell(IconData icon, String value) {
    final on = _prefs.textAlign == value;
    return Expanded(
      child: InkWell(
        onTap: () => _updatePrefs((p) => p.textAlign = value),
        child: Container(
          height: 46 * _s,
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 20 * _s,
            color: on ? _palette.caret : _palette.text.withValues(alpha: 0.8),
          ),
        ),
      ),
    );
  }

  Widget _fontPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final f in _prefs.importedFonts) ...[
          InkWell(
            onTap: () => _updatePrefs((p) => p.fontFamily = '${f['family']}'),
            child: Container(
              padding: EdgeInsets.symmetric(vertical: 10 * _s, horizontal: 4 * _s),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: _palette.divider, width: 0.5)),
              ),
              child: Row(
                children: [
                  Text(
                    '${f['name']}（已导入）',
                    style: TextStyle(
                      fontSize: 14,
                      color: _palette.text,
                      fontFamily: resolveFontFamily('${f['family']}'),
                    ),
                  ),
                  const Spacer(),
                  if (_prefs.fontFamily == f['family'])
                    Icon(Icons.check, size: 20 * _s, color: _palette.text),
                ],
              ),
            ),
          ),
        ],
        for (final f in kBuiltInFonts) ...[
          InkWell(
            onTap: () => _updatePrefs((p) => p.fontFamily = f.$2),
            child: Container(
              padding: EdgeInsets.symmetric(vertical: 10 * _s, horizontal: 4 * _s),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: _palette.divider, width: 0.5)),
              ),
              child: Row(
                children: [
                  Text(
                    f.$1,
                    style: TextStyle(
                      fontSize: 14,
                      color: _palette.text,
                      fontFamily: resolveFontFamily(f.$2),
                    ),
                  ),
                  const Spacer(),
                  if ((_prefs.fontFamily.isEmpty ? 'PuHuiTi' : _prefs.fontFamily) == f.$2)
                    Icon(Icons.check, size: 20 * _s, color: _palette.text),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _layoutPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: _card(
                padding: EdgeInsets.zero,
                child: Row(
                  children: [
                    _alignCell(Icons.format_align_left, 'left'),
                    _cellDivider(),
                    _alignCell(Icons.format_align_center, 'center'),
                    _cellDivider(),
                    _alignCell(Icons.format_align_right, 'right'),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: _card(
                padding: EdgeInsets.zero,
                child: SizedBox(
                  height: 46 * _s,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _miniIcon(Icons.remove, () => _bumpLineHeight(-0.1)),
                      SizedBox(
                        width: 34 * _s,
                        child: Text(
                          _prefs.lineHeight.toStringAsFixed(1),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 15, color: _palette.text),
                        ),
                      ),
                      _miniIcon(Icons.add, () => _bumpLineHeight(0.1)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text('一键排版设置', style: TextStyle(fontSize: 13, color: _palette.faint)),
        const SizedBox(height: 4),
        _card(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Column(
            children: [
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                title: Text('首行缩进',
                    style: TextStyle(fontSize: 13, color: _palette.text)),
                value: _prefs.autoIndent,
                activeThumbColor: _toolActive,
                onChanged: (v) => _updatePrefs((p) => p.autoIndent = v),
              ),
              Divider(height: 1, thickness: 0.7, color: _palette.divider),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                title: Text('段与段之间增加一个空行',
                    style: TextStyle(fontSize: 13, color: _palette.text)),
                value: _prefs.blankLineBetweenParagraphs,
                activeThumbColor: _toolActive,
                onChanged: (v) => _updatePrefs((p) => p.blankLineBetweenParagraphs = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _morePanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => toast(context, '稿费设置暂未开放'),
          child: Container(
            padding: EdgeInsets.symmetric(vertical: 12 * _s, horizontal: 4 * _s),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: _palette.divider, width: 0.5)),
            ),
            child: Row(
              children: [
                Text('稿费设置', style: TextStyle(fontSize: 14, color: _palette.text)),
                const Spacer(),
                Text('0.00 元/千字', style: TextStyle(fontSize: 13, color: _palette.faint)),
              ],
            ),
          ),
        ),
        SwitchListTile.adaptive(
          dense: true,
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          title: Text('聚焦模式', style: TextStyle(fontSize: 14, color: _palette.text)),
          value: _immersive,
          activeThumbColor: _toolActive,
          onChanged: (v) => setState(() => _immersive = v),
        ),
      ],
    );
  }

  Future<void> _updatePrefs(void Function(EditorPrefs p) change) async {
    final state = _state;
    if (state == null) return;
    await state.updatePrefs(change);
    if (mounted) setState(() => _prefs = state.prefs);
  }

  TextAlign _alignValue() => switch (_prefs.textAlign) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      };

  void _bumpLineHeight(double delta) {
    final next = (_prefs.lineHeight + delta).clamp(1.2, 3.0);
    _updatePrefs((p) => p.lineHeight = double.parse(next.toStringAsFixed(1)));
  }

  void _commitStyles(List<RichSpan> next) {
    setState(() {
      _styles = next;
      _controller.richSpans = next;
    });
    _dirty = true;
    _focus.requestFocus();
  }

  void _applyRich(RichStyle style) {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) {
      toast(context, '先选中要设置的文字');
      return;
    }
    final (next, on) = toggleStyle(_styles, sel.start, sel.end, style);
    _commitStyles(next);
    final label = switch (style) {
      RichStyle.bold => '加粗',
      RichStyle.italic => '斜体',
      RichStyle.underline => '下划线',
    };
    toast(context, on ? '已$label' : '已取消$label');
  }

  void _applyColor(Color color) {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) {
      toast(context, '先选中要设置颜色的文字');
      return;
    }
    _colorMark = color;
    _commitStyles(setColor(_styles, sel.start, sel.end, color.toARGB32()));
  }

  void _applySizeDelta(int delta) {
    final sel = _controller.selection;
    if (!sel.isValid || sel.isCollapsed) {
      _bumpFont(delta.toDouble());
      return;
    }
    final current = _prefs.fontSize + delta * 2;
    final size = current.clamp(10.0, 48.0).toDouble();
    _commitStyles(setSize(_styles, sel.start, sel.end, size));
  }

  Widget _sep() => Container(
        width: 0.7,
        height: 18 * _s,
        color: _palette.divider,
        margin: EdgeInsets.symmetric(horizontal: 4 * _s),
      );

  // ---------------- 专注模式 ----------------

  Widget _immersiveExit() {
    return Positioned(
      top: 10 * _s,
      right: 12 * _s,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: 0.32,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => setState(() => _immersive = false),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 12 * _s, vertical: 7 * _s),
              decoration: BoxDecoration(
                color: _palette.uiBar.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(20 * _s),
                border: Border.all(color: _palette.divider, width: 0.7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.close_fullscreen, size: 14 * _s, color: _palette.faint),
                  SizedBox(width: 5 * _s),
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
      width: 250 * _s,
      child: SafeArea(
        child: book == null
            ? const SizedBox()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 46 * _s,
                    child: Row(
                      children: [
                        _sortTab('custom', '自定义'),
                        _sortDivider(),
                        _sortTab('created', '创建时间'),
                        _sortDivider(),
                        _sortTab('name', '名称'),
                      ],
                    ),
                  ),
                  const Divider(height: 0.7),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        for (final v in book.volumes) ...[
                          _volumeTile(v),
                          if (!_collapsedVolumes.contains(v.id))
                            for (final c in _sortedChapters(v.chapters)) _catalogTile(c),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _sortTab(String id, String label) {
    final on = _sortMode == id;
    return InkWell(
      onTap: () => setState(() => _sortMode = id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: on ? AppColors.accent : AppColors.inkSoft,
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  Widget _sortDivider() => Container(width: 0.7, height: 13, color: AppColors.line);

  List<ChapterMeta> _sortedChapters(List<ChapterMeta> chapters) {
    final list = List<ChapterMeta>.from(chapters);
    switch (_sortMode) {
      case 'created':
        list.sort((a, b) => a.id.compareTo(b.id));
      case 'name':
        list.sort((a, b) => a.title.compareTo(b.title));
      default:
        break;
    }
    return list;
  }

  Widget _volumeTile(Volume v) {
    final collapsed = _collapsedVolumes.contains(v.id);
    return InkWell(
      onTap: () => setState(() {
        if (collapsed) {
          _collapsedVolumes.remove(v.id);
        } else {
          _collapsedVolumes.add(v.id);
        }
      }),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 12, 14, 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.line, width: 0.7)),
        ),
        child: Row(
          children: [
            Icon(
              collapsed ? Icons.arrow_right : Icons.arrow_drop_down,
              size: 20,
              color: AppColors.inkSoft,
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Text(
                v.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, color: AppColors.ink),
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
        padding: const EdgeInsets.fromLTRB(18, 11, 16, 11),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppColors.line, width: 0.7)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              c.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: active ? AppColors.accent : AppColors.ink,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '创作于 ${c.createdAt.toString().substring(0, 16).replaceAll('T', ' ')}',
              style: const TextStyle(fontSize: 10, color: AppColors.inkSoft),
            ),
          ],
        ),
      ),
    );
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
      padding: EdgeInsets.fromLTRB(12 * _s, 8 * _s, 8 * _s, 8 * _s),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34 * _s,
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
                icon: Icon(Icons.keyboard_arrow_up, size: 20 * _s, color: _palette.text),
                tooltip: '上一个',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => _gotoHit(1),
                icon: Icon(Icons.keyboard_arrow_down, size: 20 * _s, color: _palette.text),
                tooltip: '下一个',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => setState(() => _replaceVisible = !_replaceVisible),
                icon: Icon(Icons.find_replace, size: 18 * _s, color: _palette.text),
                tooltip: '替换',
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                onPressed: () => setState(() => _findOpen = false),
                icon: Icon(Icons.close, size: 18 * _s, color: _palette.text),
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
                    height: 34 * _s,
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
    if (_dirty || _saving) {
      final choice = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('有未保存的修改'),
          content: const Text('关闭这一章前要保存吗？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('取消')),
            TextButton(onPressed: () => Navigator.pop(ctx, 1), child: const Text('不保存')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 2), child: const Text('保存并退出')),
          ],
        ),
      );
      if (choice == null || choice == 0) return;
      if (choice == 1) {
        _discard = true;
        _dirty = false;
        final st = _state;
        if (st != null && !_scratch) {
          await st.clearDraft(widget.bookId, widget.chapterId);
        }
        if (mounted) Navigator.of(context).pop();
        return;
      }
    }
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

  Future<void> _renameChapter() async {
    final name = await promptText(context, title: '章节名', initial: _chapter?.title ?? '');
    if (name == null || name.trim().isEmpty) return;
    final book = _book;
    if (book == null) return;
    await _state!.renameChapter(book, widget.chapterId, name.trim());
    setState(() {});
  }

  // ---------------- 编辑辅助 ----------------

  void _insertDivider() {
    final sel = _controller.selection;
    final at = sel.isValid ? sel.start : _controller.text.length;
    final raw = _controller.text;
    final prefix = at > 0 && !raw.substring(0, at).endsWith('\n') ? '\n' : '';
    final style = _prefs.dividerStyle.trim().isEmpty ? '＊　＊　＊' : _prefs.dividerStyle;
    final insert = '$prefix　　$style\n';
    _controller.value = TextEditingValue(
      text: raw.replaceRange(at, sel.isValid ? sel.end : at, insert),
      selection: TextSelection.collapsed(offset: at + insert.length),
    );
    _focus.requestFocus();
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
                  sw('背景网格线', '按行距画横线', _prefs.gridLines, (v) => _prefs.gridLines = v),
                  sw('标记人物卡姓名', '正文里的角色名加虚线下划线', _prefs.autoMarkCards, (v) {
                    _prefs.autoMarkCards = v;
                    _controller.markCards = v;
                  }),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('敏感词处理', style: TextStyle(fontSize: 13)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            for (final m in const [
                              ('highlight', '只高亮', '不改正文'),
                              ('mask', '替换为＊', '等长替换'),
                              ('split', '加分隔线', '首字 + ·'),
                            ])
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () async {
                                      await state.updatePrefs((p) => p.sensitiveMode = m.$1);
                                      setLocal(() {});
                                      setState(() => _prefs = state.prefs);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 9),
                                      decoration: BoxDecoration(
                                        color: _prefs.sensitiveMode == m.$1
                                            ? AppColors.accent
                                            : AppColors.surface,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: _prefs.sensitiveMode == m.$1
                                              ? AppColors.accent
                                              : AppColors.line,
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Column(
                                        children: [
                                          Text(m.$2,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: _prefs.sensitiveMode == m.$1
                                                    ? Colors.white
                                                    : AppColors.ink,
                                              )),
                                          const SizedBox(height: 2),
                                          Text(m.$3,
                                              style: TextStyle(
                                                fontSize: 9,
                                                color: _prefs.sensitiveMode == m.$1
                                                    ? Colors.white70
                                                    : AppColors.inkSoft,
                                              )),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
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
  Future<void> _renameVolume() async {
    final book = _book;
    if (book == null) return;
    final ch = _chapter;
    Volume? volume;
    for (final v in book.volumes) {
      if (ch != null && v.chapters.any((c) => c.id == ch.id)) volume = v;
    }
    if (volume == null) {
      toast(context, '找不到当前章节所属的卷');
      return;
    }
    final name = await promptText(
      context,
      title: '卷名称',
      initial: volume.title,
      hint: volume.title,
    );
    if (name == null || name.trim().isEmpty) return;
    await _state?.renameVolume(book.id, volume.id, name.trim());
    if (mounted) setState(() => _book = _state?.bookById(book.id));
  }

  /// 顶栏「+」：在当前章所属的卷里新增一章并直接切过去。
  Future<void> _newChapterFromEditor() async {
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    await _flush(force: true);
    if (!mounted) return;

    final current = _chapter;
    Volume? volume;
    if (current != null) {
      for (final v in book.volumes) {
        if (v.chapters.any((c) => c.id == current.id)) volume = v;
      }
    }
    volume ??= book.volumes.isEmpty ? null : book.volumes.first;
    if (volume == null) {
      toast(context, '先在作品页建一卷');
      return;
    }
    final suggested = '第${cnNum(volume.chapters.length + 1)}章';
    final name = await promptText(context, title: '新增章节', initial: suggested, hint: suggested);
    if (name == null) return;
    final created = state.addChapter(
      book.id,
      volume.id,
      title: name.trim().isEmpty ? suggested : name.trim(),
    );
    if (!mounted) return;
    await _switchChapter(created.id);
  }

  /// 抽屉里的「标记完成」。
  /// 抽屉里的「导入章节」。
  Future<void> _importChapterFromEditor() async {
    final book = _book;
    if (book == null) return;
    await _flush(force: true);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ImportPage(book: book)),
    );
  }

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
      maxVersions: _prefs.historyMaxVersions,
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
            '先在「工具 → 敏感词管理」里加几个词，再回来检查。',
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

  /// 打开只读资料速查（文件夹层次与人物 / 设定页一致）。
  void _openReference() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReferenceViewerPage(bookId: widget.bookId),
      ),
    );
  }

  // ---------------- 快捷工具条 ----------------

  Widget _featureStrip() {
    final width = MediaQuery.sizeOf(context).width;
    // 平板上一行直接摆下全部 8 个入口
    final cell = width / (width >= 760 ? 8 : 6);
    return Container(
      height: 74 * _s,
      color: _palette.uiBar,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(vertical: 8 * _s),
        children: [
          _featureItem(cell, Icons.psychology_alt_outlined, '生成器', () {
            showGeneratorMenu(context, onInsert: (text) => _insertRaw(text));
          }),
          _featureItem(cell, Icons.edit_outlined, '灵感随笔', _openNotesSheet),
          if (!_scratch) _featureItem(cell, Icons.history, '时光机', _openHistory),
          _featureItem(cell, Icons.find_replace, '查找替换', _openFind),
          _featureItem(cell, Icons.article_outlined, '排版设置', _openLayoutSettings),
          _featureItem(cell, Icons.content_copy_outlined, '复制标题', _copyTitle),
          _featureItem(cell, Icons.content_copy_outlined, '复制正文', _copyBody),
          _featureItem(cell, Icons.manage_search, '敏感词检测', _openSensitive),
          _featureItem(cell, Icons.menu_book_outlined, '资料速查', _openReference),
        ],
      ),
    );
  }

  Widget _featureItem(double width, IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 24 * _s, color: _palette.text),
            SizedBox(height: 6 * _s),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: _palette.faint),
            ),
          ],
        ),
      ),
    );
  }

  void _insertRaw(String text) {
    final sel = _controller.selection;
    final at = sel.isValid ? sel.start : _controller.text.length;
    final end = sel.isValid ? sel.end : at;
    _controller.value = TextEditingValue(
      text: _controller.text.replaceRange(at, end, text),
      selection: TextSelection.collapsed(offset: at + text.length),
    );
    _focus.requestFocus();
  }

  /// 正文上方的章节标题行：左边章节名，右边卷名
  Widget _chapterHeader() {
    final volume = _volumeOfChapter();
    return Padding(
      padding: EdgeInsets.fromLTRB(2 * _s, 10 * _s, 2 * _s, 4 * _s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: GestureDetector(
              onTap: _renameChapter,
              child: Text(
                _scratch
                    ? (widget.scratchTitle ?? '临时正文')
                    : (_chapter?.title ?? '未命名章节'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: _palette.text,
                ),
              ),
            ),
          ),
          if (volume != null) ...[
            const SizedBox(width: 10),
            Text(volume.title, style: TextStyle(fontSize: 12, color: _palette.faint)),
          ],
        ],
      ),
    );
  }

  Volume? _volumeOfChapter() {
    final book = _book;
    final ch = _chapter;
    if (book == null || ch == null) return null;
    for (final v in book.volumes) {
      if (v.chapters.any((c) => c.id == ch.id)) return v;
    }
    return null;
  }

  /// 从编辑器直接进当前章的 AI 协作：先落盘，回来后若 AI 写回了正文就重新读入。
  Future<void> _openAiCollabFromEditor() async {
    final ch = _chapter;
    if (ch == null) return;
    await _flush(force: true);
    if (!mounted) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiExchangePage(bookId: widget.bookId, chapterId: ch.id),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      await _reloadFromDisk();
      if (mounted) toast(context, '已载入 AI 写回的正文');
    }
  }

  /// 丢掉内存里的旧文本，从磁盘重新读正文与样式（AI 协作写回后调用）。
  Future<void> _reloadFromDisk() async {
    final state = _state;
    if (state == null) return;
    final body = await state.loadBody(widget.bookId, widget.chapterId);
    final styles = await state.loadChapterStyles(widget.bookId, widget.chapterId);
    if (!mounted) return;
    _styles = styles;
    _lastText = body;
    _controller.value = TextEditingValue(
      text: body,
      selection: TextSelection.collapsed(offset: body.length),
    );
    _controller.richSpans = _styles;
    _baseWords = TextCounter.count(body, countPunctuation: _prefs.countPunctuation);
    _words = _baseWords;
    _dirty = false;
    unawaited(state.clearDraft(widget.bookId, widget.chapterId));
    setState(() {});
  }

  // ---------------- 更多（右上角圆圈三点） ----------------

  Future<void> _openMoreSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        void go(VoidCallback action) {
          Navigator.pop(ctx);
          action();
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              const Text('更多', style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              const SizedBox(height: 8),
              SheetGrid(
                items: [
                  SheetItem(Icons.edit_outlined, '卷名称', () => go(_renameVolume)),
                  SheetItem(Icons.description_outlined, '章节名称', () => go(_renameChapter)),
                  SheetItem(Icons.format_list_bulleted, '书籍大纲', () => go(() {
                        Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => BookPage(bookId: widget.bookId, initialTab: 1),
                        ));
                      })),
                  SheetItem(Icons.arrow_circle_down_outlined, '导入章节',
                      () => go(_importChapterFromEditor)),
                  SheetItem(Icons.arrow_circle_up_outlined, '导出章节', () => go(_exportChapter)),
                  SheetItem(Icons.image_outlined, '长图分享',
                      () => go(() => toast(context, '长图分享暂未开放'))),
                  SheetItem(Icons.visibility_outlined, '阅读模式',
                      () => go(() => setState(() => _reading = true))),
                  SheetItem(Icons.image_outlined, '码字背景', () => go(_pickEditorBg)),
                  SheetItem(Icons.auto_awesome_outlined, 'AI 协作',
                      () => go(_openAiCollabFromEditor)),
                ],
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消', style: TextStyle(fontSize: 15, color: AppColors.inkSoft)),
              ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
  }

  Future<void> _copyTitle() async {
    await Clipboard.setData(ClipboardData(
        text: _scratch ? (widget.scratchTitle ?? '') : (_chapter?.title ?? '')));
    if (mounted) toast(context, '已复制标题');
  }

  Future<void> _copyBody() async {
    await Clipboard.setData(ClipboardData(text: _controller.text));
    if (mounted) toast(context, '已复制正文');
  }

  Future<void> _pickEditorBg() async {
    final path = await FilePick.pickImage(subdir: 'backgrounds');
    if (path == null || !mounted) return;
    await _updatePrefs((p) => p.editorBgPath = path);
    if (mounted) toast(context, '背景已设置');
  }

  Widget _readingExit() {
    return Positioned(
      top: 12 * _s,
      right: 12 * _s,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: widget.readingExitPops ? 0.85 : 0.35,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            if (widget.readingExitPops) {
              Navigator.of(context).pop();
            } else {
              setState(() => _reading = false);
            }
          },
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 12 * _s, vertical: 7 * _s),
            decoration: BoxDecoration(
              color: _palette.uiBar,
              borderRadius: BorderRadius.circular(18 * _s),
              border: Border.all(color: _palette.divider, width: 0.7),
            ),
            child: Text(widget.readingExitLabel ?? '退出阅读',
                style: TextStyle(fontSize: 11.5, color: _palette.faint)),
          ),
        ),
      ),
    );
  }

  /// 第二个工具按钮：展开 / 收起名称条，名称条里的 + 再走添加弹窗。
  Future<void> _addQuickName() async {
    final state = _state;
    if (state == null) return;
    final ctrl = TextEditingController();
    final picked = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      builder: (ctx) {
        return Dialog(
          backgroundColor: _palette.bg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 30),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: StatefulBuilder(
              builder: (ctx2, setLocal) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                      child: Text(
                        '快捷输入名称',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w500,
                          color: _palette.text,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: _palette.divider, width: 0.9),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: ctrl,
                                autofocus: true,
                                maxLength: 30,
                                maxLines: 1,
                                style: TextStyle(fontSize: 15, color: _palette.text),
                                onChanged: (_) => setLocal(() {}),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  counterText: '',
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            Text(
                              '${ctrl.text.length}/30',
                              style: TextStyle(fontSize: 13, color: _palette.faint),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(height: 0.7, color: _palette.divider),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => Navigator.pop(ctx),
                            child: SizedBox(
                              height: 50,
                              child: Center(
                                child: Text('取消',
                                    style: TextStyle(fontSize: 16, color: _toolActive)),
                              ),
                            ),
                          ),
                        ),
                        Container(width: 0.7, height: 50, color: _palette.divider),
                        Expanded(
                          child: InkWell(
                            onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
                            child: SizedBox(
                              height: 50,
                              child: Center(
                                child: Text('确定',
                                    style: TextStyle(fontSize: 16, color: _toolActive)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
    final name = picked?.trim() ?? '';
    if (name.isEmpty) return;
    await state.updatePrefs((p) => p.quickNames = [...p.quickNames, QuickName(name: name)]);
    if (mounted) setState(() => _showNames = true);
  }

  Future<void> _openQuickNames() async {
    final state = _state;
    if (state == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _QuickNamesManagePage(
          initial: List<QuickName>.from(state.prefs.quickNames),
          activeColor: _toolActive,
          onChanged: (names) => state.updatePrefs((p) => p.quickNames = names),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openNotesSheet() async {
    final state = _state;
    final extras = _extras;
    if (state == null || extras == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 460,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
                child: Row(
                  children: [
                    const Icon(Icons.lightbulb_outline, size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    const Text('灵感随笔', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        final title = TextEditingController();
                        final body = TextEditingController();
                        final ok = await showDialog<bool>(
                          context: ctx,
                          builder: (d) => AlertDialog(
                            title: const Text('记一条'),
                            content: SizedBox(
                              width: 400,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextField(
                                    controller: title,
                                    decoration: const InputDecoration(
                                        labelText: '名称（可空）', isDense: true),
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: body,
                                    minLines: 4,
                                    maxLines: 8,
                                    decoration: const InputDecoration(
                                        hintText: '一个画面、一句对话……', isDense: true),
                                    style: const TextStyle(fontSize: 13, height: 1.7),
                                  ),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(d, false),
                                  child: const Text('取消')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(d, true),
                                  child: const Text('保存')),
                            ],
                          ),
                        );
                        if (ok != true || body.text.trim().isEmpty) return;
                        extras.notes.add(InspirationNote(
                          id: '${DateTime.now().microsecondsSinceEpoch}',
                          title: title.text.trim(),
                          text: body.text.trim(),
                        ));
                        await state.saveExtras(widget.bookId);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) toast(context, '已保存，可从侧栏插入');
                      },
                      child: const Text('创建'),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: extras.notes.isEmpty
                    ? const Center(
                        child: Text('还没有随笔',
                            style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        itemCount: extras.notes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (_, i) {
                          final n = extras.notes[i];
                          return InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              Navigator.pop(ctx);
                              _insertRaw(n.text);
                            },
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppColors.line, width: 0.7),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (n.title.isNotEmpty)
                                    Text(n.title,
                                        style: const TextStyle(
                                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  Text(n.preview,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 11.5, height: 1.6, color: AppColors.inkSoft)),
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

  void _reformat() {
    final text = _controller.text;
    final lines = text.split('\n');
    var changed = 0;
    final paragraphs = <String>[];
    for (final l in lines) {
      final t = l.trim();
      if (t.isEmpty) continue;
      if (!t.startsWith(kParagraphIndent) && !t.startsWith('　　')) changed++;
      paragraphs.add('$kParagraphIndent$t');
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
    final safe = '${book.title}-${ch.title}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode('${ch.title}\n\n${_controller.text}'),
      mimeType: 'text/plain',
      dialogTitle: '选择导出位置',
    );
    if (!mounted || uri == null) return;
    toast(context, '已导出');
  }
}

/// 写作输入时的实时排版：
/// - 回车补两个全角空格（可再空一行）
/// - 键入 “ （ 《 【 「 『 自动补右半边
/// - 中文与英文/数字之间自动补空格
///
/// 这些都在 formatter 里做，而不是在 onChange 里回写 controller ——
/// 后者会让输入法组字中断，中文输入体验直接报废。
/// 带标注的输入控制器：敏感词、人物卡姓名、选区内样式都在这里合成。
///
/// 只用一个 TextSpan 树，而不是叠几层 Widget —— 叠层会让光标、
/// 选区和输入法候选框全部错位。
///
/// 组字期间一律回退默认实现：这个阶段替换样式会让候选框乱跳。
class _SensitiveController extends TextEditingController {
  List<String> words = const [];
  List<RichSpan> richSpans = const [];
  bool markCards = true;
  Color highlight = const Color(0x2EE06A5E);
  Color cardColor = const Color(0xFF8A6A3B);

  /// 需要在正文里标记的姓名/名称：名字、背景色、文字色、是否下划线
  List<(String, int?, int?, bool)> styledNames = const [];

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

    for (final r in richSpans) {
      if (r.end <= r.start || r.start < 0 || r.end > text.length) continue;
      ranges.add(_MarkRange(
        r.start,
        r.end,
        bold: r.bold,
        italic: r.italic,
        underline: r.underline,
        color: r.color == null ? null : Color(r.color!),
        size: r.size,
      ));
    }

    for (final h in findHits(text, words)) {
      ranges.add(_MarkRange(h.start, h.end, bg: highlight));
    }

    if (markCards) {
      final names = styledNames.where((e) => e.$1.trim().length >= 2).toList()
        ..sort((a, b) => b.$1.length.compareTo(a.$1.length));
      for (final entry in names) {
        final name = entry.$1;
        Color? bg = entry.$2 == null ? null : Color(entry.$2!);
        Color? color = entry.$3 == null ? null : Color(entry.$3!);
        TextDecoration? deco = entry.$4 ? TextDecoration.underline : null;
        TextDecorationStyle? decoStyle = entry.$4 ? TextDecorationStyle.solid : null;
        if (entry.$2 == null && entry.$3 == null && !entry.$4) {
          // 没单独设样式的，维持原来的灰色虚线下划线
          color = cardColor;
          deco = TextDecoration.underline;
          decoStyle = TextDecorationStyle.dotted;
        }
        var from = 0;
        while (from < text.length) {
          final i = text.indexOf(name, from);
          if (i < 0) break;
          ranges.add(_MarkRange(
            i,
            i + name.length,
            bg: bg,
            color: color,
            decoration: deco,
            decorationStyle: decoStyle,
          ));
          from = i + name.length;
        }
      }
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
      bool bold = false;
      bool italic = false;
      bool underline = false;
      double? size;
      for (final r in ranges) {
        if (r.start <= a && r.end >= b) {
          if (r.bg != null) bg = r.bg;
          if (r.color != null) color = r.color;
          if (r.decoration != null) {
            deco = r.decoration;
            decoStyle = r.decorationStyle;
          }
          bold = bold || r.bold;
          italic = italic || r.italic;
          underline = underline || r.underline;
          if (r.size != null) size = r.size;
        }
      }
      final needStyle =
          bg != null || color != null || deco != null || bold || italic || underline || size != null;
      children.add(TextSpan(
        text: text.substring(a, b),
        style: needStyle
            ? TextStyle(
                backgroundColor: bg,
                color: color,
                decoration: underline ? TextDecoration.underline : deco,
                decorationStyle: decoStyle,
                decorationColor: cardColor,
                fontWeight: bold ? FontWeight.w700 : null,
                fontStyle: italic ? FontStyle.italic : null,
                fontSize: size,
              )
            : null,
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
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.size,
  });

  final int start;
  final int end;
  final Color? bg;
  final Color? color;
  final TextDecoration? decoration;
  final TextDecorationStyle? decorationStyle;
  final bool bold;
  final bool italic;
  final bool underline;
  final double? size;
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

/// 快捷名称管理页：点标签进编辑，红叉删除，右上添加。
class _QuickNamesManagePage extends StatefulWidget {
  const _QuickNamesManagePage({
    required this.initial,
    required this.activeColor,
    required this.onChanged,
  });

  final List<QuickName> initial;
  final Color activeColor;
  final Future<void> Function(List<QuickName> names) onChanged;

  @override
  State<_QuickNamesManagePage> createState() => _QuickNamesManagePageState();
}

class _QuickNamesManagePageState extends State<_QuickNamesManagePage> {
  late List<QuickName> _names;

  @override
  void initState() {
    super.initState();
    _names = List<QuickName>.from(widget.initial);
  }

  Future<void> _commit() => widget.onChanged(List<QuickName>.from(_names));

  Future<void> _openEditor(int? index) async {
    final result = await Navigator.of(context).push<QuickName>(
      MaterialPageRoute(
        builder: (_) => _QuickNameEditPage(
          initial: index == null ? null : _names[index],
          activeColor: widget.activeColor,
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      if (index == null) {
        _names.add(result);
      } else {
        _names[index] = result;
      }
    });
    await _commit();
  }

  Future<void> _delete(int index) async {
    setState(() => _names.removeAt(index));
    await _commit();
  }

  Widget _namePill(int index) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => _openEditor(index),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: scheme.outlineVariant, width: 0.8),
            ),
            child: Text(
              _names[index].name,
              style: TextStyle(fontSize: 13, color: scheme.onSurface),
            ),
          ),
          Positioned(
            left: -5,
            top: -5,
            child: GestureDetector(
              onTap: () => _delete(index),
              child: Container(
                width: 16,
                height: 16,
                decoration: const BoxDecoration(
                  color: Color(0xFFE05353),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 11, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('快捷名称管理', style: TextStyle(fontSize: 16)),
        actions: [
          TextButton(
            onPressed: () => _openEditor(null),
            child: Text('添加', style: TextStyle(fontSize: 14, color: widget.activeColor)),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.topLeft,
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < _names.length; i++) _namePill(i),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 添加 / 编辑共用一页：名称 30 字，备注 1000 字。
class _QuickNameEditPage extends StatefulWidget {
  const _QuickNameEditPage({this.initial, required this.activeColor});

  final QuickName? initial;
  final Color activeColor;

  @override
  State<_QuickNameEditPage> createState() => _QuickNameEditPageState();
}

class _QuickNameEditPageState extends State<_QuickNameEditPage> {
  late final TextEditingController _name;
  late final TextEditingController _note;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initial?.name ?? '');
    _note = TextEditingController(text: widget.initial?.note ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      toast(context, '先填写名称');
      return;
    }
    Navigator.pop(
      context,
      QuickName(name: name, note: _note.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          tooltip: '返回',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('快捷名称', style: TextStyle(fontSize: 16)),
        actions: [
          TextButton(
            onPressed: _save,
            child: Text('保存', style: TextStyle(fontSize: 14, color: widget.activeColor)),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                maxLength: 30,
                style: const TextStyle(fontSize: 15),
                decoration: const InputDecoration(
                  hintText: '添加快捷名称',
                  isDense: true,
                  filled: false,
                  border: UnderlineInputBorder(),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFE7E1D5), width: 0.8),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFE7E1D5), width: 0.8),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 1000,
                maxLines: null,
                minLines: 6,
                style: const TextStyle(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: '名称备注(1000字以内)',
                  filled: false,
                  border: UnderlineInputBorder(),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFE7E1D5), width: 0.8),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFE7E1D5), width: 0.8),
                  ),
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _hhmmss(int sec) {
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

Widget _wideStatTile(String label, String value, EditorPalette palette) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(
      color: palette.bg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: palette.divider, width: 0.6),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: palette.faint)),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: palette.text)),
      ],
    ),
  );
}

class _WideStatsCard extends StatefulWidget {
  const _WideStatsCard({required this.palette, required this.supplier});

  final EditorPalette palette;
  final ({int words, double speed, int active, int idle}) Function() supplier;

  @override
  State<_WideStatsCard> createState() => _WideStatsCardState();
}

class _WideStatsCardState extends State<_WideStatsCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.supplier();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: widget.palette.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: widget.palette.divider, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                  child: _wideStatTile('本次字数', '${s.words}', widget.palette)),
              const SizedBox(width: 8),
              Expanded(
                  child: _wideStatTile('输入速度（字/分）', '${s.speed.round()}', widget.palette)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                  child: _wideStatTile('码字时间', _hhmmss(s.active), widget.palette)),
              const SizedBox(width: 8),
              Expanded(
                  child: _wideStatTile('空闲时间', _hhmmss(s.idle), widget.palette)),
            ],
          ),
        ],
      ),
    );
  }
}
