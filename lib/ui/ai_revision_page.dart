import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_revision.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_run_helper.dart';
import 'common.dart';
import 'editor_page.dart';

/// 审核期间共享的可变状态：条目、采纳集合、建议文本输入框。
class RevisionAuditData {
  RevisionAuditData(this.items)
      : adopted = {for (var i = 0; i < items.length; i++) i} {
    for (var i = 0; i < items.length; i++) {
      final idx = i;
      ctrls[i] = TextEditingController(text: items[i].replacement)
        ..addListener(() => items[idx].replacement = ctrls[idx]!.text);
    }
  }

  final List<RevisionItem> items;
  final Set<int> adopted;
  final Map<int, TextEditingController> ctrls = {};

  List<int> indicesOf(RevisionOp op) => [
        for (var i = 0; i < items.length; i++)
          if (items[i].op == op) i,
      ];

  void dispose() {
    for (final c in ctrls.values) {
      c.dispose();
    }
    ctrls.clear();
  }
}

/// 改 / 删 / 增 的彩色小标签。
Widget revisionOpTag(RevisionOp op) {
  final (color, bg) = switch (op) {
    RevisionOp.replace => (AppColors.accent, AppColors.accentSoft),
    RevisionOp.delete => (AppColors.danger, const Color(0xFFF9E8E6)),
    RevisionOp.insert => (AppColors.ok, const Color(0xFFE7F1E9)),
  };
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
    child: Text(op.label,
        style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
  );
}

/// 作品页「标注修订」tab：选章节进入标注修订页。
class AiRevisionTab extends StatelessWidget {
  const AiRevisionTab({super.key, required this.book});

  final Book book;

  Future<void> _open(BuildContext context, ChapterMeta c) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiRevisionPage(bookId: book.id, chapterId: c.id),
      ),
    );
    if (context.mounted && saved == true) toast(context, '已写回审核后的修订');
  }

  Widget _row(BuildContext context, ChapterMeta c) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _open(context, c),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5)),
                      const SizedBox(height: 3),
                      Text('${c.words} 字 · 自己写提示词，逐条审核改 / 删 / 增',
                          style: const TextStyle(
                              fontSize: 10.5, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (book.volumes.isEmpty) {
      return const EmptyState(
        icon: Icons.edit_note_outlined,
        title: '还没有章节',
        description: '先在「目录」里建章节，再来做标注修订。',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '选一章：自己写修改要求，AI 逐条标注「改 / 删 / 增」并给出原文定位，'
          '由你分类审核、逐条勾选，预览确认后才写回正文。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 10),
        for (final v in book.volumes) ...[
          if (v.title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
              child: Text(
                v.title.trim(),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkSoft,
                ),
              ),
            ),
          for (final c in v.chapters) _row(context, c),
        ],
      ],
    );
  }
}

/// 标注式修订第一步：作者写提示词 → 给 AI → 粘贴并解析标注。
/// 解析后点「进入审计」，审核部分在独立的两级界面里做，避免本页过长。
class AiRevisionPage extends StatefulWidget {
  const AiRevisionPage({
    super.key,
    required this.bookId,
    required this.chapterId,
  });

  final String bookId;
  final String chapterId;

  @override
  State<AiRevisionPage> createState() => _AiRevisionPageState();
}

class _AiRevisionPageState extends State<AiRevisionPage> {
  AppState? _state;
  Book? _book;
  ChapterMeta? _chapter;
  String _body = '';
  String _chapterTitle = '';
  bool _busy = false;
  String _error = '';
  RevisionAuditData? _audit;

  final _instructionCtrl = TextEditingController(text: defaultRevisionInstruction);
  final _replyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _instructionCtrl.dispose();
    _replyCtrl.dispose();
    _audit?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    ChapterMeta? chapter;
    if (book != null) {
      for (final v in book.volumes) {
        for (final c in v.chapters) {
          if (c.id == widget.chapterId) chapter = c;
        }
      }
    }
    final body = chapter == null ? '' : await state.loadBody(widget.bookId, widget.chapterId);
    final ch = chapter;
    final b = book;
    if (!mounted || b == null || ch == null) return;
    setState(() {
      _state = state;
      _book = b;
      _chapter = ch;
      _chapterTitle = ch.title;
      _body = body;
    });
  }

  String get _prompt => buildRevisionPrompt(
        body: _body,
        instruction: _instructionCtrl.text,
        chapterTitle: _chapterTitle,
      );

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: _prompt));
    if (mounted) toast(context, '已复制修订请求');
  }

  Future<void> _exportPrompt() async {
    final safe = '${_chapterTitle}_修订请求'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safe.txt',
      bytes: utf8.encode(_prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出修订请求',
    );
    if (mounted && uri != null) toast(context, '已导出修订请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final out = await callAiDirect(context, _prompt);
      if (out == null || !mounted) return;
      _replyCtrl.text = out;
      await _parseReply();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _parseReply() async {
    List<RevisionItem> parsed;
    try {
      parsed = parseRevisionReply(_replyCtrl.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = '解析失败：$e');
      return;
    }
    _audit?.dispose();
    setState(() {
      _error = '';
      _audit = RevisionAuditData(parsed);
    });
  }

  Future<void> _openAudit() async {
    final data = _audit;
    final state = _state;
    final book = _book;
    if (data == null || state == null || book == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => RevisionAuditPage(
          bookId: widget.bookId,
          chapterId: widget.chapterId,
          chapterTitle: _chapterTitle,
          body: _body,
          data: data,
        ),
      ),
    );
    if (saved == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(bookId: widget.bookId, chapterId: widget.chapterId),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final title = _chapter == null ? '标注修订' : '标注修订 · ${_chapter!.title}';
    final audit = _audit;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton.icon(
            onPressed: _openEditor,
            icon: const Icon(Icons.edit_outlined, size: 15),
            label: const Text('看正文', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
      body: _body.isEmpty && _state == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '你写提示词，AI 只逐条标注「改 / 删 / 增」，不直接覆盖整章。'
                  '解析后进入审计界面，分类逐条勾选、改建议文字，确认后才写回正文。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      child: Text('① 你的修改要求（提示词）',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                    TextButton(
                      onPressed: () => setState(
                          () => _instructionCtrl.text = defaultRevisionInstruction),
                      child: const Text('恢复默认', style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _instructionCtrl,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '例如：把对话写得更克制，删掉重复的心理描写，在结尾补一句伏笔……',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
                const SizedBox(height: 12),
                Text('② 给 AI 的请求（含本章 ${TextCounter.count(_body, countPunctuation: true)} 字正文）',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                    title: const Text('查看导出内容（正文、你的要求、标注格式）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        constraints: const BoxConstraints(maxHeight: 280),
                        padding: const EdgeInsets.all(10),
                        child: SingleChildScrollView(
                          child: SelectableText(_prompt,
                              style: const TextStyle(fontSize: 11.5, height: 1.6)),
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
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.ios_share, size: 16),
                        label: const Text('导出请求', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text('③ 粘贴 AI 返回的标注 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '{"changes":[{"op":"改","original":"原文","replacement":"改后","reason":"理由"}]}',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 8),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _parseReply,
                  parseLabel: '解析标注',
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: audit == null ? null : _openAudit,
                    icon: const Icon(Icons.rate_review_outlined, size: 17),
                    label: Text(
                      audit == null ? '进入审计（先解析标注）' : '进入审计 · 共 ${audit.items.length} 条',
                      style: const TextStyle(fontSize: 13),
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 审计第一步：按「改 / 删 / 增」分类列出，点进某一类再逐条审核。
class RevisionAuditPage extends StatefulWidget {
  const RevisionAuditPage({
    super.key,
    required this.bookId,
    required this.chapterId,
    required this.chapterTitle,
    required this.body,
    required this.data,
  });

  final String bookId;
  final String chapterId;
  final String chapterTitle;
  final String body;
  final RevisionAuditData data;

  @override
  State<RevisionAuditPage> createState() => _RevisionAuditPageState();
}

class _RevisionAuditPageState extends State<RevisionAuditPage> {
  List<String> _warnings = [];
  String? _preview;

  RevisionAuditData get _data => widget.data;

  void _selectAll(bool all) => setState(() {
        _data.adopted.clear();
        if (all) {
          _data.adopted.addAll(List.generate(_data.items.length, (i) => i));
        }
        _preview = null;
      });

  Future<void> _previewApply() async {
    final chosen = [
      for (var i = 0; i < _data.items.length; i++)
        if (_data.adopted.contains(i)) _data.items[i],
    ];
    if (chosen.isEmpty) {
      toast(context, '先勾选至少一条修订');
      return;
    }
    final r = applyRevisions(widget.body, chosen);
    setState(() {
      _warnings = r.warnings;
      _preview = r.body;
    });
    // 用与正文完全相同的阅读模式打开预览，排版、字号、底色都一致
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(
          bookId: widget.bookId,
          chapterId: widget.chapterId,
          scratchBody: r.body,
          scratchTitle: '修订预览 · ${widget.chapterTitle}',
          initialReading: true,
          readingExitLabel: '退出审计',
          readingExitPops: true,
        ),
      ),
    );
  }

  Future<void> _writeBack() async {
    final preview = _preview;
    if (preview == null) return;
    final oldCount = TextCounter.count(widget.body, countPunctuation: true);
    final newCount = TextCounter.count(preview, countPunctuation: true);
    final ok = await confirm(
      context,
      title: '确认写回修订后的正文？',
      message: '采纳 ${_data.adopted.length} 条修订。'
          '正文 $oldCount 字 → $newCount 字。\n'
          '旧版会留在历史版本里，可随时找回。',
      confirm: '写回本章',
      preview: preview,
      previewLabel: '查看修订后的正文',
    );
    if (ok != true || !mounted) return;
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    if (book == null) return;
    await state.saveBody(book, widget.chapterId, preview);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _openCategory(RevisionOp op) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RevisionCategoryPage(
          op: op,
          data: _data,
          chapterTitle: widget.chapterTitle,
        ),
      ),
    );
    if (mounted) setState(() => _preview = null);
  }

  Widget _categoryCard(RevisionOp op, String desc) {
    final all = _data.indicesOf(op);
    final chosen = all.where((i) => _data.adopted.contains(i)).length;
    final (color, bg) = switch (op) {
      RevisionOp.replace => (AppColors.accent, AppColors.accentSoft),
      RevisionOp.delete => (AppColors.danger, const Color(0xFFF9E8E6)),
      RevisionOp.insert => (AppColors.ok, const Color(0xFFE7F1E9)),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: all.isEmpty ? null : () => _openCategory(op),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
                  child: Text(op.label,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${op.label} · ${all.length} 条',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(desc,
                          style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                Text('采纳 $chosen/${all.length}',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _data.items.length;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('审计 · ${widget.chapterTitle}', overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(
            onPressed: () => _selectAll(_data.adopted.length != total),
            child: Text(_data.adopted.length == total ? '全不选' : '全选',
                style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          Text('共 $total 条标注，已采纳 ${_data.adopted.length} 条。'
              '点进分类逐条勾选、改建议文字，再预览写回。',
              style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7)),
          const SizedBox(height: 12),
          _categoryCard(RevisionOp.replace, '替换正文里的原句'),
          _categoryCard(RevisionOp.delete, '删掉正文里的原句'),
          _categoryCard(RevisionOp.insert, '在指定位置补充内容'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _previewApply,
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('预览修订', style: TextStyle(fontSize: 12.5)),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    minimumSize: const Size(0, 44),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _preview == null ? null : _writeBack,
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('确认写回', style: TextStyle(fontSize: 12.5)),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    minimumSize: const Size(0, 44),
                    textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
          if (_warnings.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('以下标注没能定位，已跳过：',
                      style: TextStyle(fontSize: 11.5, color: AppColors.danger)),
                  for (final w in _warnings)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('· $w',
                          style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 审计第二步：只显示某一类（改 / 删 / 增）的条目，逐条勾选与编辑建议文字。
class RevisionCategoryPage extends StatefulWidget {
  const RevisionCategoryPage({
    super.key,
    required this.op,
    required this.data,
    required this.chapterTitle,
  });

  final RevisionOp op;
  final RevisionAuditData data;
  final String chapterTitle;

  @override
  State<RevisionCategoryPage> createState() => _RevisionCategoryPageState();
}

class _RevisionCategoryPageState extends State<RevisionCategoryPage> {
  RevisionAuditData get _data => widget.data;
  List<int> get _indices => _data.indicesOf(widget.op);

  void _toggle(int i, bool? v) => setState(() {
        if (v == true) {
          _data.adopted.add(i);
        } else {
          _data.adopted.remove(i);
        }
      });

  void _selectAll(bool all) => setState(() {
        for (final i in _indices) {
          if (all) {
            _data.adopted.add(i);
          } else {
            _data.adopted.remove(i);
          }
        }
      });

  Widget _itemCard(int i, RevisionItem it) {
    final chosen = _data.adopted.contains(i);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: chosen ? AppColors.accent.withValues(alpha: 0.45) : AppColors.line,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: chosen,
                onChanged: (v) => _toggle(i, v),
                activeColor: AppColors.accent,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              const SizedBox(width: 4),
              Text('第 ${i + 1} 条',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
              const Spacer(),
              revisionOpTag(it.op),
            ],
          ),
          if (it.op != RevisionOp.insert && it.original.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Text('原文', style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
            Text(it.original,
                style: const TextStyle(
                    fontSize: 12, height: 1.6, color: AppColors.danger,
                    decoration: TextDecoration.lineThrough)),
          ],
          if (it.op != RevisionOp.delete) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(it.op == RevisionOp.insert ? '新增内容' : '改为',
                    style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                const Spacer(),
                const Text('可编辑', style: TextStyle(fontSize: 10, color: AppColors.inkSoft)),
              ],
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _data.ctrls[i],
              minLines: 1,
              maxLines: 6,
              decoration: const InputDecoration(
                isDense: true, border: OutlineInputBorder(),
              ),
              style: const TextStyle(fontSize: 12.5, height: 1.6),
            ),
          ],
          if (it.op == RevisionOp.insert && it.anchor.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('插在「${it.anchor}」${it.position == 'before' ? '之前' : '之后'}',
                style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
          ],
          if (it.reason.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('理由：${it.reason.trim()}',
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.5)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final indices = _indices;
    final chosenCount = indices.where((i) => _data.adopted.contains(i)).length;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('${widget.op.label} · ${indices.length} 条 · ${widget.chapterTitle}',
            overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(
            onPressed: () => _selectAll(chosenCount != indices.length),
            child: Text(chosenCount == indices.length ? '全不选' : '全选',
                style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          Text('已采纳本类 $chosenCount / ${indices.length} 条。勾选要采纳的，'
              '建议文字可以直接改，返回审计页后预览并写回。',
              style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7)),
          const SizedBox(height: 10),
          if (indices.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(
                  child: Text('这一类没有标注',
                      style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft))),
            )
          else
            for (final i in indices) _itemCard(i, _data.items[i]),
        ],
      ),
    );
  }
}
