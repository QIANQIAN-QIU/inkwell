import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';

/// 三个页签共用的骨架：异步载入书内资料。
mixin _ExtrasMixin<T extends StatefulWidget> on State<T> {
  BookExtras? extras;
  bool loading = true;

  String get bookId;

  Future<void> loadExtras() async {
    final state = AppScope.read(context);
    final e = await state.extras(bookId);
    if (!mounted) return;
    setState(() {
      extras = e;
      loading = false;
    });
  }

  Future<void> persist() async {
    await AppScope.read(context).saveExtras(bookId);
  }
}

// ---------------- 大纲 ----------------

class OutlineTab extends StatefulWidget {
  const OutlineTab({super.key, required this.book});
  final Book book;

  @override
  State<OutlineTab> createState() => _OutlineTabState();
}

class _OutlineTabState extends State<OutlineTab> with _ExtrasMixin<OutlineTab> {
  String _category = 'book';

  static const _cats = [
    ('book', '本书大纲'),
    ('plot', '情节大纲'),
    ('character', '人物设置'),
  ];

  @override
  String get bookId => widget.book.id;

  @override
  void initState() {
    super.initState();
    loadExtras();
  }

  List<OutlineItem> get _all => extras!.outline;

  /// 按父子关系排出「先父后子」的顺序，并带上缩进层级。
  List<(OutlineItem, int)> _ordered() {
    final out = <(OutlineItem, int)>[];
    final children = <String?, List<OutlineItem>>{};
    for (final it in _all.where((e) => e.category == _category)) {
      children.putIfAbsent(it.parentId, () => []).add(it);
    }
    void walk(String? parent, int depth) {
      for (final it in children[parent] ?? const <OutlineItem>[]) {
        out.add((it, depth));
        walk(it.id, depth + 1);
      }
    }

    walk(null, 0);
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    final ordered = _ordered();
    final total = _all.where((e) => e.category == _category).length;
    final done = _all.where((e) => e.category == _category && e.done).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(
            children: [
              ..._cats.map((c) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(c.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: _category == c.$1,
                      showCheckmark: false,
                      selectedColor: AppColors.accent,
                      labelStyle: TextStyle(
                          color: _category == c.$1 ? Colors.white : AppColors.inkSoft),
                      onSelected: (_) => setState(() => _category = c.$1),
                    ),
                  )),
              const Spacer(),
              if (total > 0)
                Text('$done/$total',
                    style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
            ],
          ),
        ),
        Expanded(
          child: ordered.isEmpty
              ? EmptyState(
                  icon: Icons.account_tree_outlined,
                  title: '${_cats.firstWhere((e) => e.$1 == _category).$2}还是空的',
                  description: _category == 'plot'
                      ? '把主线拆成几个节点，写的时候就不容易跑偏；节点还能再挂子节点。'
                      : '先把想到的写下来，之后可以再拆细。',
                  action: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_category == 'plot')
                        OutlinedButton.icon(
                          onPressed: _applyTemplate,
                          icon: const Icon(Icons.auto_awesome, size: 16),
                          label: const Text('套用四段式'),
                        ),
                      if (_category == 'plot') const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () => _edit(context, null, null),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('添加节点'),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 90),
                  itemCount: ordered.length + 1,
                  itemBuilder: (context, i) {
                    if (i == ordered.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: OutlinedButton.icon(
                          onPressed: () => _edit(context, null, null),
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('添加节点'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.accent,
                            side: const BorderSide(color: AppColors.line),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      );
                    }
                    final (item, depth) = ordered[i];
                    return _tile(item, depth);
                  },
                ),
        ),
      ],
    );
  }

  Widget _tile(OutlineItem item, int depth) {
    final hasChild = _all.any((e) => e.parentId == item.id);
    return Container(
      margin: EdgeInsets.only(left: depth * 18.0, bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: depth == 0 ? AppColors.line : AppColors.accent.withValues(alpha: 0.22),
          width: 0.7,
        ),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.only(left: 6, right: 2),
        leading: GestureDetector(
          onTap: () async {
            item.done = !item.done;
            setState(() {});
            await persist();
          },
          child: Icon(
            item.done ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 19,
            color: item.done ? AppColors.ok : AppColors.inkSoft,
          ),
        ),
        title: Row(
          children: [
            if (depth > 0) ...[
              Icon(Icons.subdirectory_arrow_right, size: 13, color: AppColors.inkSoft),
              const SizedBox(width: 2),
            ],
            Expanded(
              child: Text(
                item.title,
                style: TextStyle(
                  fontSize: depth == 0 ? 13.5 : 12.5,
                  fontWeight: depth == 0 ? FontWeight.w600 : FontWeight.w500,
                  decoration: item.done ? TextDecoration.lineThrough : null,
                  color: item.done ? AppColors.inkSoft : AppColors.ink,
                ),
              ),
            ),
            if (hasChild)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const Text('含子节点',
                    style: TextStyle(fontSize: 9, color: AppColors.accent, height: 1.5)),
              ),
          ],
        ),
        subtitle: item.content.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(item.content,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.inkSoft)),
              ),
        trailing: IconButton(
          icon: const Icon(Icons.more_vert, size: 17),
          onPressed: () => _menu(context, item),
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }

  void _menu(BuildContext context, OutlineItem item) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑'),
              onTap: () {
                Navigator.pop(ctx);
                _edit(context, item, null);
              },
            ),
            ListTile(
              leading: const Icon(Icons.subdirectory_arrow_right),
              title: const Text('添加子节点'),
              onTap: () {
                Navigator.pop(ctx);
                _edit(context, null, item);
              },
            ),
            ListTile(
              leading: const Icon(Icons.arrow_upward),
              title: const Text('上移'),
              onTap: () {
                Navigator.pop(ctx);
                final siblings = _all.where((e) => e.parentId == item.parentId).toList();
                final i = siblings.indexOf(item);
                if (i > 0) {
                  final a = _all.indexOf(siblings[i - 1]);
                  final b = _all.indexOf(item);
                  _all.removeAt(b);
                  _all.insert(a, item);
                  setState(() {});
                  persist();
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('删除', style: TextStyle(color: AppColors.danger)),
              subtitle: _all.any((e) => e.parentId == item.id)
                  ? const Text('子节点会一起删除', style: TextStyle(fontSize: 10.5))
                  : null,
              onTap: () async {
                Navigator.pop(ctx);
                final ids = <String>{item.id};
                var changed = true;
                while (changed) {
                  changed = false;
                  for (final e in _all) {
                    if (e.parentId != null && ids.contains(e.parentId) && !ids.contains(e.id)) {
                      ids.add(e.id);
                      changed = true;
                    }
                  }
                }
                _all.removeWhere((e) => ids.contains(e.id));
                setState(() {});
                await persist();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyTemplate() async {
    final nodes = [
      ('开篇', '主角的日常与缺口，抛出一个必须解决的问题'),
      ('发展', '第一次尝试失败，代价升级，结识关键同伴'),
      ('高潮', '与对手正面交锋，底牌尽出，付出最重的代价'),
      ('结局', '问题解决，但留下一个新的缺口（可接下一卷）'),
    ];
    for (var i = 0; i < nodes.length; i++) {
      _all.add(OutlineItem(
        id: '${DateTime.now().microsecondsSinceEpoch}-$i',
        title: nodes[i].$1,
        content: nodes[i].$2,
        category: 'plot',
      ));
    }
    setState(() {});
    await persist();
    if (mounted) toast(context, '已生成四段式大纲');
  }

  Future<void> _edit(BuildContext context, OutlineItem? item, OutlineItem? parent) async {
    final title = TextEditingController(text: item?.title ?? '');
    final content = TextEditingController(text: item?.content ?? '');
    var category = item?.category ?? parent?.category ?? _category;
    var chapterId = item?.chapterId;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(item == null ? (parent == null ? '新增节点' : '添加子节点') : '编辑节点'),
          content: SizedBox(
            width: 470,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (parent != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text('挂在「${parent.title}」下面',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                    ),
                  if (item == null && parent == null)
                    Wrap(
                      spacing: 6,
                      children: _cats
                          .map((c) => ChoiceChip(
                                label: Text(c.$2, style: const TextStyle(fontSize: 11)),
                                selected: category == c.$1,
                                showCheckmark: false,
                                selectedColor: AppColors.accent,
                                labelStyle: TextStyle(
                                    color: category == c.$1 ? Colors.white : AppColors.inkSoft),
                                onSelected: (_) => setLocal(() => category = c.$1),
                              ))
                          .toList(),
                    ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: title,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: '节点标题，如「卷一：初入山门」',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: content,
                    maxLines: 6,
                    minLines: 4,
                    decoration: const InputDecoration(
                      hintText: '这一段的冲突、伏笔、要达成的效果',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 12.5, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    initialValue: chapterId,
                    decoration: const InputDecoration(labelText: '关联章节（可选）', isDense: true),
                    style: const TextStyle(fontSize: 12, color: AppColors.ink),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('不关联')),
                      ...widget.book.volumes.expand((v) => v.chapters).map(
                            (c) => DropdownMenuItem<String?>(
                              value: c.id,
                              child: Text(c.title, style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                    ],
                    onChanged: (v) => setLocal(() => chapterId = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final t = title.text.trim();
                if (t.isEmpty) {
                  toast(ctx, '标题不能为空');
                  return;
                }
                if (item == null) {
                  _all.add(OutlineItem(
                    id: DateTime.now().microsecondsSinceEpoch.toString(),
                    title: t,
                    content: content.text.trim(),
                    category: parent?.category ?? category,
                    parentId: parent?.id,
                    chapterId: chapterId,
                  ));
                } else {
                  item
                    ..title = t
                    ..content = content.text.trim()
                    ..category = category
                    ..chapterId = chapterId;
                }
                Navigator.pop(ctx);
                setState(() {});
                await persist();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- 人物 ----------------

class CharactersTab extends StatefulWidget {
  const CharactersTab({super.key, required this.book});
  final Book book;

  @override
  State<CharactersTab> createState() => _CharactersTabState();
}

class _CharactersTabState extends State<CharactersTab> with _ExtrasMixin<CharactersTab> {
  @override
  String get bookId => widget.book.id;

  @override
  void initState() {
    super.initState();
    loadExtras();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    final list = extras!.characters;
    if (list.isEmpty) {
      return EmptyState(
        icon: Icons.people_outline,
        title: '还没有人物',
        description: '把主角、反派、关键配角记下来，写到后期不容易崩人设。',
        action: FilledButton.icon(
          onPressed: () => _edit(context, null),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('添加人物'),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      itemCount: list.length + 1,
      itemBuilder: (context, i) {
        if (i == list.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: OutlinedButton.icon(
              onPressed: () => _edit(context, null),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('添加人物'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.line),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          );
        }
        final c = list[i];
        return GestureDetector(
          onTap: () => _edit(context, c),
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
                          Text(c.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                          const SizedBox(width: 8),
                          TagDot(label: c.role),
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
                const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _edit(BuildContext context, CharacterCard? card) async {
    final name = TextEditingController(text: card?.name ?? '');
    final role = TextEditingController(text: card?.role ?? '配角');
    final age = TextEditingController(text: card?.age ?? '');
    final appearance = TextEditingController(text: card?.appearance ?? '');
    final personality = TextEditingController(text: card?.personality ?? '');
    final specialty = TextEditingController(text: card?.specialty ?? '');
    final mark = TextEditingController(text: card?.mark ?? '');
    final background = TextEditingController(text: card?.background ?? '');
    final relations = TextEditingController(text: card?.relations ?? '');
    final notes = TextEditingController(text: card?.notes ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(card == null ? '新增人物' : '编辑人物'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Expanded(flex: 3, child: TextField(controller: name, decoration: const InputDecoration(labelText: '姓名'))),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: TextField(controller: role, decoration: const InputDecoration(labelText: '定位（主角/反派）'))),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: TextField(controller: age, decoration: const InputDecoration(labelText: '年龄'))),
                ]),
                const SizedBox(height: 10),
                TextField(controller: appearance, maxLines: 2, decoration: const InputDecoration(labelText: '外貌')),
                const SizedBox(height: 10),
                TextField(controller: personality, maxLines: 2, decoration: const InputDecoration(labelText: '性格')),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(controller: specialty, decoration: const InputDecoration(labelText: '特长 / 本事'))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: mark, decoration: const InputDecoration(labelText: '标志（口癖/习惯/物件）'))),
                ]),
                const SizedBox(height: 10),
                TextField(controller: background, maxLines: 3, decoration: const InputDecoration(labelText: '背景 / 经历')),
                const SizedBox(height: 10),
                TextField(controller: relations, maxLines: 2, decoration: const InputDecoration(labelText: '人物关系')),
                const SizedBox(height: 10),
                TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: '备注 / 口癖 / 伏笔')),
              ],
            ),
          ),
        ),
        actions: [
          if (card != null)
            TextButton(
              onPressed: () async {
                extras!.characters.remove(card);
                Navigator.pop(ctx);
                setState(() {});
                await persist();
              },
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('删除'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final n = name.text.trim();
              if (n.isEmpty) return;
              if (card == null) {
                extras!.characters.add(CharacterCard(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  name: n,
                  role: role.text.trim(),
                  age: age.text.trim(),
                  appearance: appearance.text.trim(),
                  personality: personality.text.trim(),
                  specialty: specialty.text.trim(),
                  mark: mark.text.trim(),
                  background: background.text.trim(),
                  relations: relations.text.trim(),
                  notes: notes.text.trim(),
                ));
              } else {
                card
                  ..name = n
                  ..role = role.text.trim()
                  ..age = age.text.trim()
                  ..appearance = appearance.text.trim()
                  ..personality = personality.text.trim()
                  ..specialty = specialty.text.trim()
                  ..mark = mark.text.trim()
                  ..background = background.text.trim()
                  ..relations = relations.text.trim()
                  ..notes = notes.text.trim();
              }
              Navigator.pop(ctx);
              setState(() {});
              await persist();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

// ---------------- 设定 ----------------

class WorldTab extends StatefulWidget {
  const WorldTab({super.key, required this.book});
  final Book book;

  @override
  State<WorldTab> createState() => _WorldTabState();
}

class _WorldTabState extends State<WorldTab> with _ExtrasMixin<WorldTab> {
  String _category = '全部';
  static const _categories = ['全部', '地点', '势力', '物品', '功法', '设定', '其他'];

  @override
  String get bookId => widget.book.id;

  @override
  void initState() {
    super.initState();
    loadExtras();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    final all = extras!.world;
    final list = _category == '全部' ? all : all.where((e) => e.category == _category).toList();

    return Column(
      children: [
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            children: _categories
                .map((c) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(c),
                        selected: _category == c,
                        onSelected: (_) => setState(() => _category = c),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: _category == c ? Colors.white : AppColors.inkSoft,
                        ),
                        selectedColor: AppColors.accent,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                      ),
                    ))
                .toList(),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? EmptyState(
                  icon: Icons.public,
                  title: '设定库是空的',
                  description: '地点、门派、法宝、境界体系……随手记，写的时候能查。',
                  action: FilledButton.icon(
                    onPressed: () => _edit(context, null),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新增设定'),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 90),
                  itemCount: list.length + 1,
                  itemBuilder: (context, i) {
                    if (i == list.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: OutlinedButton.icon(
                          onPressed: () => _edit(context, null),
                          icon: const Icon(Icons.add, size: 17),
                          label: const Text('新增设定'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.accent,
                            side: const BorderSide(color: AppColors.line),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      );
                    }
                    final e = list[i];
                    return GestureDetector(
                      onTap: () => _edit(context, e),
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
                                TagDot(label: e.category),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(e.title,
                                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                ),
                                const Icon(Icons.chevron_right, size: 17, color: AppColors.inkSoft),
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
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, WorldEntry? entry) async {
    final title = TextEditingController(text: entry?.title ?? '');
    final content = TextEditingController(text: entry?.content ?? '');
    String category = entry?.category ?? (_category == '全部' ? '设定' : _category);
    if (!_categories.contains(category)) category = '其他';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(entry == null ? '新增设定' : '编辑设定'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    children: _categories
                        .where((c) => c != '全部')
                        .map((c) => ChoiceChip(
                              label: Text(c),
                              selected: category == c,
                              onSelected: (_) => setLocal(() => category = c),
                              labelStyle: TextStyle(
                                fontSize: 12,
                                color: category == c ? Colors.white : AppColors.inkSoft,
                              ),
                              selectedColor: AppColors.accent,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: title, decoration: const InputDecoration(hintText: '名称')),
                  const SizedBox(height: 10),
                  TextField(
                    controller: content,
                    maxLines: 7,
                    minLines: 5,
                    decoration: const InputDecoration(hintText: '描述、规则、来历、限制……'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (entry != null)
              TextButton(
                onPressed: () async {
                  extras!.world.remove(entry);
                  Navigator.pop(ctx);
                  setState(() {});
                  await persist();
                },
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                child: const Text('删除'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final t = title.text.trim();
                if (t.isEmpty) return;
                if (entry == null) {
                  extras!.world.add(WorldEntry(
                    id: DateTime.now().microsecondsSinceEpoch.toString(),
                    category: category,
                    title: t,
                    content: content.text.trim(),
                  ));
                } else {
                  entry
                    ..category = category
                    ..title = t
                    ..content = content.text.trim();
                }
                Navigator.pop(ctx);
                setState(() {});
                await persist();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- 灵感随笔 ----------------

class NotesTab extends StatefulWidget {
  const NotesTab({super.key, required this.book});

  final Book book;

  @override
  State<NotesTab> createState() => _NotesTabState();
}

class _NotesTabState extends State<NotesTab> with _ExtrasMixin<NotesTab> {
  String? _tag;

  @override
  String get bookId => widget.book.id;

  @override
  void initState() {
    super.initState();
    loadExtras();
  }

  List<String> get _allTags {
    final set = <String>{};
    for (final n in extras!.notes) {
      set.addAll(n.tags);
    }
    final list = set.toList()..sort();
    return list;
  }

  List<InspirationNote> get _visible {
    final all = extras!.notes.where((n) => _tag == null || n.tags.contains(_tag)).toList();
    all.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return all;
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    final notes = _visible;

    return Column(
      children: [
        if (_allTags.isNotEmpty || extras!.notes.isNotEmpty)
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              children: [
                _chip('全部', _tag == null, () => setState(() => _tag = null)),
                ..._allTags.map((t) => _chip(t, _tag == t, () => setState(() => _tag = t))),
              ],
            ),
          ),
        Expanded(
          child: notes.isEmpty
              ? EmptyState(
                  icon: Icons.lightbulb_outline,
                  title: extras!.notes.isEmpty ? '还没有随笔' : '这个标签下是空的',
                  description: extras!.notes.isEmpty
                      ? '灵感来了随手记一句。写作时可以边写边翻，不用切出正文。'
                      : '换个标签，或者给这条标签添一条新随笔。',
                  action: FilledButton.icon(
                    onPressed: () => _edit(context, null),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('记一条'),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 90),
                  itemCount: notes.length,
                  itemBuilder: (context, i) => _card(notes[i]),
                ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        showCheckmark: false,
        labelStyle: TextStyle(
          fontSize: 11.5,
          color: selected ? Colors.white : AppColors.inkSoft,
        ),
        selectedColor: AppColors.accent,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _card(InspirationNote n) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: n.pinned ? AppColors.accent.withValues(alpha: 0.45) : AppColors.line,
          width: 0.7,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _edit(context, n),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      n.title.isEmpty ? n.text : '${n.title}\n${n.text}',
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, height: 1.75),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, size: 17),
                    padding: EdgeInsets.zero,
                    onSelected: (v) async {
                      if (v == 'pin') {
                        n.pinned = !n.pinned;
                        setState(() {});
                        await persist();
                      } else if (v == 'copy') {
                        await Clipboard.setData(ClipboardData(text: n.text));
                        if (mounted) toast(context, '已复制');
                      } else if (v == 'delete') {
                        await _delete(n);
                      } else if (v == 'edit') {
                        await _edit(context, n);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('编辑')),
                      PopupMenuItem(value: 'pin', child: Text(n.pinned ? '取消置顶' : '置顶')),
                      const PopupMenuItem(value: 'copy', child: Text('复制')),
                      const PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (n.tags.isNotEmpty) ...[
                    Wrap(
                      spacing: 4,
                      children: n.tags
                          .take(3)
                          .map((t) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: AppColors.accentSoft,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                                child: Text(t,
                                    style: const TextStyle(
                                        fontSize: 9.5, color: AppColors.accent, height: 1.5)),
                              ))
                          .toList(),
                    ),
                    const SizedBox(width: 6),
                  ],
                  const Spacer(),
                  Text(_time(n.updatedAt),
                      style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, InspirationNote? note) async {
    final titleCtrl = TextEditingController(text: note?.title ?? '');
    final textCtrl = TextEditingController(text: note?.text ?? '');
    final tagCtrl = TextEditingController(text: note?.tags.join('、') ?? '');
    final extraTags = _allTags;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(note == null ? '记一条随笔' : '编辑随笔'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: titleCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '名称（可空）',
                  hintText: '例如：雪夜火光',
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: textCtrl,
                minLines: 4,
                maxLines: 9,
                decoration: const InputDecoration(
                  hintText: '一个画面、一句对话、一个还没想清楚的转折……',
                  border: OutlineInputBorder(),
                ),
                style: const TextStyle(fontSize: 13.5, height: 1.7),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tagCtrl,
                decoration: const InputDecoration(
                  labelText: '标签',
                  hintText: '用顿号或逗号分隔，例如：人物、伏笔',
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
              if (extraTags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: extraTags
                      .map((t) => ActionChip(
                            label: Text(t, style: const TextStyle(fontSize: 10.5)),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              final cur = tagCtrl.text.trim();
                              if (cur.isEmpty) {
                                tagCtrl.text = t;
                              } else if (!cur.contains(t)) {
                                tagCtrl.text = '$cur、$t';
                              }
                            },
                          ))
                      .toList(),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final text = textCtrl.text.trim();
    if (text.isEmpty) {
      toast(this.context, '内容不能为空');
      return;
    }
    final tags = tagCtrl.text
        .split(RegExp(r'[、,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    setState(() {
      if (note == null) {
        extras!.notes.add(InspirationNote(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          title: titleCtrl.text.trim(),
          text: text,
          tags: tags,
        ));
      } else {
        note
          ..title = titleCtrl.text.trim()
          ..text = text
          ..tags = tags
          ..updatedAt = DateTime.now();
      }
    });
    await persist();
  }

  Future<void> _delete(InspirationNote n) async {
    final ok = await confirm(
      context,
      title: '删除这条随笔？',
      message: n.preview,
      confirm: '删除',
      danger: true,
    );
    if (!ok) return;
    setState(() => extras!.notes.remove(n));
    await persist();
  }

  String _time(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    if (d.inDays < 30) return '${d.inDays} 天前';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}
