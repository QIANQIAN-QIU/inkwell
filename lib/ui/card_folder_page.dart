import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_card_gen.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_generate_card_page.dart';
import 'card_edit_pages.dart';
import 'common.dart';

/// 把人物卡整理成可贴给 AI 的文本。
String formatCharacterInfo(CharacterCard c) {
  final buf = StringBuffer();
  buf.writeln('【人物】${c.name}');
  if (c.role.trim().isNotEmpty) buf.writeln('定位：${c.role.trim()}');
  if (c.gender.trim().isNotEmpty) buf.writeln('性别：${c.gender.trim()}');
  if (c.group.trim().isNotEmpty) buf.writeln('分组：${c.group.trim()}');
  if (c.chapterBinding.trim().isNotEmpty) buf.writeln('绑定章节：${c.chapterBinding.trim()}');
  for (final st in c.stages) {
    final b = st.chapterBinding.trim();
    buf.writeln('【分章状态：${b.isEmpty ? '未绑定' : b}】');
    if (st.age.trim().isNotEmpty) buf.writeln('年龄：${st.age.trim()}');
    if (st.appearance.trim().isNotEmpty) buf.writeln('外貌：${st.appearance.trim()}');
    if (st.feature.trim().isNotEmpty) buf.writeln('性格：${st.feature.trim()}');
    if (st.specialty.trim().isNotEmpty) buf.writeln('特长：${st.specialty.trim()}');
    if (st.background.trim().isNotEmpty) buf.writeln('背景：${st.background.trim()}');
    if (st.relations.trim().isNotEmpty) buf.writeln('关系：${st.relations.trim()}');
  }
  return buf.toString().trim();
}

/// 把设定条目整理成可贴给 AI 的文本。
String formatWorldInfo(WorldEntry w) {
  final buf = StringBuffer();
  buf.writeln('【设定】${w.title}');
  if (w.category.trim().isNotEmpty) buf.writeln('分类：${w.category.trim()}');
  if (w.group.trim().isNotEmpty) buf.writeln('分组：${w.group.trim()}');
  if (w.chapterBinding.trim().isNotEmpty) buf.writeln('绑定章节：${w.chapterBinding.trim()}');
  if (w.content.trim().isNotEmpty) buf.writeln('内容：${w.content.trim()}');
  return buf.toString().trim();
}

/// 人物库里点进某个文件夹后的独立页面（像 Windows 双击文件夹进目录）。
class CharacterFolderPage extends StatefulWidget {
  const CharacterFolderPage({
    super.key,
    required this.bookId,
    required this.group,
  });

  final String bookId;
  /// '' 表示默认文件夹（未分组）
  final String group;

  @override
  State<CharacterFolderPage> createState() => _CharacterFolderPageState();
}

class _CharacterFolderPageState extends State<CharacterFolderPage> {
  AppState? _state;
  BookExtras? _extras;
  bool get _isDefault => widget.group.isEmpty;
  String get _name => _isDefault ? '默认文件夹（未分组）' : widget.group;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    if (!mounted) return;
    setState(() {
      _state = state;
      _extras = extras;
    });
  }

  List<CharacterCard> get _items {
    final all = _extras?.characters ?? const <CharacterCard>[];
    return _isDefault
        ? all.where((c) => c.group.trim().isEmpty).toList()
        : all.where((c) => c.group == widget.group).toList();
  }

  Future<void> _edit(CharacterCard? card) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CharacterEditPage(
          bookId: widget.bookId,
          card: card,
          groups: _extras?.characterGroups ?? const <String>[],
          defaultGroup: widget.group,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _aiGenerate() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiGenerateCardPage(
          bookId: widget.bookId,
          kind: AiCardKind.character,
          group: widget.group,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _copyCharacter(CharacterCard c) async {
    await Clipboard.setData(ClipboardData(text: formatCharacterInfo(c)));
    if (mounted) toast(context, '已复制「${c.name}」的信息');
  }

  Future<void> _delete(CharacterCard c) async {
    final ok = await confirm(context,
        title: '删除人物「${c.name}」？', confirm: '删除', danger: true);
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.characters.removeWhere((e) => e.id == c.id);
    await state.saveExtras(widget.bookId);
    await _load();
  }

  Widget _tile(CharacterCard c) {
    return GestureDetector(
      onTap: () => _edit(c),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line, width: 0.7),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.accentSoft,
              child: Text(
                c.name.isEmpty ? '?' : String.fromCharCode(c.name.runes.first),
                style: const TextStyle(fontSize: 15, color: AppColors.accent, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(c.name,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                      if (c.role.isNotEmpty) TagDot(label: c.role),
                      if (c.age.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(c.age, style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [c.personality, c.specialty, c.background]
                            .where((e) => e.isNotEmpty)
                            .join(' · ')
                            .isEmpty
                        ? '还没有补充设定'
                        : [c.personality, c.specialty, c.background]
                            .where((e) => e.isNotEmpty)
                            .join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, height: 1.5, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '复制信息',
              onPressed: () => _copyCharacter(c),
              icon: const Icon(Icons.copy_outlined, size: 17, color: AppColors.accent),
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () => _delete(c),
              icon: const Icon(Icons.delete_outline, size: 17, color: AppColors.inkSoft),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(_name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'AI 生成人物',
            onPressed: _aiGenerate,
            icon: const Icon(Icons.auto_awesome, size: 19, color: AppColors.accent),
          ),
        ],
      ),
      body: _extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              children: [
                Text('$_name · ${items.length} 人',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                const SizedBox(height: 12),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 30),
                    child: Center(
                      child: Text('这个文件夹还是空的',
                          style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    ),
                  ),
                for (final c in items) _tile(c),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _edit(null),
                  icon: const Icon(Icons.person_add_outlined, size: 17),
                  label: const Text('在此文件夹添加人物'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accent,
                    side: const BorderSide(color: AppColors.line),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 设定库里点进某个文件夹后的独立页面。
class WorldFolderPage extends StatefulWidget {
  const WorldFolderPage({
    super.key,
    required this.bookId,
    required this.group,
  });

  final String bookId;
  final String group;

  @override
  State<WorldFolderPage> createState() => _WorldFolderPageState();
}

class _WorldFolderPageState extends State<WorldFolderPage> {
  AppState? _state;
  BookExtras? _extras;
  static const _categories = ['全部', '地点', '势力', '物品', '功法', '设定', '其他'];
  bool get _isDefault => widget.group.isEmpty;
  String get _name => _isDefault ? '默认文件夹（未分组）' : widget.group;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    if (!mounted) return;
    setState(() {
      _state = state;
      _extras = extras;
    });
  }

  List<WorldEntry> get _items {
    final all = _extras?.world ?? const <WorldEntry>[];
    return _isDefault
        ? all.where((e) => e.group.trim().isEmpty).toList()
        : all.where((e) => e.group == widget.group).toList();
  }

  Future<void> _edit(WorldEntry? entry) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => WorldEditPage(
          bookId: widget.bookId,
          categories: _categories,
          defaultCategory: '设定',
          groups: _extras?.worldGroups ?? const <String>[],
          defaultGroup: widget.group,
          entry: entry,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _aiGenerate() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiGenerateCardPage(
          bookId: widget.bookId,
          kind: AiCardKind.world,
          group: widget.group,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  Future<void> _copyWorld(WorldEntry e) async {
    await Clipboard.setData(ClipboardData(text: formatWorldInfo(e)));
    if (mounted) toast(context, '已复制「${e.title}」的信息');
  }

  Future<void> _delete(WorldEntry e) async {
    final ok = await confirm(context,
        title: '删除「${e.title}」？', confirm: '删除', danger: true);
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.world.removeWhere((x) => x.id == e.id);
    await state.saveExtras(widget.bookId);
    await _load();
  }

  Widget _tile(WorldEntry e) {
    return GestureDetector(
      onTap: () => _edit(e),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line, width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (e.category.isNotEmpty) TagDot(label: e.category),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(e.title,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: '复制信息',
                  onPressed: () => _copyWorld(e),
                  icon: const Icon(Icons.copy_outlined, size: 17, color: AppColors.accent),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  tooltip: '删除',
                  onPressed: () => _delete(e),
                  icon: const Icon(Icons.delete_outline, size: 17, color: AppColors.inkSoft),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if (e.content.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                e.content,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.inkSoft),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(_name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'AI 生成设定',
            onPressed: _aiGenerate,
            icon: const Icon(Icons.auto_awesome, size: 19, color: AppColors.accent),
          ),
        ],
      ),
      body: _extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
              children: [
                Text('$_name · ${items.length} 条',
                    style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                const SizedBox(height: 12),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 30),
                    child: Center(
                      child: Text('这个文件夹还是空的',
                          style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                    ),
                  ),
                for (final e in items) _tile(e),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _edit(null),
                  icon: const Icon(Icons.add, size: 17),
                  label: const Text('在此文件夹添加设定'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.accent,
                    side: const BorderSide(color: AppColors.line),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ),
    );
  }
}
