import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_tools_bridge.dart';
import '../core/quality_check.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_run_helper.dart';
import 'common.dart';
import 'editor_page.dart';
import 'prompt_config_dialogs.dart';

// ---------------- 审稿 / 去 AI 味改写 ----------------

class AiReviewPage extends StatefulWidget {
  const AiReviewPage({super.key, required this.bookId, required this.chapterId});

  final String bookId;
  final String chapterId;

  @override
  State<AiReviewPage> createState() => _AiReviewPageState();
}

class _AiReviewPageState extends State<AiReviewPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  int _chapterNo = 0;
  String _body = '';
  String _prompt = '';
  String _error = '';
  bool _busy = false;
  final _replyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    ChapterMeta? chapter;
    var no = 0;
    var i = 0;
    if (book != null) {
      for (final v in book.volumes) {
        for (final c in v.chapters) {
          i++;
          if (c.id == widget.chapterId) {
            chapter = c;
            no = i;
          }
        }
      }
    }
    final body = chapter == null ? '' : await state.loadBody(widget.bookId, widget.chapterId);
    if (!mounted || book == null || chapter == null) return;
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
      _chapter = chapter;
      _chapterNo = no;
      _body = body;
      _prompt = buildReviewPrompt(book, extras, widget.chapterId, body);
    });
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyPrompt() async {
    if (_prompt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _prompt));
    if (mounted) toast(context, '已复制审稿请求');
  }

  Future<void> _exportPrompt() async {
    if (_prompt.isEmpty || _chapter == null) return;
    final safe = '第${_chapterNo}_${_chapter!.title}_审稿请求'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode(_prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出审稿请求',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出审稿请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    final out = await callAiDirect(context, _prompt);
    if (out == null || !mounted) return;
    _replyCtrl.text = out;
    setState(() => _error = '');
    await _importReply();
  }

  Future<void> _importReply() async {
    if (_busy) return;
    ReviewReply reply;
    try {
      reply = parseReviewReply(_replyCtrl.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 解析失败：$e');
      return;
    }
    setState(() {
      _error = '';
      _busy = true;
    });
    try {
      final newCount = TextCounter.count(reply.revisedBody, countPunctuation: true);
      final oldCount = TextCounter.count(_body, countPunctuation: true);
      var high = 0, mid = 0, low = 0;
      for (final i in reply.issues) {
        if (i.level.contains('高')) {
          high++;
        } else if (i.level.contains('低')) {
          low++;
        } else {
          mid++;
        }
      }
      final lines = <String>[
        if (reply.overall.trim().isNotEmpty) '总体评价：${reply.overall.trim()}',
        if (reply.issues.isNotEmpty) ...['问题 ${reply.issues.length} 条（高 $high / 中 $mid / 低 $low）：', for (final i in reply.issues.take(5)) '· [${i.level}${i.type.trim().isEmpty ? '' : '·${i.type.trim()}'}] ${i.detail.trim()}'] else '问题：未列出具体问题',
        '改写后正文：$newCount 字（原 $oldCount 字）',
        if (reply.changeSummary.trim().isNotEmpty) '主要改动：${reply.changeSummary.trim()}',
        '',
        '确认后会用改写后的正文覆盖本章当前正文（旧版留在历史版本里），并记下本次审稿意见。',
      ];
      final ok = await confirm(
        context,
        title: '确认写入改写后的正文？',
        message: lines.join('\n'),
        confirm: '写入本章',
        preview: reply.revisedBody,
        previewLabel: '查看改写后的正文（$newCount 字）',
      );
      if (ok != true || !mounted) return;
      await _apply(reply, newCount);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(ReviewReply reply, int newCount) async {
    final state = _state;
    final book = _book;
    final extras = _extras;
    if (state == null || book == null || extras == null) return;
    await state.saveBody(book, widget.chapterId, reply.revisedBody);
    extras.reviews[widget.chapterId] = ReviewRecord(
      overall: reply.overall,
      issues: reply.issues,
      changeSummary: reply.changeSummary,
      updatedAt: DateTime.now().toIso8601String(),
    );
    await state.saveExtras(book.id);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _openChapter() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(bookId: widget.bookId, chapterId: widget.chapterId),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final extras = _extras;
    final record = extras?.reviews[widget.chapterId];
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(chapter == null ? '审稿改写' : '审稿改写 · ${chapter.title}')),
      body: chapter == null || extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '不用软件联网：① 复制下面的审稿请求发给 AI；② AI 返回后复制结果，回来点「从剪贴板粘贴并解析」。'
                  '确认预览后会覆盖本章正文，并记下审稿意见。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('① 审稿 / 去 AI 味请求',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${_prompt.replaceAll(RegExp(r'\s'), '').length} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    title: const Text('查看导出内容（本章正文、规则自检、人物、伏笔、审稿要求、JSON 格式）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 320),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _prompt,
                            style: const TextStyle(fontSize: 11.5, height: 1.6),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('复制给 AI', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('导出 txt', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '{"overall":"总体评价","issues":[{"level":"高","type":"OOC","detail":"……"}],"revised_body":"改写后的完整正文","change_summary":"主要改了什么"}',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 6),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析输入框',
                ),
                if (record != null) ...[
                  const SizedBox(height: 18),
                  const Text('上次审稿意见',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (record.updatedAt.isNotEmpty)
                          Text(
                            '审于 ${record.updatedAt.replaceFirst('T', ' ').split('.').first}',
                            style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                          ),
                        if (record.overall.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(record.overall.trim(),
                                style: const TextStyle(fontSize: 12, height: 1.6)),
                          ),
                        if (record.issues.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          for (final i in record.issues)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '· [${i.level}${i.type.trim().isEmpty ? '' : '·${i.type.trim()}'}] ${i.detail.trim()}',
                                style: const TextStyle(
                                    fontSize: 11.5, height: 1.5, color: AppColors.inkSoft),
                              ),
                            ),
                        ],
                        if (record.changeSummary.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text('主要改动：${record.changeSummary.trim()}',
                              style: const TextStyle(
                                  fontSize: 11.5, height: 1.5, color: AppColors.accent)),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _openChapter,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('打开本章正文'),
                ),
              ],
            ),
    );
  }
}

// ---------------- 细纲生成 ----------------

class AiOutlineGenPage extends StatefulWidget {
  const AiOutlineGenPage({super.key, required this.bookId, required this.chapterId});

  final String bookId;
  final String chapterId;

  @override
  State<AiOutlineGenPage> createState() => _AiOutlineGenPageState();
}

class _AiOutlineGenPageState extends State<AiOutlineGenPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  int _chapterNo = 0;
  String _prompt = '';
  String _error = '';
  bool _busy = false;
  final _replyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    ChapterMeta? chapter;
    var no = 0;
    var i = 0;
    if (book != null) {
      for (final v in book.volumes) {
        for (final c in v.chapters) {
          i++;
          if (c.id == widget.chapterId) {
            chapter = c;
            no = i;
          }
        }
      }
    }
    if (!mounted || book == null || chapter == null) return;
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
      _chapter = chapter;
      _chapterNo = no;
      _prompt = buildOutlineGenPrompt(book, extras, widget.chapterId);
    });
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyPrompt() async {
    if (_prompt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _prompt));
    if (mounted) toast(context, '已复制细纲生成请求');
  }

  Future<void> _exportPrompt() async {
    if (_prompt.isEmpty || _chapter == null) return;
    final safe = '第${_chapterNo}_${_chapter!.title}_细纲请求'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode(_prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出细纲生成请求',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出细纲生成请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    final out = await callAiDirect(context, _prompt);
    if (out == null || !mounted) return;
    _replyCtrl.text = out;
    setState(() => _error = '');
    await _importReply();
  }

  Future<void> _importReply() async {
    if (_busy) return;
    OutlineDraft draft;
    try {
      draft = parseOutlineReply(_replyCtrl.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 解析失败：$e');
      return;
    }
    setState(() {
      _error = '';
      _busy = true;
    });
    try {
      final extras = _extras;
      if (extras == null) return;
      OutlineItem? existing;
      for (final o in extras.outline) {
        if (o.chapterId == widget.chapterId) {
          existing = o;
          break;
        }
      }
      final lines = <String>[
        if (draft.coreEvent.trim().isNotEmpty) '核心事件：${draft.coreEvent.trim()}',
        if (draft.emotion.trim().isNotEmpty) '目标情绪：${draft.emotion.trim()}',
        if (draft.goal.trim().isNotEmpty) '主角目标/关键选择：${draft.goal.trim()}',
        if (draft.openingHook.trim().isNotEmpty) '章首钩子：${draft.openingHook.trim()}',
        if (draft.payoff.trim().isNotEmpty) '爽点：${draft.payoff.trim()}',
        if (draft.endingHook.trim().isNotEmpty) '章末钩子：${draft.endingHook.trim()}',
        if (draft.beats.trim().isNotEmpty) '情节走向：\n${draft.beats.trim()}',
        if (draft.notes.trim().isNotEmpty) '备注：${draft.notes.trim()}',
        '',
        existing == null
            ? '确认后会给本章新建一个细纲节点，可在「大纲」页继续修改。'
            : '确认后会更新本章已有细纲《${existing.title}》的细纲要素（缺的补上，已有的按生成结果覆盖）。',
      ];
      final ok = await confirm(
        context,
        title: '确认写入细纲？',
        message: lines.join('\n'),
        confirm: existing == null ? '新建细纲' : '更新细纲',
      );
      if (ok != true || !mounted) return;
      await _apply(draft, existing);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(OutlineDraft draft, OutlineItem? existing) async {
    final state = _state;
    final book = _book;
    final extras = _extras;
    final chapter = _chapter;
    if (state == null || book == null || extras == null || chapter == null) return;
    if (existing != null) {
      existing
        ..coreEvent = draft.coreEvent.trim().isEmpty ? existing.coreEvent : draft.coreEvent.trim()
        ..emotion = draft.emotion.trim().isEmpty ? existing.emotion : draft.emotion.trim()
        ..goal = draft.goal.trim().isEmpty ? existing.goal : draft.goal.trim()
        ..openingHook = draft.openingHook.trim().isEmpty ? existing.openingHook : draft.openingHook.trim()
        ..payoff = draft.payoff.trim().isEmpty ? existing.payoff : draft.payoff.trim()
        ..endingHook = draft.endingHook.trim().isEmpty ? existing.endingHook : draft.endingHook.trim()
        ..beats = draft.beats.trim().isEmpty ? existing.beats : draft.beats.trim();
      if (draft.notes.trim().isNotEmpty) existing.content = draft.notes.trim();
    } else {
      extras.outline.add(OutlineItem(
        id: 'o${DateTime.now().microsecondsSinceEpoch}',
        title: '第$_chapterNo章 ${chapter.title} 细纲',
        category: 'book',
        chapterId: widget.chapterId,
        coreEvent: draft.coreEvent.trim(),
        emotion: draft.emotion.trim(),
        goal: draft.goal.trim(),
        openingHook: draft.openingHook.trim(),
        payoff: draft.payoff.trim(),
        endingHook: draft.endingHook.trim(),
        beats: draft.beats.trim(),
        content: draft.notes.trim(),
      ));
    }
    await state.saveExtras(book.id);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final extras = _extras;
    OutlineItem? existing;
    if (extras != null) {
      for (final o in extras.outline) {
        if (o.chapterId == widget.chapterId) {
          existing = o;
          break;
        }
      }
    }
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(chapter == null ? '细纲生成' : '细纲生成 · ${chapter.title}')),
      body: chapter == null || extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '不用软件联网：① 复制下面的细纲请求发给 AI；② AI 返回后复制结果，回来点「从剪贴板粘贴并解析」。'
                  '确认后会写入本章的细纲要素（核心事件、情绪、钩子、爽点、情节走向）。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                if (existing != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '本章已有细纲《${existing.title}》'
                    '${missingOutlineFields(existing).isEmpty ? '，要素齐全' : '，缺：${missingOutlineFields(existing).join('、')}'}',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.accent, height: 1.6),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('① 细纲生成请求',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${_prompt.replaceAll(RegExp(r'\s'), '').length} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    title: const Text('查看导出内容（作品信息、人物、设定、前情、伏笔、细纲要领、JSON 格式）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 320),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _prompt,
                            style: const TextStyle(fontSize: 11.5, height: 1.6),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('复制给 AI', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('导出 txt', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '{"core_event":"……","emotion":"紧→爽→悬","goal":"……","opening_hook":"……","payoff":"……","ending_hook":"……","beats":["情节点1","情节点2"],"notes":"……"}',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 6),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析输入框',
                ),
                if (existing != null) ...[
                  const SizedBox(height: 18),
                  const Text('当前细纲要素',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Text(
                      [
                        if (existing.coreEvent.trim().isNotEmpty) '核心事件：${existing.coreEvent.trim()}',
                        if (existing.emotion.trim().isNotEmpty) '目标情绪：${existing.emotion.trim()}',
                        if (existing.goal.trim().isNotEmpty) '目标/关键选择：${existing.goal.trim()}',
                        if (existing.openingHook.trim().isNotEmpty) '章首钩子：${existing.openingHook.trim()}',
                        if (existing.payoff.trim().isNotEmpty) '爽点：${existing.payoff.trim()}',
                        if (existing.endingHook.trim().isNotEmpty) '章末钩子：${existing.endingHook.trim()}',
                        if (existing.beats.trim().isNotEmpty) '情节走向：${existing.beats.trim()}',
                        if (existing.content.trim().isNotEmpty) '备注：${existing.content.trim()}',
                      ].join('\n'),
                      style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

// ---------------- 开书资料生成：人物卡 / 设定条目 / 分章细纲 ----------------

class AiBookSetupPage extends StatefulWidget {
  const AiBookSetupPage({super.key, required this.bookId});

  final String bookId;

  @override
  State<AiBookSetupPage> createState() => _AiBookSetupPageState();
}

class _AiBookSetupPageState extends State<AiBookSetupPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  bool _busy = false;
  bool _inited = false;
  String _error = '';
  final _replyCtrl = TextEditingController();
  final _reqCtrl = TextEditingController();
  final _fromCtrl = TextEditingController();
  final _countCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    if (!mounted || book == null) return;
    if (!_inited) {
      final ordered = <ChapterMeta>[];
      for (final v in book.volumes) {
        ordered.addAll(v.chapters);
      }
      // 默认从第一个还没有细纲的章开始（都写了细纲就从下一章开始新建）；一次连写 10 章
      var from = ordered.length + 1;
      for (var i = 0; i < ordered.length; i++) {
        final has = extras.outline.any((o) => o.chapterId == ordered[i].id);
        if (!has) {
          from = i + 1;
          break;
        }
      }
      _fromCtrl.text = '$from';
      _countCtrl.text = '10';
      _inited = true;
    }
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
    });
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    _reqCtrl.dispose();
    _fromCtrl.dispose();
    _countCtrl.dispose();
    super.dispose();
  }

  /// 打开提示词配置：作品信息 / 本章要求 / 文风与硬约束 / 流派要点。
  /// 资料生成的请求会读取这些配置（流派、文风、字数、本章要求），改完刷新请求。
  Future<void> _editConfig() async {
    final bookId = widget.bookId;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('配置生成提示词'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'book'),
            child: const Text('作品信息（频道 / 分类 / 简介）', style: TextStyle(fontSize: 13)),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'chapter'),
            child: const Text('本章要求（字数 / 写作要求）', style: TextStyle(fontSize: 13)),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'style'),
            child: const Text('文风与硬约束', style: TextStyle(fontSize: 13)),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'genre'),
            child: const Text('流派要点（开书流派 / 要点）', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final onSaved = _load;
    switch (picked) {
      case 'book':
        await PromptConfigDialogs.editBookInfo(context, bookId, onSaved: onSaved);
        break;
      case 'chapter':
        await PromptConfigDialogs.editChapterRule(context, bookId, onSaved: onSaved);
        break;
      case 'style':
        await PromptConfigDialogs.editStyleRules(context, bookId, onSaved: onSaved);
        break;
      case 'genre':
        await PromptConfigDialogs.editGenrePack(context, bookId, onSaved: onSaved);
        break;
    }
  }

  String _currentPrompt() {
    final book = _book;
    final extras = _extras;
    if (book == null || extras == null) return '';
    final from = int.tryParse(_fromCtrl.text.trim()) ?? 1;
    final count = int.tryParse(_countCtrl.text.trim()) ?? 10;
    return buildBookSetupPrompt(book, extras,
        requirement: _reqCtrl.text, fromChapter: from, chapterCount: count);
  }

  Future<void> _copyPrompt() async {
    final prompt = _currentPrompt();
    if (prompt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: prompt));
    if (mounted) toast(context, '已复制资料生成请求');
  }

  Future<void> _exportPrompt() async {
    final prompt = _currentPrompt();
    final book = _book;
    if (prompt.isEmpty || book == null) return;
    final safe = '${book.title}_资料生成请求'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode(prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出资料生成请求',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出资料生成请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    final prompt = _currentPrompt();
    if (prompt.isEmpty) return;
    final out = await callAiDirect(context, prompt);
    if (out == null || !mounted) return;
    _replyCtrl.text = out;
    setState(() => _error = '');
    await _importReply();
  }

  Future<void> _importReply() async {
    if (_busy) return;
    BookSetupDraft draft;
    try {
      draft = parseBookSetupReply(_replyCtrl.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 解析失败：$e');
      return;
    }
    final state = _state;
    final book = _book;
    final extras = _extras;
    if (state == null || book == null || extras == null) return;
    setState(() {
      _error = '';
      _busy = true;
    });
    try {
      final stats = previewBookSetup(book, extras, draft, willCreateChapters: true);
      final lines = <String>[
        stats.describe(),
        '',
        if (draft.characters.isNotEmpty)
          '人物：${draft.characters.map((e) => e.name).join('、')}',
        if (draft.world.isNotEmpty)
          '设定：${draft.world.map((e) => '${e.category}·${e.title}').join('、')}',
        if (draft.outlines.isNotEmpty)
          '细纲章节：${draft.outlines.map((e) => '第${e.chapterNo}章').join('、')}',
        '',
        '重名的人物卡/设定会自动跳过；本书还没有的章节会按 AI 给的标题自动创建（归入最后一卷）；'
        '已有细纲只覆盖 AI 返回了的要素，不会删除原文；新节点可在「人物」「设定」「大纲」页继续修改。',
      ];
      final ok = await confirm(
        context,
        title: '确认把这批资料写入本书？',
        message: lines.join('\n'),
        confirm: '写入本书',
      );
      if (ok != true || !mounted) return;
      final real = applyBookSetup(book, extras, draft, createChapter: (no, title) {
        if (book.volumes.isEmpty) state.addVolume(book.id, '第一卷');
        final name = title.trim().isEmpty ? '第$no章' : title.trim();
        return state.addChapter(book.id, book.volumes.last.id, title: name);
      });
      await state.saveExtras(book.id);
      if (!mounted) return;
      if (real.totalChanged == 0) {
        toast(context, '没有可新增的内容（人物/设定可能已存在）');
        return;
      }
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final extras = _extras;
    final prompt = _currentPrompt();
    final totalChapters = book?.chapterCount ?? 0;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('资料生成'),
        actions: [
          TextButton.icon(
            onPressed: _editConfig,
            icon: const Icon(Icons.tune, size: 17),
            label: const Text('配置', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
      body: book == null || extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '不用软件联网：① 复制下面的请求发给 AI（可按作品信息补人物、设定、细纲）；'
                  '② AI 返回后复制结果，回来点「从剪贴板粘贴并解析」。确认后写入本书，重名自动跳过；'
                  '本书还没有的章节会按 AI 给的章节标题自动创建。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('生成范围与补充要求',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton(
                      onPressed: _editConfig,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('配置流派 / 文风', style: TextStyle(fontSize: 11)),
                    ),
                    Text('$totalChapters 章',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('起始章', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 62,
                      child: TextField(
                        controller: _fromCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        ),
                        style: const TextStyle(fontSize: 12.5),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Text('连写', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 62,
                      child: TextField(
                        controller: _countCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        ),
                        style: const TextStyle(fontSize: 12.5),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Text('章', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _reqCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    hintText: '补充要求（可空）：例如「补全前 10 章细纲；加一个反派和一个势力；主角妹妹也要建档」',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5, height: 1.5),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('① 给 AI 的资料生成请求',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${prompt.replaceAll(RegExp(r'\s'), '').length} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    title: const Text('查看导出内容（作品信息、已有资料、章节范围、流派要点、JSON 格式）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 320),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            prompt,
                            style: const TextStyle(fontSize: 11.5, height: 1.6),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('复制给 AI', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('导出 txt', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '{"characters":[{"name":"……","role":"人物定位","personality":"……","chapter_binding":"全章"}],"world":[{"category":"地点","title":"……","content":"……"}],"outlines":[{"chapter":1,"core_event":"……","opening_hook":"……","ending_hook":"……","beats":["……"]}]}',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 6),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析输入框',
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: Text(
                    '本书已有：人物卡 ${extras.characters.length} 张 · 设定 ${extras.world.length} 条 · 细纲节点 ${extras.outline.where((o) => o.chapterId != null && o.chapterId!.isNotEmpty).length} 个',
                    style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft),
                  ),
                ),
              ],
            ),
    );
  }
}

// ---------------- 拆文分析 ----------------

class AiDeconstructPage extends StatefulWidget {
  const AiDeconstructPage({super.key, required this.bookId});

  final String bookId;

  @override
  State<AiDeconstructPage> createState() => _AiDeconstructPageState();
}

class _AiDeconstructPageState extends State<AiDeconstructPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  String _kind = '长篇';
  bool _busy = false;
  String _error = '';
  final _textCtrl = TextEditingController();
  final _focusCtrl = TextEditingController();
  final _replyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    if (!mounted || book == null) return;
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
    });
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    _focusCtrl.dispose();
    _replyCtrl.dispose();
    super.dispose();
  }

  String _currentPrompt() =>
      buildDeconstructPrompt(_textCtrl.text, kind: _kind, focus: _focusCtrl.text);

  Future<void> _copyPrompt() async {
    final prompt = _currentPrompt();
    if (prompt.isEmpty) {
      toast(context, '先粘贴要拆的原文');
      return;
    }
    await Clipboard.setData(ClipboardData(text: prompt));
    if (mounted) toast(context, '已复制拆文请求');
  }

  Future<void> _exportPrompt() async {
    final prompt = _currentPrompt();
    if (prompt.isEmpty) {
      toast(context, '先粘贴要拆的原文');
      return;
    }
    final safe = '拆文请求_$_kind'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode(prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出拆文请求',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出拆文请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    final prompt = _currentPrompt();
    if (prompt.isEmpty) {
      toast(context, '先粘贴要拆的原文');
      return;
    }
    final out = await callAiDirect(context, prompt);
    if (out == null || !mounted) return;
    _replyCtrl.text = out;
    setState(() => _error = '');
    await _importReply();
  }

  Future<void> _importReply() async {
    if (_busy) return;
    DeconstructReport report;
    try {
      report = parseDeconstructReply(
        _replyCtrl.text,
        kind: _kind,
        sourceTitle: _book?.title ?? '',
      );
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 解析失败：$e');
      return;
    }
    final state = _state;
    final book = _book;
    final extras = _extras;
    if (state == null || book == null || extras == null) return;
    setState(() {
      _error = '';
      _busy = true;
    });
    try {
      final lines = <String>[
        '标题：${report.title}（${report.kind}）',
        if (report.oneLine.isNotEmpty) '一句话卖点：${report.oneLine}',
        if (report.sellingPoints.isNotEmpty) '核心卖点：${report.sellingPoints.length} 条',
        if (report.opening.isNotEmpty) '开篇拆解：已填写',
        if (report.structure.isNotEmpty) '结构节拍：${report.structure.length} 段',
        if (report.characters.isNotEmpty) '人物：${report.characters.length} 个',
        if (report.highlights.isNotEmpty) '爽点/情绪点：${report.highlights.length} 条',
        if (report.techniques.isNotEmpty) '可复用技法：${report.techniques.length} 条',
        if (report.lessons.isNotEmpty) '启示：${report.lessons.length} 条',
        '',
        '确认后会保存到本书的「拆文分析」列表，之后可查看，或一键把技法追加进本书文风。',
      ];
      final ok = await confirm(
        context,
        title: '确认保存这份拆文报告？',
        message: lines.join('\n'),
        confirm: '保存拆文',
      );
      if (ok != true || !mounted) return;
      extras.deconstructions.insert(0, report);
      await state.saveExtras(book.id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final extras = _extras;
    final prompt = _currentPrompt();
    final sourceLen = _textCtrl.text.replaceAll(RegExp(r'\s'), '').length;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('拆文分析')),
      body: book == null || extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '拆文分析：粘贴想拆的小说开头/章节/短篇正文，导出拆文请求给 AI，再把 AI 返回的 JSON 粘回来，'
                  '提炼卖点、结构节拍、人物功能和可复用技法，保存在本书里。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: '长篇', label: Text('长篇拆文', style: TextStyle(fontSize: 12))),
                        ButtonSegment(value: '短篇', label: Text('短篇拆文', style: TextStyle(fontSize: 12))),
                      ],
                      selected: {_kind},
                      showSelectedIcon: false,
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onSelectionChanged: (v) => setState(() => _kind = v.first),
                    ),
                    const Spacer(),
                    Text('原文 $sourceLen 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _textCtrl,
                  minLines: 8,
                  maxLines: 14,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: '把要拆的原文整段粘到这里（开头几章 / 一个完整情节段 / 一篇短篇正文）……',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5, height: 1.55),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _focusCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: '本次重点（可空）：例如「重点看开篇钩子、章末卡点和爽点密度」',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text('① 给 AI 的拆文请求', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${prompt.replaceAll(RegExp(r'\s'), '').length} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                if (prompt.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: const Text(
                      '先粘贴原文，这里会自动生成拆文请求。',
                      style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
                    ),
                  )
                else ...[
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      title: const Text('查看导出内容（拆文类型、原文、拆解要求、JSON 格式）',
                          style: TextStyle(fontSize: 11.5)),
                      children: [
                        Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(maxHeight: 300),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.paper,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              prompt,
                              style: const TextStyle(fontSize: 11.5, height: 1.6),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('复制给 AI', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('导出 txt', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '{"title":"……","one_line":"一句话卖点","selling_points":["……"],"opening":"开篇怎么抓人","structure":[{"part":"第1段","summary":"……","hook":"……"}],"characters":[{"name":"……","role":"……","function":"……","arc":"……"}],"highlights":["……"],"techniques":["……"],"lessons":["……"]}',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 6),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析输入框',
                ),
              ],
            ),
    );
  }
}
