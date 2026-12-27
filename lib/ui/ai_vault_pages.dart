import 'dart:convert';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/chapter_binding.dart';
import '../core/quality_check.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'card_edit_pages.dart';
import 'common.dart';
import 'editor_page.dart';

// ============================================================
// AI 产出库：像文件夹一样列出 AI 返回的所有内容，点开都能改。
// 正文 / 章节追踪 / 审稿记录 / 分章细纲 / 人物卡 / 设定条目 /
// 伏笔清单 / 双时间线 / 拆文报告。
// ============================================================

List<ChapterMeta> _vaultChapters(Book book) {
  final out = <ChapterMeta>[];
  for (final v in book.volumes) {
    out.addAll(v.chapters);
  }
  return out;
}

List<String> _splitLines(String raw) => raw
    .split('\n')
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

String _clip(String s, [int max = 36]) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= max ? t : '${t.substring(0, max)}…';
}

/// 离开编辑页前：dirty 时问 取消 / 不保存 / 保存并退出。
Future<void> vaultMaybeLeave({
  required BuildContext context,
  required bool dirty,
  required Future<void> Function() onSave,
}) async {
  if (!dirty) {
    Navigator.of(context).pop();
    return;
  }
  final choice = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('有未保存的修改'),
      content: const Text('离开前要保存吗？'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('取消')),
        TextButton(onPressed: () => Navigator.pop(ctx, 1), child: const Text('不保存')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 2), child: const Text('保存并退出')),
      ],
    ),
  );
  if (choice == null || choice == 0 || !context.mounted) return;
  if (choice == 1) {
    Navigator.of(context).pop();
    return;
  }
  await onSave();
}

/// 编辑页统一外壳：AppBar 带「保存」，返回键走未保存提醒。
class VaultEditorScaffold extends StatelessWidget {
  const VaultEditorScaffold({
    super.key,
    required this.title,
    required this.dirty,
    required this.onSave,
    required this.children,
  });

  final String title;
  final bool dirty;
  final Future<void> Function() onSave;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          vaultMaybeLeave(context: context, dirty: dirty, onSave: onSave);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(
          title: Text(title, overflow: TextOverflow.ellipsis),
          actions: [
            TextButton(onPressed: onSave, child: const Text('保存')),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          children: children,
        ),
      ),
    );
  }
}

Widget _vaultField(
  TextEditingController c,
  String label, {
  String? hint,
  int minLines = 1,
  VoidCallback? onChanged,
  TextInputType? keyboardType,
}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        minLines: minLines,
        maxLines: minLines > 1 ? null : 1,
        keyboardType: keyboardType,
        onChanged: onChanged == null ? null : (_) => onChanged(),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          alignLabelWithHint: minLines > 1,
        ),
        style: TextStyle(fontSize: 13, height: minLines > 1 ? 1.6 : 1.3),
      ),
    );

Widget _sectionHead(String title, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          ?trailing,
        ],
      ),
    );

Widget _addButton(String label, VoidCallback onTap) => TextButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.add, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );

Widget _dangerButton(String label, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.delete_outline, size: 17),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.danger,
          side: BorderSide(color: AppColors.danger.withValues(alpha: 0.4)),
        ),
      ),
    );

Widget _cardBox({required Widget child}) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: child,
    );

Widget _chapterDropdown(
  BuildContext context,
  String label,
  String value,
  List<ChapterMeta> chapters,
  ValueChanged<String> onChanged,
) {
  final exists = value.isNotEmpty && chapters.any((c) => c.id == value);
  final future = isFutureChapterRef(value);
  final futureNo = futureChapterNo(value);
  final shown = future ? '__future__' : (exists ? value : '');
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, isDense: true),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: shown,
          isExpanded: true,
          isDense: true,
          style: const TextStyle(fontSize: 13, color: AppColors.ink),
          items: [
            const DropdownMenuItem(
              value: '',
              child: Text('未关联章节', style: TextStyle(fontSize: 13)),
            ),
            DropdownMenuItem(
              value: '__future__',
              child: Text(
                future ? '第$futureNo章（未创建）' : '未创建章节（填章号）',
                style: const TextStyle(fontSize: 13),
              ),
            ),
            for (var i = 0; i < chapters.length; i++)
              DropdownMenuItem(
                value: chapters[i].id,
                child: Text(
                  '第${i + 1}章 ${chapters[i].title}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          ],
          onChanged: (v) async {
            if (v == null) return;
            if (v == '__future__') {
              final no = await _askChapterNo(context, initial: futureNo);
              if (no == null || !context.mounted) return;
              onChanged('$futureChapterPrefix$no');
              return;
            }
            onChanged(v);
          },
        ),
      ),
    ),
  );
}

Future<int?> _askChapterNo(BuildContext context, {int initial = 0}) async {
  final ctrl = TextEditingController(text: initial > 0 ? '$initial' : '');
  final raw = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('未创建章节'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: '第几章（全书连续章号）',
          isDense: true,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
          child: const Text('确定'),
        ),
      ],
    ),
  );
  if (raw == null) return null;
  final n = int.tryParse(raw);
  if (n == null || n <= 0) {
    if (context.mounted) toast(context, '请填正整数章号');
    return null;
  }
  return n;
}

// ---------------- 产出库主视图 ----------------

class AiVaultView extends StatefulWidget {
  const AiVaultView({super.key, required this.bookId, this.onChanged});

  final String bookId;
  final VoidCallback? onChanged;

  @override
  State<AiVaultView> createState() => _AiVaultViewState();
}

class _AiVaultViewState extends State<AiVaultView> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;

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

  Future<void> _open(Widget page) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => page),
    );
    if (!mounted) return;
    if (saved == true) widget.onChanged?.call();
    await _load();
  }

  /// 通用：把模型 JSON 往返复制一份，换 id、给标题加「副本」。
  Map<String, dynamic> _cloneJson(Map<String, dynamic> src) {
    final j = jsonDecode(jsonEncode(src)) as Map<String, dynamic>;
    j['id'] = 'copy${DateTime.now().microsecondsSinceEpoch}';
    return j;
  }

  Future<void> _copyCharacter(CharacterCard c) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final j = _cloneJson(c.toJson());
    j['name'] = '${c.name.trim().isEmpty ? '未命名' : c.name.trim()} 副本';
    extras.characters.add(CharacterCard.fromJson(j));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制人物卡');
    await _load();
  }

  Future<void> _copyWorld(WorldEntry w) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final j = _cloneJson(w.toJson());
    j['title'] = '${w.title.trim().isEmpty ? '未命名' : w.title.trim()} 副本';
    extras.world.add(WorldEntry.fromJson(j));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制设定');
    await _load();
  }

  Future<void> _copyForeshadow(ForeshadowTrack f) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final j = _cloneJson(f.toJson());
    j['title'] = '${f.title.trim().isEmpty ? '未命名伏笔' : f.title.trim()} 副本';
    extras.foreshadows.add(ForeshadowTrack.fromJson(j));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制伏笔');
    await _load();
  }

  Future<void> _copyTimeline(TimelineEvent t) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.timeline.add(TimelineEvent.fromJson(_cloneJson(t.toJson())));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制时间线');
    await _load();
  }

  Future<void> _copyDeconstruct(DeconstructReport r) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final j = _cloneJson(r.toJson());
    j['title'] = '${r.title.trim().isEmpty ? '拆文报告' : r.title.trim()} 副本';
    extras.deconstructions.insert(0, DeconstructReport.fromJson(j));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制拆文报告');
    await _load();
  }

  Future<void> _copyOutline(OutlineItem o) async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final j = _cloneJson(o.toJson());
    j['title'] = '${o.title.trim().isEmpty ? '未命名细纲' : o.title.trim()} 副本';
    extras.outline.add(OutlineItem.fromJson(j));
    await state.saveExtras(widget.bookId);
    if (mounted) toast(context, '已复制细纲');
    await _load();
  }

  String _chapterName(List<ChapterMeta> chapters, String id) {
    if (isFutureChapterRef(id)) {
      final n = futureChapterNo(id);
      return n > 0 ? '第$n章（未创建）' : '未创建章节';
    }
    final i = chapters.indexWhere((c) => c.id == id);
    return i < 0 ? '未关联章节' : '第${i + 1}章 ${chapters[i].title}';
  }

  Widget _item({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    VoidCallback? onCopy,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: AppColors.paper,
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: AppColors.inkSoft),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w500)),
                        if (subtitle != null && subtitle.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10.5, height: 1.45, color: AppColors.inkSoft),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (onCopy != null)
                    IconButton(
                      tooltip: '复制一份',
                      onPressed: onCopy,
                      icon: const Icon(Icons.copy_outlined, size: 15, color: AppColors.inkSoft),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    ),
                  const Icon(Icons.edit_outlined, size: 15, color: AppColors.inkSoft),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _folder({
    required IconData icon,
    required String title,
    required String hint,
    required int count,
    required List<Widget> children,
    VoidCallback? onAdd,
    String addLabel = '新增',
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.line, width: 0.7),
        ),
        child: Theme(
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
            splashColor: Colors.transparent,
          ),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 10, 8),
            leading: Icon(icon, size: 21, color: AppColors.accent),
            title: Row(
              children: [
                Flexible(
                  child: Text(title,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.accentSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('$count',
                      style: const TextStyle(fontSize: 10.5, color: AppColors.accent)),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(hint,
                  style: const TextStyle(fontSize: 10.5, height: 1.45, color: AppColors.inkSoft)),
            ),
            children: [
              if (children.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('这里还是空的',
                        style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                  ),
                ),
              ...children,
              if (onAdd != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: _addButton(addLabel, onAdd),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final book = _book;
    final extras = _extras;
    if (book == null || extras == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    final state = _state;
    final chapters = _vaultChapters(book);
    final prefsGroup = state?.prefs.chapterGroupSize ?? 50;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          'AI 产出库：AI 返回的内容都按类型收在下面的「文件夹」里——正文、追踪、审稿、细纲、人物、设定、伏笔、时间线、拆文。'
          '点开文件夹再点任意一条，都能直接改；保存后写回本书，写章和追踪也会跟着用新内容。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 12),

        // 正文
        _folder(
          icon: Icons.folder_outlined,
          title: '正文',
          hint: 'AI 写回的章节正文；点开进入编辑器，改完自动保存',
          count: chapters.length,
          children: [
            for (final c in chapters)
              _item(
                icon: Icons.description_outlined,
                title: c.title,
                subtitle: '${c.words} 字 · ${extras.tracks.containsKey(c.id) ? '已导回追踪' : '还没追踪'}',
                onTap: () => _open(EditorPage(bookId: widget.bookId, chapterId: c.id)),
              ),
          ],
        ),

        // 章节追踪
        _folder(
          icon: Icons.track_changes_outlined,
          title: '章节追踪',
          hint: 'AI 返回的概要、钩子、事件、角色状态、下一章承诺、连续性风险；点开逐项改',
          count: extras.tracks.length,
          children: [
            for (final c in chapters)
              if (extras.tracks[c.id] != null)
                _item(
                  icon: Icons.assignment_outlined,
                  title: c.title,
                  subtitle: extras.tracks[c.id]!.summary.trim().isEmpty
                      ? '（概要为空）${extras.tracks[c.id]!.characters.isEmpty ? '' : ' · 角色 ${extras.tracks[c.id]!.characters.length} 个'}'
                      : _clip(extras.tracks[c.id]!.summary, 46),
                  onTap: () => _open(TrackEditPage(bookId: widget.bookId, chapterId: c.id)),
                ),
          ],
        ),

        // 审稿记录
        _folder(
          icon: Icons.rate_review_outlined,
          title: '审稿记录',
          hint: 'AI 审稿给出的总体评价、问题清单和改动说明；点开可改可删',
          count: extras.reviews.length,
          children: [
            for (final c in chapters)
              if (extras.reviews[c.id] != null)
                _item(
                  icon: Icons.fact_check_outlined,
                  title: c.title,
                  subtitle: [
                    '${extras.reviews[c.id]!.issues.length} 条意见',
                    if (extras.reviews[c.id]!.overall.trim().isNotEmpty)
                      _clip(extras.reviews[c.id]!.overall, 30),
                  ].join(' · '),
                  onTap: () => _open(ReviewEditPage(bookId: widget.bookId, chapterId: c.id)),
                ),
          ],
        ),

        // 分章细纲
        _folder(
          icon: Icons.account_tree_outlined,
          title: '细纲与大纲',
          hint: 'AI 生成的分章细纲（核心事件、情绪、钩子、爽点、情节走向）；点开可改，也能新建',
          count: extras.outline.length,
          onAdd: () => _open(OutlineEditPage(
            bookId: widget.bookId,
            volumes: book.volumes,
            defaultCategory: 'book',
            groupSize: prefsGroup,
          )),
          addLabel: '新建细纲',
          children: [
            for (final o in extras.outline)
              _item(
                icon: Icons.subdirectory_arrow_right,
                title: o.title,
                subtitle: [
                  o.chapterId == null || o.chapterId!.isEmpty
                      ? '未关联章节'
                      : _chapterName(chapters, o.chapterId!),
                  if (missingOutlineFields(o).isNotEmpty) '缺 ${missingOutlineFields(o).join('、')}',
                ].join(' · '),
                onTap: () => _open(OutlineEditPage(
                  bookId: widget.bookId,
                  volumes: book.volumes,
                  item: o,
                  defaultCategory: o.category,
                  groupSize: prefsGroup,
                )),
                onCopy: () => _copyOutline(o),
              ),
          ],
        ),

        // 人物卡
        _folder(
          icon: Icons.people_outline,
          title: '人物卡',
          hint: 'AI 生成的人物卡与分章状态；点开修改资料、绑定章节和标记样式',
          count: extras.characters.length,
          onAdd: () => _open(CharacterEditPage(bookId: widget.bookId)),
          addLabel: '新建人物',
          children: [
            for (final c in extras.characters)
              _item(
                icon: Icons.person_outline,
                title: c.name.trim().isEmpty ? '（未命名）' : c.name,
                subtitle: [
                  if (c.role.trim().isNotEmpty) c.role.trim(),
                  if (c.gender.trim().isNotEmpty) c.gender.trim(),
                  if (c.personality.trim().isNotEmpty) _clip(c.personality, 20),
                  if (c.stages.isNotEmpty) '分章状态 ${c.stages.length} 个',
                ].join(' · '),
                onTap: () => _open(CharacterEditPage(bookId: widget.bookId, card: c)),
                onCopy: () => _copyCharacter(c),
              ),
          ],
        ),

        // 设定条目
        _folder(
          icon: Icons.public_outlined,
          title: '设定条目',
          hint: 'AI 生成的地点 / 势力 / 物品 / 功法 / 规则；点开修改分类、正文和绑定章节',
          count: extras.world.length,
          onAdd: () => _open(WorldEditPage(
            bookId: widget.bookId,
            categories: const ['地点', '势力', '物品', '功法', '设定', '其他'],
            defaultCategory: '设定',
          )),
          addLabel: '新建设定',
          children: [
            for (final w in extras.world)
              _item(
                icon: Icons.category_outlined,
                title: w.title.trim().isEmpty ? '（未命名）' : w.title,
                subtitle: [
                  w.category.trim().isEmpty ? '设定' : w.category.trim(),
                  if (w.content.trim().isNotEmpty) _clip(w.content, 34),
                ].join(' · '),
                onTap: () => _open(WorldEditPage(
                  bookId: widget.bookId,
                  categories: const ['地点', '势力', '物品', '功法', '设定', '其他'],
                  defaultCategory:
                      const ['地点', '势力', '物品', '功法', '设定', '其他'].contains(w.category)
                          ? w.category
                          : '设定',
                  entry: w,
                )),
                onCopy: () => _copyWorld(w),
              ),
          ],
        ),

        // 伏笔清单
        _folder(
          icon: Icons.flag_outlined,
          title: '伏笔清单',
          hint: '自己的伏笔也可以在这里记；AI 返回的伏笔（状态 / 重要度 / 计划回收章）也都能改',
          count: extras.foreshadows.length,
          onAdd: () => _open(ForeshadowEditPage(bookId: widget.bookId)),
          addLabel: '新增伏笔',
          children: [
            for (final f in extras.foreshadows)
              _item(
                icon: Icons.outlined_flag,
                title: f.title.trim().isEmpty ? '（未命名伏笔）' : f.title,
                subtitle: [
                  f.resolved ? '已回收' : '未回收',
                  '重要度 ${f.importance.trim().isEmpty ? '中' : f.importance.trim()}',
                  if (f.plannedChapter != null) '计划第${f.plannedChapter}章回收',
                  if (f.note.trim().isNotEmpty) _clip(f.note, 26),
                ].join(' · '),
                onTap: () => _open(ForeshadowEditPage(
                  bookId: widget.bookId,
                  foreshadowId: f.id,
                )),
                onCopy: () => _copyForeshadow(f),
              ),
          ],
        ),

        // 双时间线
        _folder(
          icon: Icons.route_outlined,
          title: '双时间线',
          hint: 'AI 返回的「作者真相 / 读者已知」时间线条目；点开可改可删',
          count: extras.timeline.length,
          onAdd: () => _open(TimelineEditPage(bookId: widget.bookId)),
          addLabel: '新增时间线',
          children: [
            for (final t in extras.timeline)
              _item(
                icon: Icons.timeline,
                title: [
                  t.storyTime.trim().isEmpty ? '未标故事时间' : t.storyTime.trim(),
                  if (t.chapterId.isNotEmpty) _chapterName(chapters, t.chapterId),
                ].join(' · '),
                subtitle: [
                  if (t.authorTruth.trim().isNotEmpty) '作者真相：${_clip(t.authorTruth, 22)}',
                  if (t.readerKnown.trim().isNotEmpty) '读者已知：${_clip(t.readerKnown, 22)}',
                ].join('；'),
                onTap: () => _open(TimelineEditPage(bookId: widget.bookId, eventId: t.id)),
                onCopy: () => _copyTimeline(t),
              ),
          ],
        ),

        // 拆文报告
        _folder(
          icon: Icons.content_cut_outlined,
          title: '拆文报告',
          hint: 'AI 拆文返回的卖点、结构节拍、人物功能和技法；点开可逐项修改',
          count: extras.deconstructions.length,
          children: [
            for (final r in extras.deconstructions)
              _item(
                icon: Icons.article_outlined,
                title: r.title,
                subtitle: [
                  r.kind,
                  if (r.oneLine.trim().isNotEmpty) _clip(r.oneLine, 32),
                ].join(' · '),
                onTap: () => _open(DeconstructEditPage(
                  bookId: widget.bookId,
                  reportId: r.id,
                )),
                onCopy: () => _copyDeconstruct(r),
              ),
          ],
        ),
      ],
    );
  }
}

// ---------------- 章节追踪编辑 ----------------

class _TrackedCharDraft {
  final TextEditingController name;
  final TextEditingController location;
  final TextEditingController state;
  final TextEditingController goal;
  final TextEditingController abilities;
  final TextEditingController resources;
  final TextEditingController knowledge;
  final TextEditingController openThreads;

  _TrackedCharDraft(TrackedCharacter c)
      : name = TextEditingController(text: c.name),
        location = TextEditingController(text: c.location),
        state = TextEditingController(text: c.state),
        goal = TextEditingController(text: c.goal),
        abilities = TextEditingController(text: c.abilities.join('\n')),
        resources = TextEditingController(text: c.resources.join('\n')),
        knowledge = TextEditingController(text: c.knowledge.join('\n')),
        openThreads = TextEditingController(text: c.openThreads.join('\n'));

  List<TextEditingController> get all => [
        name,
        location,
        state,
        goal,
        abilities,
        resources,
        knowledge,
        openThreads,
      ];

  void dispose() {
    for (final c in all) {
      c.dispose();
    }
  }

  TrackedCharacter toModel() => TrackedCharacter(
        name: name.text.trim(),
        location: location.text.trim(),
        state: state.text.trim(),
        goal: goal.text.trim(),
        abilities: _splitLines(abilities.text),
        resources: _splitLines(resources.text),
        knowledge: _splitLines(knowledge.text),
        openThreads: _splitLines(openThreads.text),
      );
}

class TrackEditPage extends StatefulWidget {
  const TrackEditPage({super.key, required this.bookId, required this.chapterId});

  final String bookId;
  final String chapterId;

  @override
  State<TrackEditPage> createState() => _TrackEditPageState();
}

class _TrackEditPageState extends State<TrackEditPage> {
  AppState? _state;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  bool _inited = false;
  bool _dirty = false;
  bool _exists = false;

  final _summary = TextEditingController();
  final _hook = TextEditingController();
  final _time = TextEditingController();
  final _events = TextEditingController();
  final _commitments = TextEditingController();
  final _risks = TextEditingController();
  final List<_TrackedCharDraft> _chars = [];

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
    final chapters = _vaultChapters(book);
    ChapterMeta? chapter;
    for (final c in chapters) {
      if (c.id == widget.chapterId) chapter = c;
    }
    final t = extras.tracks[widget.chapterId];
    setState(() {
      _state = state;
      _extras = extras;
      _chapter = chapter;
      if (!_inited) {
        _inited = true;
        _exists = t != null;
        if (t != null) {
          _summary.text = t.summary;
          _hook.text = t.hook;
          _time.text = t.storyTime;
          _events.text = t.events.join('\n');
          _commitments.text = t.nextCommitments.join('\n');
          _risks.text = t.continuityRisks.join('\n');
          _chars.addAll(t.characters.map((e) => _TrackedCharDraft(e)));
        }
      }
    });
  }

  @override
  void dispose() {
    for (final c in [_summary, _hook, _time, _events, _commitments, _risks]) {
      c.dispose();
    }
    for (final d in _chars) {
      d.dispose();
    }
    super.dispose();
  }

  void _touch() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.tracks[widget.chapterId] = ChapterTrack(
      summary: _summary.text.trim(),
      hook: _hook.text.trim(),
      storyTime: _time.text.trim(),
      events: _splitLines(_events.text),
      nextCommitments: _splitLines(_commitments.text),
      continuityRisks: _splitLines(_risks.text),
      characters: _chars
          .map((d) => d.toModel())
          .where((c) => c.name.isNotEmpty || c.state.isNotEmpty || c.location.isNotEmpty || c.goal.isNotEmpty)
          .toList(),
    );
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: '删除本章追踪记录？',
      message: '概要、角色状态、承诺和连续性风险都会删掉；已写正文不受影响。',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.tracks.remove(widget.chapterId);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Widget _charCard(_TrackedCharDraft d, int i) => _cardBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _vaultField(d.name, '姓名', onChanged: _touch)),
                IconButton(
                  tooltip: '删除这个角色状态',
                  onPressed: () {
                    setState(() {
                      final removed = _chars.removeAt(i);
                      removed.dispose();
                      _dirty = true;
                    });
                  },
                  icon: const Icon(Icons.close, size: 17, color: AppColors.inkSoft),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            _vaultField(d.location, '所在位置', onChanged: _touch),
            _vaultField(d.state, '状态 / 伤势 / 情绪 / 处境', minLines: 2, onChanged: _touch),
            _vaultField(d.goal, '眼下目标', onChanged: _touch),
            _vaultField(d.abilities, '能力 / 手段（每行一条）', minLines: 2, onChanged: _touch),
            _vaultField(d.resources, '资源 / 筹码（每行一条）', minLines: 2, onChanged: _touch),
            _vaultField(d.knowledge, '已知信息（每行一条）', minLines: 2, onChanged: _touch),
            _vaultField(d.openThreads, '未结线索（每行一条）', minLines: 2, onChanged: _touch),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!_inited) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('章节追踪')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return VaultEditorScaffold(
      title: '追踪 · ${_chapter?.title ?? '未知章节'}',
      dirty: _dirty,
      onSave: _save,
      children: [
        const Text(
          '这些是 AI 导回的本章追踪，全都可以改；清单类「每行一条」。保存后写章时会用改过的版本。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
        ),
        const SizedBox(height: 12),
        _vaultField(_summary, '本章概要', minLines: 2, onChanged: _touch),
        _vaultField(_hook, '章末钩子', minLines: 1, onChanged: _touch),
        _vaultField(_time, '故事时间（如：极寒第3天 夜）', onChanged: _touch),
        _vaultField(_events, '关键事件（每行一条）', minLines: 3, onChanged: _touch),
        _vaultField(_commitments, '下一章承诺 / 要推进的事（每行一条）', minLines: 2, onChanged: _touch),
        _vaultField(_risks, '连续性风险（每行一条）', minLines: 2, onChanged: _touch),
        _sectionHead('角色状态',
            trailing: _addButton('添加角色', () {
              setState(() {
                _chars.add(_TrackedCharDraft(TrackedCharacter(name: '')));
                _dirty = true;
              });
            })),
        if (_chars.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('还没有角色状态，点右上角「添加角色」',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
          )
        else
          for (var i = 0; i < _chars.length; i++) _charCard(_chars[i], i),
        if (_exists) _dangerButton('删除本章追踪记录', _delete),
      ],
    );
  }
}

// ---------------- 审稿记录编辑 ----------------

class _IssueDraft {
  String level;
  final TextEditingController type;
  final TextEditingController detail;

  _IssueDraft(ReviewIssue i)
      : level = const ['高', '中', '低'].contains(i.level.trim()) ? i.level.trim() : '中',
        type = TextEditingController(text: i.type),
        detail = TextEditingController(text: i.detail);

  _IssueDraft.empty()
      : level = '中',
        type = TextEditingController(),
        detail = TextEditingController();

  void dispose() {
    type.dispose();
    detail.dispose();
  }
}

class ReviewEditPage extends StatefulWidget {
  const ReviewEditPage({super.key, required this.bookId, required this.chapterId});

  final String bookId;
  final String chapterId;

  @override
  State<ReviewEditPage> createState() => _ReviewEditPageState();
}

class _ReviewEditPageState extends State<ReviewEditPage> {
  AppState? _state;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  bool _inited = false;
  bool _dirty = false;
  final _overall = TextEditingController();
  final _change = TextEditingController();
  final List<_IssueDraft> _issues = [];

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
    ChapterMeta? chapter;
    for (final c in _vaultChapters(book)) {
      if (c.id == widget.chapterId) chapter = c;
    }
    final r = extras.reviews[widget.chapterId];
    setState(() {
      _state = state;
      _extras = extras;
      _chapter = chapter;
      if (!_inited) {
        _inited = true;
        if (r != null) {
          _overall.text = r.overall;
          _change.text = r.changeSummary;
          _issues.addAll(r.issues.map((e) => _IssueDraft(e)));
        }
      }
    });
  }

  @override
  void dispose() {
    _overall.dispose();
    _change.dispose();
    for (final d in _issues) {
      d.dispose();
    }
    super.dispose();
  }

  void _touch() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final old = extras.reviews[widget.chapterId];
    extras.reviews[widget.chapterId] = ReviewRecord(
      overall: _overall.text.trim(),
      issues: _issues
          .map((d) => ReviewIssue(
                level: d.level,
                type: d.type.text.trim(),
                detail: d.detail.text.trim(),
              ))
          .where((i) => i.type.isNotEmpty || i.detail.isNotEmpty)
          .toList(),
      changeSummary: _change.text.trim(),
      updatedAt: (old?.updatedAt.trim().isNotEmpty ?? false)
          ? old!.updatedAt
          : DateTime.now().toIso8601String(),
    );
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: '删除本章审稿记录？',
      message: '只删审稿意见，正文不动。',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.reviews.remove(widget.chapterId);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Widget _issueCard(_IssueDraft d, int i) => _cardBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DropdownButton<String>(
                  value: d.level,
                  isDense: true,
                  style: const TextStyle(fontSize: 12.5, color: AppColors.ink),
                  items: const [
                    DropdownMenuItem(value: '高', child: Text('严重度：高')),
                    DropdownMenuItem(value: '中', child: Text('严重度：中')),
                    DropdownMenuItem(value: '低', child: Text('严重度：低')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        d.level = v;
                        _dirty = true;
                      });
                    }
                  },
                ),
                const Spacer(),
                IconButton(
                  tooltip: '删除这条意见',
                  onPressed: () {
                    setState(() {
                      final removed = _issues.removeAt(i);
                      removed.dispose();
                      _dirty = true;
                    });
                  },
                  icon: const Icon(Icons.close, size: 17, color: AppColors.inkSoft),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            _vaultField(d.type, '问题类型（如 OOC / 节奏 / 逻辑 / 伏笔 / 爽点 / 文笔）',
                onChanged: _touch),
            _vaultField(d.detail, '问题与具体位置', minLines: 2, onChanged: _touch),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!_inited) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('审稿记录')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final exists = _extras?.reviews.containsKey(widget.chapterId) ?? false;
    return VaultEditorScaffold(
      title: '审稿 · ${_chapter?.title ?? '未知章节'}',
      dirty: _dirty,
      onSave: _save,
      children: [
        const Text(
          'AI 审稿/改写返回的意见都可以改，也可以自己补几条。保存后记在本章审稿记录里。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
        ),
        const SizedBox(height: 12),
        _vaultField(_overall, '总体评价', minLines: 2, onChanged: _touch),
        _vaultField(_change, '主要改动 / 修改说明', minLines: 2, onChanged: _touch),
        _sectionHead('问题清单',
            trailing: _addButton('添加意见', () {
              setState(() {
                _issues.add(_IssueDraft.empty());
                _dirty = true;
              });
            })),
        if (_issues.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('还没有审稿意见',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
          )
        else
          for (var i = 0; i < _issues.length; i++) _issueCard(_issues[i], i),
        if (exists) _dangerButton('删除本章审稿记录', _delete),
      ],
    );
  }
}

// ---------------- 伏笔编辑 ----------------

class ForeshadowEditPage extends StatefulWidget {
  const ForeshadowEditPage({super.key, required this.bookId, this.foreshadowId});

  final String bookId;
  final String? foreshadowId;

  @override
  State<ForeshadowEditPage> createState() => _ForeshadowEditPageState();
}

class _ForeshadowEditPageState extends State<ForeshadowEditPage> {
  AppState? _state;
  BookExtras? _extras;
  List<ChapterMeta> _chapters = const [];
  bool _inited = false;
  bool _dirty = false;
  bool _exists = false;

  final _title = TextEditingController();
  final _note = TextEditingController();
  final _planned = TextEditingController();
  String _status = 'planted';
  String _importance = '中';
  String _plantedChapterId = '';
  String _resolvedChapterId = '';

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
    ForeshadowTrack? f;
    if (widget.foreshadowId != null) {
      for (final e in extras.foreshadows) {
        if (e.id == widget.foreshadowId) f = e;
      }
    }
    setState(() {
      _state = state;
      _extras = extras;
      _chapters = _vaultChapters(book);
      if (!_inited) {
        _inited = true;
        if (f != null) {
          _exists = true;
          _title.text = f.title;
          _note.text = f.note;
          _planned.text = f.plannedChapter == null ? '' : '${f.plannedChapter}';
          _status = f.resolved ? 'resolved' : 'planted';
          _importance = const ['高', '中', '低'].contains(f.importance.trim())
              ? f.importance.trim()
              : '中';
          _plantedChapterId = f.plantedChapterId;
          _resolvedChapterId = f.resolvedChapterId;
        }
      }
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _planned.dispose();
    super.dispose();
  }

  void _touch() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      toast(context, '伏笔名称不能为空');
      return;
    }
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final planned = int.tryParse(_planned.text.trim());
    final resolved = _status == 'resolved';
    final existing = widget.foreshadowId == null
        ? null
        : extras.foreshadows.where((e) => e.id == widget.foreshadowId).firstOrNull;
    if (existing == null) {
      extras.foreshadows.add(ForeshadowTrack(
        id: 'F${DateTime.now().microsecondsSinceEpoch}',
        title: title,
        status: _status,
        note: _note.text.trim(),
        importance: _importance,
        plannedChapter: planned,
        plantedChapterId: _plantedChapterId,
        resolvedChapterId: resolved ? _resolvedChapterId : '',
      ));
    } else {
      existing
        ..title = title
        ..status = _status
        ..note = _note.text.trim()
        ..importance = _importance
        ..plannedChapter = planned
        ..plantedChapterId = _plantedChapterId
        ..resolvedChapterId = resolved ? _resolvedChapterId : '';
    }
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: '删除这条伏笔？',
      message: '删除后写章时不会再提示 AI 这条伏笔。',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.foreshadows.removeWhere((e) => e.id == widget.foreshadowId);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_inited) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('伏笔')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return VaultEditorScaffold(
      title: _exists ? '编辑伏笔' : '新增伏笔',
      dirty: _dirty,
      onSave: _save,
      children: [
        const Text(
          '伏笔自己定：这里可以维护全书伏笔清单；写章时未回收的伏笔会自动带给 AI。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
        ),
        const SizedBox(height: 12),
        _vaultField(_title, '伏笔名称', onChanged: _touch),
        const SizedBox(height: 4),
        const Text('状态', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'planted', label: Text('未回收', style: TextStyle(fontSize: 12))),
            ButtonSegment(value: 'resolved', label: Text('已回收', style: TextStyle(fontSize: 12))),
          ],
          selected: {_status},
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onSelectionChanged: (v) {
            setState(() {
              _status = v.first;
              _dirty = true;
            });
          },
        ),
        const SizedBox(height: 12),
        const Text('重要度', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: '高', label: Text('高', style: TextStyle(fontSize: 12))),
            ButtonSegment(value: '中', label: Text('中', style: TextStyle(fontSize: 12))),
            ButtonSegment(value: '低', label: Text('低', style: TextStyle(fontSize: 12))),
          ],
          selected: {_importance},
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onSelectionChanged: (v) {
            setState(() {
              _importance = v.first;
              _dirty = true;
            });
          },
        ),
        const SizedBox(height: 12),
        _vaultField(_planned, '计划第几章回收（可空，全书章号）',
            keyboardType: TextInputType.number, onChanged: _touch),
        _chapterDropdown(
          context,
          '埋下章节（可空）',
          _plantedChapterId,
          _chapters,
          (v) {
            setState(() {
              _plantedChapterId = v;
              _dirty = true;
            });
          },
        ),
        if (_status == 'resolved')
          _chapterDropdown(
            context,
            '回收章节（可空）',
            _resolvedChapterId,
            _chapters,
            (v) {
              setState(() {
                _resolvedChapterId = v;
                _dirty = true;
              });
            },
          ),
        _vaultField(_note, '说明（埋了什么 / 怎么回收的提示）', minLines: 3, onChanged: _touch),
        if (_exists) _dangerButton('删除这条伏笔', _delete),
      ],
    );
  }
}

// ---------------- 时间线编辑 ----------------

class TimelineEditPage extends StatefulWidget {
  const TimelineEditPage({super.key, required this.bookId, this.eventId});

  final String bookId;
  final String? eventId;

  @override
  State<TimelineEditPage> createState() => _TimelineEditPageState();
}

class _TimelineEditPageState extends State<TimelineEditPage> {
  AppState? _state;
  BookExtras? _extras;
  List<ChapterMeta> _chapters = const [];
  bool _inited = false;
  bool _dirty = false;
  bool _exists = false;

  final _time = TextEditingController();
  final _truth = TextEditingController();
  final _known = TextEditingController();
  String _chapterId = '';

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
    TimelineEvent? t;
    if (widget.eventId != null) {
      for (final e in extras.timeline) {
        if (e.id == widget.eventId) t = e;
      }
    }
    setState(() {
      _state = state;
      _extras = extras;
      _chapters = _vaultChapters(book);
      if (!_inited) {
        _inited = true;
        if (t != null) {
          _exists = true;
          _time.text = t.storyTime;
          _truth.text = t.authorTruth;
          _known.text = t.readerKnown;
          _chapterId = t.chapterId;
        }
      }
    });
  }

  @override
  void dispose() {
    _time.dispose();
    _truth.dispose();
    _known.dispose();
    super.dispose();
  }

  void _touch() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    final time = _time.text.trim();
    final truth = _truth.text.trim();
    final known = _known.text.trim();
    if (time.isEmpty && truth.isEmpty && known.isEmpty) {
      toast(context, '故事时间 / 作者真相 / 读者已知至少填一项');
      return;
    }
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    final existing = widget.eventId == null
        ? null
        : extras.timeline.where((e) => e.id == widget.eventId).firstOrNull;
    if (existing == null) {
      extras.timeline.add(TimelineEvent(
        id: 'T${DateTime.now().microsecondsSinceEpoch}',
        chapterId: _chapterId,
        storyTime: time,
        authorTruth: truth,
        readerKnown: known,
      ));
    } else {
      existing
        ..chapterId = _chapterId
        ..storyTime = time
        ..authorTruth = truth
        ..readerKnown = known;
    }
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: '删除这条时间线？',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.timeline.removeWhere((e) => e.id == widget.eventId);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_inited) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('时间线')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    return VaultEditorScaffold(
      title: _exists ? '编辑时间线' : '新增时间线',
      dirty: _dirty,
      onSave: _save,
      children: [
        const Text(
          '双时间线：同一时刻「作者知道的真相」和「读者当前知道多少」分开记，写章时会带给 AI。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
        ),
        const SizedBox(height: 12),
        _vaultField(_time, '故事时间（如：极寒第3天 夜）', onChanged: _touch),
        _chapterDropdown(context, '关联章节（可空）', _chapterId, _chapters, (v) {
          setState(() {
            _chapterId = v;
            _dirty = true;
          });
        }),
        _vaultField(_truth, '作者真相（作者知道、读者还不知道的）', minLines: 3, onChanged: _touch),
        _vaultField(_known, '读者已知（读者当前知道到什么程度）', minLines: 3, onChanged: _touch),
        if (_exists) _dangerButton('删除这条时间线', _delete),
      ],
    );
  }
}

// ---------------- 拆文报告编辑 ----------------

class DeconstructEditPage extends StatefulWidget {
  const DeconstructEditPage({super.key, required this.bookId, required this.reportId});

  final String bookId;
  final String reportId;

  @override
  State<DeconstructEditPage> createState() => _DeconstructEditPageState();
}

class _DeconstructEditPageState extends State<DeconstructEditPage> {
  AppState? _state;
  BookExtras? _extras;
  DeconstructReport? _report;
  bool _inited = false;
  bool _dirty = false;

  final _title = TextEditingController();
  final _oneLine = TextEditingController();
  final _opening = TextEditingController();
  final _sellingPoints = TextEditingController();
  final _structure = TextEditingController();
  final _characters = TextEditingController();
  final _highlights = TextEditingController();
  final _techniques = TextEditingController();
  final _lessons = TextEditingController();

  List<TextEditingController> get _all => [
        _title,
        _oneLine,
        _opening,
        _sellingPoints,
        _structure,
        _characters,
        _highlights,
        _techniques,
        _lessons,
      ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    DeconstructReport? r;
    for (final e in extras.deconstructions) {
      if (e.id == widget.reportId) r = e;
    }
    if (!mounted) return;
    setState(() {
      _state = state;
      _extras = extras;
      _report = r;
      if (!_inited && r != null) {
        _inited = true;
        _title.text = r.title;
        _oneLine.text = r.oneLine;
        _opening.text = r.opening;
        _sellingPoints.text = r.sellingPoints.join('\n');
        _structure.text = r.structure.join('\n');
        _characters.text = r.characters.join('\n');
        _highlights.text = r.highlights.join('\n');
        _techniques.text = r.techniques.join('\n');
        _lessons.text = r.lessons.join('\n');
      } else if (!_inited) {
        _inited = true;
      }
    });
  }

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _touch() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    final report = _report;
    final state = _state;
    if (report == null || state == null) return;
    final title = _title.text.trim();
    report
      ..title = title.isEmpty ? '拆文报告' : title
      ..oneLine = _oneLine.text.trim()
      ..opening = _opening.text.trim()
      ..sellingPoints = _splitLines(_sellingPoints.text)
      ..structure = _splitLines(_structure.text)
      ..characters = _splitLines(_characters.text)
      ..highlights = _splitLines(_highlights.text)
      ..techniques = _splitLines(_techniques.text)
      ..lessons = _splitLines(_lessons.text);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: '删除这份拆文报告？',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    final state = _state;
    if (extras == null || state == null) return;
    extras.deconstructions.removeWhere((e) => e.id == widget.reportId);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_inited) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('拆文报告')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final report = _report;
    if (report == null) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: const Text('拆文报告')),
        body: const Center(
          child: Text('这份拆文报告已经不存在了', style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
        ),
      );
    }
    return VaultEditorScaffold(
      title: '拆文 · ${report.title}',
      dirty: _dirty,
      onSave: _save,
      children: [
        Text(
          '${report.kind}拆文${report.sourceTitle.trim().isEmpty ? '' : ' · 来源：${report.sourceTitle.trim()}'}；列表类字段「每行一条」。',
          style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
        ),
        const SizedBox(height: 12),
        _vaultField(_title, '标题', onChanged: _touch),
        _vaultField(_oneLine, '一句话卖点', minLines: 2, onChanged: _touch),
        _vaultField(_opening, '开篇拆解（怎么抓人）', minLines: 3, onChanged: _touch),
        _vaultField(_sellingPoints, '核心卖点（每行一条）', minLines: 3, onChanged: _touch),
        _vaultField(_structure, '结构节拍（每行一段）', minLines: 4, onChanged: _touch),
        _vaultField(_characters, '人物功能（每行一个）', minLines: 3, onChanged: _touch),
        _vaultField(_highlights, '爽点 / 情绪点（每行一条）', minLines: 3, onChanged: _touch),
        _vaultField(_techniques, '可复用技法（每行一条）', minLines: 3, onChanged: _touch),
        _vaultField(_lessons, '启示与注意事项（每行一条）', minLines: 3, onChanged: _touch),
        _dangerButton('删除这份拆文报告', _delete),
      ],
    );
  }
}
