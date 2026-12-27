import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_card_gen.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../models/models.dart';
import 'ai_run_helper.dart';
import 'card_folder_page.dart';
import 'card_picker.dart';
import 'common.dart';

/// AI 生成人物 / 设定：填描述 → 给 AI 的请求 → 粘贴 JSON → 批量入库。
class AiGenerateCardPage extends StatefulWidget {
  const AiGenerateCardPage({
    super.key,
    required this.bookId,
    required this.kind,
    this.group = '',
  });

  final String bookId;
  final AiCardKind kind;
  final String group;

  @override
  State<AiGenerateCardPage> createState() => _AiGenerateCardPageState();
}

class _AiGenerateCardPageState extends State<AiGenerateCardPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  bool _busy = false;
  String _error = '';
  final _reqCtrl = TextEditingController();
  final _replyCtrl = TextEditingController();
  final Set<String> _contextIds = {};

  bool get _isChar => widget.kind == AiCardKind.character;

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
    _reqCtrl.dispose();
    _replyCtrl.dispose();
    super.dispose();
  }

  String _prompt() {
    final book = _book;
    final extras = _extras;
    if (book == null || extras == null) return '';
    final names = _isChar
        ? extras.characters.map((c) => c.name).toList()
        : extras.world.map((w) => w.title).toList();
    final contextItems = _isChar
        ? extras.characters
            .where((c) => _contextIds.contains(c.id))
            .map(formatCharacterInfo)
            .toList()
        : extras.world
            .where((w) => _contextIds.contains(w.id))
            .map(formatWorldInfo)
            .toList();
    return buildAiCardPrompt(
      book,
      widget.kind,
      _reqCtrl.text,
      existingNames: names,
      contextItems: contextItems,
    );
  }

  /// 选已有的人物/设定作为前置条件，带进请求让 AI 参考。
  /// 跟人物/设定库一样按文件夹浏览，不把所有条目平铺在一起。
  Future<void> _pickContext() async {
    final extras = _extras;
    if (extras == null) return;
    final items = _isChar
        ? extras.characters
            .map((c) => CardPickItem(
                  id: c.id,
                  name: c.name,
                  subtitle: [c.role, c.gender, ...c.stages.map((s) => s.feature)]
                      .where((x) => x.trim().isNotEmpty)
                      .join(' · '),
                  group: c.group,
                ))
            .toList()
        : extras.world
            .map((w) => CardPickItem(
                  id: w.id,
                  name: w.title,
                  subtitle: [w.category, w.content]
                      .where((x) => x.trim().isNotEmpty)
                      .join(' · '),
                  group: w.group,
                ))
            .toList();
    if (items.isEmpty) {
      toast(context, '还没有已有的${_isChar ? '人物' : '设定'}，先去添加');
      return;
    }
    final chosen = await pickCardsFromFolders(
      context: context,
      title: '参考已有${_isChar ? '人物' : '设定'}',
      selected: _contextIds,
      groups: _isChar ? extras.characterGroups : extras.worldGroups,
      items: items,
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _contextIds
        ..clear()
        ..addAll(chosen);
    });
  }

  Future<void> _copyPrompt() async {
    final p = _prompt();
    if (p.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: p));
    if (mounted) toast(context, '已复制给 AI 的请求');
  }

  Future<void> _runAi() async {
    if (_busy) return;
    final p = _prompt();
    if (p.isEmpty) return;
    setState(() => _busy = true);
    try {
      final out = await callAiDirect(context, p);
      if (out == null || !mounted) return;
      _replyCtrl.text = out;
      setState(() => _error = '');
      await _importReply();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importReply() async {
    if (_busy) return;
    List<AiCardDraft> drafts;
    try {
      drafts = parseAiCardReply(_replyCtrl.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = '解析失败：$e');
      return;
    }
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final existing = (_isChar
            ? extras.characters.map((c) => c.name.trim())
            : extras.world.map((w) => w.title.trim()))
        .toSet();
    final fresh = drafts
        .where((d) => d.name.trim().isNotEmpty && !existing.contains(d.name.trim()))
        .toList();
    final skipped = drafts.length - fresh.length;
    if (fresh.isEmpty) {
      setState(() => _error = '全部与已有名称重复，没有可导入的');
      return;
    }
    String clip(String s, int max) =>
        s.length <= max ? s : '${s.substring(0, max)}…';

    String previewLine(AiCardDraft d) {
      if (!_isChar) return '· ${d.name}：${clip(d.description, 40)}';
      final tags = [d.role, d.gender, d.age].where((x) => x.isNotEmpty).join(' / ');
      final desc = d.description.isNotEmpty
          ? d.description
          : [d.personality, d.specialty].where((x) => x.isNotEmpty).join(' · ');
      return '· ${d.name}${tags.isEmpty ? '' : '（$tags）'}：${clip(desc, 40)}';
    }

    final lines = <String>[
      '${_isChar ? '人物' : '设定'}：新增 ${fresh.length}${skipped > 0 ? '，跳过重名 $skipped' : ''}',
      for (final d in fresh) previewLine(d),
      '',
      '${widget.group.isEmpty ? '未分组' : '分组：${widget.group}'}；导入后可在${_isChar ? '人物' : '设定'}页继续修改。',
    ];
    final ok = await confirm(
      context,
      title: '确认导入这批${_isChar ? '人物' : '设定'}？',
      message: lines.join('\n'),
      confirm: '导入',
    );
    if (ok != true || !mounted) return;
    final ts = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < fresh.length; i++) {
      final d = fresh[i];
      if (_isChar) {
        extras.characters.add(CharacterCard(
          id: 'ai${ts}_$i',
          name: d.name.trim(),
          role: d.role.trim(),
          gender: d.gender.trim(),
          group: widget.group,
          stages: [
            CharacterStage(
              chapterBinding: '全章',
              feature: d.personality.trim(),
              specialty: d.specialty.trim(),
              background: d.background.trim(),
              relations: d.relations.trim(),
              age: d.age.trim(),
              appearance: d.appearance.trim(),
            ),
          ],
        ));
      } else {
        extras.world.add(WorldEntry(
          id: 'ai${ts}_$i',
          title: d.name.trim(),
          content: d.description,
          category: '设定',
          group: widget.group,
        ));
      }
    }
    if (widget.group.isNotEmpty) {
      final groups = widget.kind == AiCardKind.character
          ? extras.characterGroups
          : extras.worldGroups;
      if (!groups.contains(widget.group)) groups.add(widget.group);
    }
    await state.saveExtras(widget.bookId);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final label = _isChar ? '人物' : '设定';
    final prompt = _prompt();
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text('AI 生成$label')),
      body: _book == null || _extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                Text(
                  '描述你想要的$label（身份、性格、作用、风格都行），让 AI 生成一条名称和描述；'
                  '把返回的 JSON 粘回来，确认后批量写入，重名自动跳过。',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reqCtrl,
                  minLines: 3,
                  maxLines: 6,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: '你想要什么样的$label',
                    hintText: _isChar
                        ? '例如：一个沉默寡言的机械师，和主角有旧怨，后期会反水'
                        : '例如：三座悬空城的名字和来历，偏古风，各有一条规则',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '参考已有$label（前置条件）：${_contextIds.isEmpty ? '未选' : '已选 ${_contextIds.length} 条'}',
                        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _pickContext,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('选择', style: TextStyle(fontSize: 12)),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
                if (widget.group.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('生成后归入：${widget.group} 文件夹',
                      style: const TextStyle(fontSize: 11, color: AppColors.accent)),
                ],
                const SizedBox(height: 14),
                Text('① 给 AI 的请求（${prompt.replaceAll(RegExp(r'\s'), '').length} 字）',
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
                    title: const Text('查看导出内容（作品信息、已有名单、描述、JSON 格式）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        constraints: const BoxConstraints(maxHeight: 280),
                        padding: const EdgeInsets.all(10),
                        child: SingleChildScrollView(child: SelectableText(prompt,
                            style: const TextStyle(fontSize: 11.5, height: 1.6))),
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
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '[{"name":"名称","description":"一段描述"}]',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 8),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析并导入',
                ),
              ],
            ),
    );
  }
}
