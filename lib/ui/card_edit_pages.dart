import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/quality_check.dart';
import '../core/chapter_binding.dart';
import '../models/models.dart';
import 'common.dart';

/// 分组选择：下拉选已有分组，或点「新建分组」手输一个名字。
/// value 为空表示「未分组」。
class GroupPickerField extends StatefulWidget {
  const GroupPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.groups,
    required this.onChanged,
    this.onEditGroup,
  });

  final String label;
  final String value;
  final List<String> groups;
  final ValueChanged<String> onChanged;

  /// 长按分组项时回调：newName 为 null 表示删除；返回 true 表示该组被删除。
  final Future<bool> Function(String oldName, String? newName)? onEditGroup;

  @override
  State<GroupPickerField> createState() => _GroupPickerFieldState();
}

class _GroupPickerFieldState extends State<GroupPickerField> {
  late List<String> _groups = [...widget.groups];

  @override
  void didUpdateWidget(covariant GroupPickerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groups != oldWidget.groups) _groups = [...widget.groups];
  }

  Future<void> _askNew() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建分组'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '分组名', isDense: true),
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
    if (name != null && name.isNotEmpty) {
      setState(() {
        if (!_groups.contains(name)) _groups.add(name);
      });
      widget.onChanged(name);
    }
  }

  /// 长按分组：弹出编辑界面（改名 / 删除），用图2那种对话框风格。
  Future<void> _editGroup(String oldName) async {
    if (oldName.isEmpty || widget.onEditGroup == null) return;
    final ctrl = TextEditingController(text: oldName);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑分组'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '分组名', isDense: true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'delete'),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('删除分组'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'delete') {
      final deleted = await widget.onEditGroup!(oldName, null);
      if (deleted && mounted) {
        setState(() => _groups.remove(oldName));
        if (widget.value == oldName) widget.onChanged('');
      }
      return;
    }
    if (action == 'save') {
      final name = ctrl.text.trim();
      if (name.isEmpty || name == oldName) return;
      final ok = await widget.onEditGroup!(oldName, name);
      if (ok && mounted) {
        final idx = _groups.indexOf(oldName);
        setState(() {
          if (idx >= 0) _groups[idx] = name;
        });
        if (widget.value == oldName) widget.onChanged(name);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final opts = <String>['', ..._groups];
    if (widget.value.isNotEmpty && !opts.contains(widget.value)) opts.add(widget.value);
    final current = widget.value.isEmpty ? '未分组' : widget.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        PopupMenuButton<String>(
          onSelected: (v) {
            if (v == '__new__') {
              _askNew();
            } else {
              widget.onChanged(v);
            }
          },
          itemBuilder: (ctx) => [
            for (final g in opts)
              PopupMenuItem<String>(
                value: g,
                height: 40,
                child: GestureDetector(
                  onLongPress: g.isEmpty ? null : () {
                    Navigator.pop(ctx);
                    _editGroup(g);
                  },
                  child: Row(
                    children: [
                      Icon(
                        g.isEmpty ? Icons.folder_special_outlined : Icons.folder_outlined,
                        size: 17,
                        color: AppColors.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(g.isEmpty ? '未分组' : g,
                            style: const TextStyle(fontSize: 13),
                            overflow: TextOverflow.ellipsis),
                      ),
                      if (widget.value == g)
                        const Icon(Icons.check, size: 16, color: AppColors.accent),
                    ],
                  ),
                ),
              ),
            const PopupMenuDivider(),
            const PopupMenuItem<String>(
              value: '__new__',
              height: 40,
              child: Row(
                children: [
                  Icon(Icons.create_new_folder_outlined,
                      size: 17, color: AppColors.inkSoft),
                  SizedBox(width: 10),
                  Text('新建分组', style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Icon(Icons.folder_outlined, size: 17, color: AppColors.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(current,
                      style: const TextStyle(fontSize: 13, color: AppColors.ink),
                      overflow: TextOverflow.ellipsis),
                ),
                const Icon(Icons.expand_more, size: 16, color: AppColors.inkSoft),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 在本书 extras 里改分组名 / 删分组。删分组时把该组条目归到未分组。
/// 返回 true 表示这个分组被删掉了。
Future<bool> editGroupInExtras(
  BuildContext context,
  String bookId,
  bool isCharacter,
  String oldName,
  String? newName,
) async {
  final state = AppScope.read(context);
  final extras = await state.extras(bookId);
  final groups = isCharacter ? extras.characterGroups : extras.worldGroups;
  if (newName == null) {
    groups.remove(oldName);
    if (isCharacter) {
      for (final c in extras.characters) {
        if (c.group == oldName) c.group = '';
      }
    } else {
      for (final w in extras.world) {
        if (w.group == oldName) w.group = '';
      }
    }
    await state.saveExtras(bookId);
    return true;
  }
  if (newName != oldName && groups.contains(newName)) {
    if (context.mounted) toast(context, '已经有同名分组了');
    return false;
  }
  final idx = groups.indexOf(oldName);
  if (idx >= 0) groups[idx] = newName;
  if (isCharacter) {
    for (final c in extras.characters) {
      if (c.group == oldName) c.group = newName;
    }
  } else {
    for (final w in extras.world) {
      if (w.group == oldName) w.group = newName;
    }
  }
  await state.saveExtras(bookId);
  return true;
}

/// 章节绑定输入卡片：起止两个输入框 + 加号，点「全章」可一键绑定全部章节。
class ChapterBindingField extends StatefulWidget {
  const ChapterBindingField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = '绑定章节',
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String label;

  @override
  State<ChapterBindingField> createState() => _ChapterBindingFieldState();
}

class _ChapterBindingFieldState extends State<ChapterBindingField> {
  final _start = TextEditingController();
  final _end = TextEditingController();
  final List<String> _tokens = [];
  bool _all = false;

  @override
  void initState() {
    super.initState();
    _parse(widget.value);
  }

  @override
  void didUpdateWidget(covariant ChapterBindingField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && widget.value != _emitValue()) {
      _parse(widget.value);
    }
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _parse(String raw) {
    _tokens.clear();
    final v = raw.trim();
    _all = v == '全章' || v == '全部' || v == '全书';
    if (!_all && v.isNotEmpty) {
      for (final part in v.replaceAll('，', ',').replaceAll('、', ',').split(',')) {
        if (part.trim().isNotEmpty) _tokens.add(part.trim());
      }
    }
  }

  String _emitValue() => _all ? '全章' : _tokens.join(',');

  void _emit() => widget.onChanged(_emitValue());

  String _label(String token) {
    if (token.contains('-')) {
      final seg = token.split('-');
      if (seg.length == 2) return '第${seg[0]}-${seg[1]}章';
    }
    return '第$token章';
  }

  void _add() {
    final start = int.tryParse(_start.text.trim());
    final endRaw = _end.text.trim();
    final end = endRaw.isEmpty ? start : int.tryParse(endRaw);
    if (start == null || start <= 0 || end == null || end <= 0) {
      toast(context, '请填写正整数章节号');
      return;
    }
    final lo = start <= end ? start : end;
    final hi = start <= end ? end : start;
    final token = lo == hi ? '$lo' : '$lo-$hi';
    setState(() {
      _all = false;
      if (!_tokens.contains(token)) _tokens.add(token);
      _start.clear();
      _end.clear();
    });
    _emit();
  }

  void _removeToken(String token) {
    setState(() => _tokens.remove(token));
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(widget.label,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
              const Spacer(),
              if (!_all && _tokens.isEmpty)
                const Text('未关联',
                    style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
              TextButton(
                onPressed: () {
                  setState(() {
                    if (_all) {
                      _all = false;
                    } else {
                      _all = true;
                      _tokens.clear();
                    }
                  });
                  _emit();
                },
                style: TextButton.styleFrom(
                  foregroundColor: _all ? Colors.white : AppColors.accent,
                  backgroundColor: _all ? AppColors.accent : AppColors.accentSoft,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('全章', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
          if (_all || _tokens.isNotEmpty) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (_all)
                  InputChip(
                    label: const Text('全部章节', style: TextStyle(fontSize: 11.5)),
                    onDeleted: () {
                      setState(() => _all = false);
                      _emit();
                    },
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                for (final t in _tokens)
                  InputChip(
                    label: Text(_label(t), style: const TextStyle(fontSize: 11.5)),
                    onDeleted: () => _removeToken(t),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
          ],
          if (!_all) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 64,
                  child: TextField(
                    controller: _start,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(hintText: '起', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Text('~', style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
                ),
                SizedBox(
                  width: 64,
                  child: TextField(
                    controller: _end,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(hintText: '止', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: '添加绑定',
                  onPressed: _add,
                  icon: const Icon(Icons.add_circle, size: 26, color: AppColors.accent),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Text('单章只填左边；没创建的章节号也能填',
                  style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft, height: 1.4)),
            ),
          ],
        ],
      ),
    );
  }
}

/// 正文标记样式：背景色 / 文字色 / 下划线。不设样式时维持默认虚线下划线。
class MarkStyleSection extends StatelessWidget {
  const MarkStyleSection({
    super.key,
    required this.bgColor,
    required this.textColor,
    required this.underline,
    required this.onBg,
    required this.onText,
    required this.onUnderline,
  });

  final int? bgColor;
  final int? textColor;
  final bool underline;
  final ValueChanged<int?> onBg;
  final ValueChanged<int?> onText;
  final ValueChanged<bool> onUnderline;

  static const _bgs = <int?>[
    null,
    0x33F59E0B,
    0x33EF4444,
    0x333B82F6,
    0x3310B981,
    0x338B5CF6,
  ];
  static const _texts = <int?>[
    null,
    0xFF8A6A3B,
    0xFFDC2626,
    0xFF2563EB,
    0xFF059669,
    0xFF9333EA,
  ];

  @override
  Widget build(BuildContext context) {
    Widget swatch(int? value, int? current, ValueChanged<int?> onTap, {required bool bg}) {
      final on = value == current;
      return InkWell(
        onTap: () => onTap(value),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: value == null ? AppColors.surface : Color(value),
            border: Border.all(
              color: on ? AppColors.accent : AppColors.line,
              width: on ? 2 : 0.8,
            ),
          ),
          child: on
              ? Icon(Icons.check, size: 16, color: bg ? AppColors.ink : Colors.white)
              : (value == null
                  ? Icon(Icons.block, size: 14, color: AppColors.inkSoft)
                  : null),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('正文标记样式',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        const Text('设置后在正文里出现这个名字时按此样式标记',
            style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
        const SizedBox(height: 10),
        const Text('背景色', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          children: [
            for (final c in _bgs) swatch(c, bgColor, onBg, bg: true),
          ],
        ),
        const SizedBox(height: 12),
        const Text('文字色', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          children: [
            for (final c in _texts) swatch(c, textColor, onText, bg: false),
          ],
        ),
        const SizedBox(height: 4),
        SwitchListTile.adaptive(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('下划线', style: TextStyle(fontSize: 13)),
          value: underline,
          activeThumbColor: AppColors.accent,
          onChanged: onUnderline,
        ),
      ],
    );
  }
}

/// 人物编辑：整页表单，不再用弹窗（弹窗在手机上显示不全）。
class CharacterEditPage extends StatefulWidget {
  const CharacterEditPage({
    super.key,
    required this.bookId,
    this.card,
    this.groups = const [],
    this.defaultGroup = '',
  });

  final String bookId;
  final CharacterCard? card;
  final List<String> groups;
  final String defaultGroup;

  @override
  State<CharacterEditPage> createState() => _CharacterEditPageState();
}

class _CharacterEditPageState extends State<CharacterEditPage> {
  static const _baseKeys = ['name', 'role', 'gender'];
  late final Map<String, TextEditingController> _c;
  late int? _bg;
  late int? _text;
  late bool _underline;
  late List<CharacterStage> _stages;
  late String _binding;
  late String _group;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    final card = widget.card;
    _c = {
      for (final k in _baseKeys)
        k: TextEditingController(text: _initial(card, k)),
    };
    _bg = card?.bgColor;
    _text = card?.textColor;
    _underline = card?.underline ?? false;
    _stages = [...?card?.stages];
    _binding = card?.chapterBinding ?? '';
    _group = card?.group ?? widget.defaultGroup;
    for (final c in _c.values) {
      c.addListener(_markDirty);
    }
  }

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _handleBack() async {
    if (!_dirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('有未保存的修改'),
        content: const Text('离开人物编辑前要保存吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, 1), child: const Text('不保存')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 2), child: const Text('保存并退出')),
        ],
      ),
    );
    if (choice == null || choice == 0 || !mounted) return;
    if (choice == 1) {
      _dirty = false;
      if (mounted) Navigator.of(context).pop();
      return;
    }
    await _save();
  }

  static String _initial(CharacterCard? c, String key) => switch (key) {
        'name' => c?.name ?? '',
        'role' => c?.role ?? '',
        'gender' => c?.gender ?? '',
        _ => '',
      };

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final name = _c['name']!.text.trim();
    if (name.isEmpty) {
      toast(context, '姓名不能为空');
      return;
    }
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    final values = _c.map((k, v) => MapEntry(k, v.text.trim()));
    final g = _group.trim();
    if (g.isNotEmpty && !extras.characterGroups.contains(g)) {
      extras.characterGroups.add(g);
    }
    final old = widget.card == null
        ? null
        : extras.characters.where((e) => e.id == widget.card!.id).firstOrNull;
    if (old == null) {
      extras.characters.add(CharacterCard(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        role: values['role'] ?? '',
        gender: values['gender'] ?? '',
        bgColor: _bg,
        textColor: _text,
        underline: _underline,
        stages: _stages,
        chapterBinding: _binding,
        group: _group.trim(),
      ));
    } else {
      old
        ..name = name
        ..role = values['role'] ?? ''
        ..gender = values['gender'] ?? ''
        ..bgColor = _bg
        ..textColor = _text
        ..underline = _underline
        ..stages = _stages
        ..chapterBinding = _binding
        ..group = _group.trim();
    }
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final card = widget.card;
    if (card == null) return;
    final ok = await confirm(context,
        title: '删除人物「${card.name}」？', confirm: '删除', danger: true);
    if (ok != true || !mounted) return;
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    extras.characters.removeWhere((e) => e.id == card.id);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.pop(context, true);
  }

  String _stageChapters(CharacterStage st) {
    final b = st.chapterBinding.trim();
    if (b.isNotEmpty) return b;
    // 旧数据只有 chapterId，转成第几章显示
    final id = st.chapterId;
    if (id.isEmpty) return '未绑定';
    final book = AppScope.of(context).bookById(widget.bookId);
    if (book == null) return '未绑定';
    final n = chapterNumber(book, id);
    return n > 0 ? '$n' : '未绑定';
  }

  Future<void> _editStage([int? index, CharacterStage? copyFrom]) async {
    final existing = index == null ? null : _stages[index];
    final source = copyFrom ?? existing;
    var binding = source == null ? '' : _stageChapters(source);
    if (binding == '未绑定') binding = '';
    final age = TextEditingController(text: source?.age ?? '');
    final appearance = TextEditingController(text: source?.appearance ?? '');
    final feature = TextEditingController(text: source?.feature ?? '');
    final specialty = TextEditingController(text: source?.specialty ?? '');
    final background = TextEditingController(text: source?.background ?? '');
    final relations = TextEditingController(text: source?.relations ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(copyFrom != null
              ? '复制分章状态'
              : (existing == null ? '添加分章状态' : '编辑分章状态')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('到某些章节时这个角色的状态会变；不设则沿用默认。',
                      style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                  const SizedBox(height: 8),
                  ChapterBindingField(
                    value: binding,
                    onChanged: (v) => setLocal(() => binding = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: age,
                    decoration: const InputDecoration(labelText: '年龄（这些章节）', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: appearance,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(
                      labelText: '外貌（这些章节）',
                      isDense: true,
                      alignLabelWithHint: true,
                    ),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: feature,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '性格（这些章节）', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: specialty,
                    decoration: const InputDecoration(labelText: '特长 / 本事（这些章节）', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: background,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '背景 / 处境（这些章节）', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: relations,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '人物关系（这些章节）', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (binding.trim().isEmpty) {
                  toast(ctx, '先设置绑定章节（可点全章）');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // 复制模式：章号必须与原条目不同，否则会变成"移动"而非"复制"
    if (copyFrom != null && _stages.any((s) => s.chapterBinding == binding)) {
      toast(context, '请把绑定章节改成别的章号，再保存副本');
      return;
    }
    setState(() {
      if (index != null) _stages.removeAt(index);
      _stages.removeWhere((s) => s.chapterBinding == binding);
      _dirty = true;
      _stages.add(CharacterStage(
        chapterBinding: binding,
        age: age.text.trim(),
        appearance: appearance.text.trim(),
        feature: feature.text.trim(),
        specialty: specialty.text.trim(),
        background: background.text.trim(),
        relations: relations.text.trim(),
      ));
    });
  }

  Widget _groupField() => GroupPickerField(
        label: '分组（文件夹）',
        value: _group,
        groups: widget.groups,
        onChanged: (v) => setState(() {
          _group = v;
          _dirty = true;
        }),
        onEditGroup: (old, next) =>
            editGroupInExtras(context, widget.bookId, true, old, next),
      );

  Widget _field(String key, String label) => TextField(
        controller: _c[key],
        decoration: InputDecoration(labelText: label, isDense: true),
        style: const TextStyle(fontSize: 13.5),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(widget.card == null ? '新增人物' : '编辑人物'),
        actions: [
          if (widget.card != null)
            TextButton(
              onPressed: _delete,
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('删除'),
            ),
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          _field('name', '姓名'),
          const SizedBox(height: 12),
          _groupField(),
          const SizedBox(height: 12),
          _field('role', '定位（主角/反派）'),
          const SizedBox(height: 12),
          _field('gender', '性别'),
          const SizedBox(height: 6),
          ChapterBindingField(
            value: _binding,
            onChanged: (v) => setState(() {
              _binding = v;
              _dirty = true;
            }),
          ),
          const SizedBox(height: 18),
          MarkStyleSection(
            bgColor: _bg,
            textColor: _text,
            underline: _underline,
            onBg: (v) => setState(() {
              _bg = v;
              _dirty = true;
            }),
            onText: (v) => setState(() {
              _text = v;
              _dirty = true;
            }),
            onUnderline: (v) => setState(() {
              _underline = v;
              _dirty = true;
            }),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Expanded(
                child: Text('分章状态',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              TextButton.icon(
                onPressed: () => _editStage(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('添加', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          const Text('按章节设置不同的性格、特长、背景、人物关系；不设则沿用默认。',
              style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
          const SizedBox(height: 8),
          if (_stages.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text('还没有分章状态',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            )
          else
            for (var i = 0; i < _stages.length; i++)
              Builder(builder: (context) {
                final st = _stages[i];
                final summary = [
                  if (st.feature.trim().isNotEmpty) '性格：${st.feature.trim()}',
                  if (st.specialty.trim().isNotEmpty) '特长：${st.specialty.trim()}',
                  if (st.background.trim().isNotEmpty) '背景：${st.background.trim()}',
                  if (st.relations.trim().isNotEmpty) '关系：${st.relations.trim()}',
                ].join(' · ');
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('绑定章节：${_stageChapters(st)}',
                                  style: const TextStyle(
                                      fontSize: 12.5, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 3),
                              Text(
                                summary.isEmpty ? '（未填写状态）' : summary,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, height: 1.5, color: AppColors.inkSoft),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '复制这一条',
                          onPressed: () => _editStage(null, st),
                          icon: const Icon(Icons.copy_outlined,
                              size: 17, color: AppColors.inkSoft),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          tooltip: '编辑',
                          onPressed: () => _editStage(i),
                          icon: const Icon(Icons.edit_outlined,
                              size: 17, color: AppColors.inkSoft),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          tooltip: '删除',
                          onPressed: () => setState(() {
                            _stages.removeAt(i);
                            _dirty = true;
                          }),
                          icon: const Icon(Icons.close,
                              size: 18, color: AppColors.inkSoft),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                );
              }),
        ],
      ),
      ),
    );
  }
}

/// 设定编辑：整页表单（地点 / 势力 / 物品 / 功法设定 / 其他）。
class WorldEditPage extends StatefulWidget {
  const WorldEditPage({
    super.key,
    required this.bookId,
    required this.categories,
    this.defaultCategory = '设定',
    this.entry,
    this.groups = const [],
    this.defaultGroup = '',
  });

  final String bookId;
  final List<String> categories;
  final String defaultCategory;
  final WorldEntry? entry;
  final List<String> groups;
  final String defaultGroup;

  @override
  State<WorldEditPage> createState() => _WorldEditPageState();
}

class _WorldEditPageState extends State<WorldEditPage> {
  late final TextEditingController _title =
      TextEditingController(text: widget.entry?.title ?? '');
  late final TextEditingController _content =
      TextEditingController(text: widget.entry?.content ?? '');
  late String _category;
  late int? _bg;
  late int? _text;
  late bool _underline;
  late String _binding;
  late String _group;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _category = widget.entry?.category ?? widget.defaultCategory;
    if (!widget.categories.contains(_category)) _category = '其他';
    _bg = widget.entry?.bgColor;
    _text = widget.entry?.textColor;
    _underline = widget.entry?.underline ?? false;
    _binding = widget.entry?.chapterBinding ?? '';
    _group = widget.entry?.group ?? widget.defaultGroup;
    _title.addListener(_markDirty);
    _content.addListener(_markDirty);
  }

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  Future<void> _handleBack() async {
    if (!_dirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('有未保存的修改'),
        content: const Text('离开设定编辑前要保存吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, 1), child: const Text('不保存')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 2), child: const Text('保存并退出')),
        ],
      ),
    );
    if (choice == null || choice == 0 || !mounted) return;
    if (choice == 1) {
      _dirty = false;
      if (mounted) Navigator.of(context).pop();
      return;
    }
    await _save();
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      toast(context, '名称不能为空');
      return;
    }
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    final g = _group.trim();
    if (g.isNotEmpty && !extras.worldGroups.contains(g)) {
      extras.worldGroups.add(g);
    }
    final old = widget.entry == null
        ? null
        : extras.world.where((e) => e.id == widget.entry!.id).firstOrNull;
    if (old == null) {
      extras.world.add(WorldEntry(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        category: _category,
        title: title,
        content: _content.text.trim(),
        bgColor: _bg,
        textColor: _text,
        underline: _underline,
        chapterBinding: _binding,
        group: _group.trim(),
      ));
    } else {
      old
        ..category = _category
        ..title = title
        ..content = _content.text.trim()
        ..bgColor = _bg
        ..textColor = _text
        ..underline = _underline
        ..chapterBinding = _binding
        ..group = _group.trim();
    }
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final entry = widget.entry;
    if (entry == null) return;
    final ok = await confirm(context,
        title: '删除「${entry.title}」？', confirm: '删除', danger: true);
    if (ok != true || !mounted) return;
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    extras.world.removeWhere((e) => e.id == entry.id);
    await state.saveExtras(widget.bookId);
    _dirty = false;
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(widget.entry == null ? '新增设定' : '编辑设定'),
        actions: [
          if (widget.entry != null)
            TextButton(
              onPressed: _delete,
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('删除'),
            ),
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final c in widget.categories)
                if (c != '全部')
                  ChoiceChip(
                    label: Text(c),
                    selected: _category == c,
                    showCheckmark: false,
                    selectedColor: AppColors.accent,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: _category == c ? Colors.white : AppColors.inkSoft,
                    ),
                    onSelected: (_) => setState(() {
                      _category = c;
                      _dirty = true;
                    }),
                  ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: '名称', isDense: true),
            style: const TextStyle(fontSize: 13.5),
          ),
          const SizedBox(height: 12),
          GroupPickerField(
            label: '分组（文件夹）',
            value: _group,
            groups: widget.groups,
            onChanged: (v) => setState(() {
              _group = v;
              _dirty = true;
            }),
            onEditGroup: (old, next) =>
                editGroupInExtras(context, widget.bookId, false, old, next),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _content,
            maxLines: null,
            minLines: 6,
            decoration: const InputDecoration(
              labelText: '描述、规则、来历、限制……',
              alignLabelWithHint: true,
            ),
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          const SizedBox(height: 18),
          ChapterBindingField(
            value: _binding,
            onChanged: (v) => setState(() {
              _binding = v;
              _dirty = true;
            }),
          ),
          const SizedBox(height: 18),
          MarkStyleSection(
            bgColor: _bg,
            textColor: _text,
            underline: _underline,
            onBg: (v) => setState(() {
              _bg = v;
              _dirty = true;
            }),
            onText: (v) => setState(() {
              _text = v;
              _dirty = true;
            }),
            onUnderline: (v) => setState(() {
              _underline = v;
              _dirty = true;
            }),
          ),
        ],
      ),
      ),
    );
  }
}

/// 随笔编辑：整页表单，正文不再被弹窗裁掉。
class NoteEditPage extends StatefulWidget {
  const NoteEditPage({
    super.key,
    required this.bookId,
    required this.allTags,
    this.note,
  });

  final String bookId;
  final List<String> allTags;
  final InspirationNote? note;

  @override
  State<NoteEditPage> createState() => _NoteEditPageState();
}

class _NoteEditPageState extends State<NoteEditPage> {
  late final TextEditingController _title =
      TextEditingController(text: widget.note?.title ?? '');
  late final TextEditingController _text =
      TextEditingController(text: widget.note?.text ?? '');
  late final TextEditingController _tags =
      TextEditingController(text: widget.note?.tags.join('、') ?? '');

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _text.text.trim();
    if (text.isEmpty) {
      toast(context, '内容不能为空');
      return;
    }
    final tags = _tags.text
        .split(RegExp(r'[、,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    final old = widget.note == null
        ? null
        : extras.notes.where((e) => e.id == widget.note!.id).firstOrNull;
    if (old == null) {
      extras.notes.add(InspirationNote(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: _title.text.trim(),
        text: text,
        tags: tags,
      ));
    } else {
      old
        ..title = _title.text.trim()
        ..text = text
        ..tags = tags
        ..updatedAt = DateTime.now();
    }
    await state.saveExtras(widget.bookId);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(widget.note == null ? '记一条随笔' : '编辑随笔'),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: '名称（可空）',
              hintText: '例如：雪夜火光',
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 6,
            maxLines: null,
            decoration: const InputDecoration(
              labelText: '正文',
              hintText: '一个画面、一句对话、一个还没想清楚的转折……',
              alignLabelWithHint: true,
            ),
            style: const TextStyle(fontSize: 13.5, height: 1.7),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tags,
            decoration: const InputDecoration(
              labelText: '标签',
              hintText: '用顿号或逗号分隔',
              isDense: true,
            ),
          ),
          if (widget.allTags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final t in widget.allTags)
                  ActionChip(
                    label: Text(t, style: const TextStyle(fontSize: 10.5)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final cur = _tags.text.trim();
                      if (cur.isEmpty) {
                        _tags.text = t;
                      } else if (!cur.contains(t)) {
                        _tags.text = '$cur、$t';
                      }
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 大纲节点编辑：整页，不再用弹窗（手机上会被键盘顶掉半截）。
class OutlineEditPage extends StatefulWidget {
  const OutlineEditPage({
    super.key,
    required this.bookId,
    required this.volumes,
    this.item,
    this.parent,
    this.defaultCategory = 'book',
    this.groupSize = 50,
  });

  final String bookId;
  final List<Volume> volumes;
  final OutlineItem? item;
  final OutlineItem? parent;
  final String defaultCategory;
  final int groupSize;

  @override
  State<OutlineEditPage> createState() => _OutlineEditPageState();
}

/// 让作者填未创建章节的章号（全书连续编号）。
Future<int?> _askChapterNo(BuildContext context, int initial) async {
  final ctrl = TextEditingController(text: initial > 0 ? '$initial' : '');
  final raw = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('未创建章节'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: '第几章', isDense: true),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('确定')),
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

class _PickedChapter {
  const _PickedChapter(this.id);
  final String? id;
}

class _OutlineEditPageState extends State<OutlineEditPage> {
  late final TextEditingController _title =
      TextEditingController(text: widget.item?.title ?? '');
  late final TextEditingController _content =
      TextEditingController(text: widget.item?.content ?? '');
  late final TextEditingController _coreEvent =
      TextEditingController(text: widget.item?.coreEvent ?? '');
  late final TextEditingController _emotion =
      TextEditingController(text: widget.item?.emotion ?? '');
  late final TextEditingController _goal =
      TextEditingController(text: widget.item?.goal ?? '');
  late final TextEditingController _openingHook =
      TextEditingController(text: widget.item?.openingHook ?? '');
  late final TextEditingController _payoff =
      TextEditingController(text: widget.item?.payoff ?? '');
  late final TextEditingController _endingHook =
      TextEditingController(text: widget.item?.endingHook ?? '');
  late final TextEditingController _beats =
      TextEditingController(text: widget.item?.beats ?? '');
  late String _category;
  late String? _chapterId;

  List<ChapterMeta> get _chapters =>
      widget.volumes.expand((v) => v.chapters).toList();

  @override
  void initState() {
    super.initState();
    _category = widget.item?.category ?? widget.parent?.category ?? widget.defaultCategory;
    _chapterId = widget.item?.chapterId;
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _coreEvent.dispose();
    _emotion.dispose();
    _goal.dispose();
    _openingHook.dispose();
    _payoff.dispose();
    _endingHook.dispose();
    _beats.dispose();
    super.dispose();
  }

  TextField _outlineField(
    TextEditingController controller,
    String label,
    String hint, {
    int minLines = 1,
  }) =>
      TextField(
        controller: controller,
        minLines: minLines,
        maxLines: null,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          alignLabelWithHint: minLines > 1,
        ),
        style: TextStyle(fontSize: 13, height: minLines > 1 ? 1.6 : 1.3),
      );

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      toast(context, '标题不能为空');
      return;
    }
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    final old = widget.item == null
        ? null
        : extras.outline.where((e) => e.id == widget.item!.id).firstOrNull;
    if (old == null) {
      extras.outline.add(OutlineItem(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: title,
        content: _content.text.trim(),
        category: widget.parent?.category ?? _category,
        parentId: widget.parent?.id,
        chapterId: _chapterId,
        coreEvent: _coreEvent.text.trim(),
        emotion: _emotion.text.trim(),
        goal: _goal.text.trim(),
        openingHook: _openingHook.text.trim(),
        payoff: _payoff.text.trim(),
        endingHook: _endingHook.text.trim(),
        beats: _beats.text.trim(),
      ));
    } else {
      old
        ..title = title
        ..content = _content.text.trim()
        ..category = _category
        ..chapterId = _chapterId
        ..coreEvent = _coreEvent.text.trim()
        ..emotion = _emotion.text.trim()
        ..goal = _goal.text.trim()
        ..openingHook = _openingHook.text.trim()
        ..payoff = _payoff.text.trim()
        ..endingHook = _endingHook.text.trim()
        ..beats = _beats.text.trim();
    }
    await state.saveExtras(widget.bookId);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _pickChapter() async {
    final size = widget.groupSize < 1 ? 50 : widget.groupSize;
    final result = await showDialog<_PickedChapter>(
      context: context,
      builder: (ctx) {
        Widget tile(ChapterMeta c) {
          final selected = c.id == _chapterId;
          return ListTile(
            dense: true,
            title: Text(
              c.title,
              style: TextStyle(
                fontSize: 13,
                color: selected ? AppColors.accent : AppColors.ink,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            trailing: selected
                ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                : null,
            onTap: () => Navigator.pop(ctx, _PickedChapter(c.id)),
          );
        }

        return AlertDialog(
          title: const Text('关联章节'),
          contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          content: SizedBox(
            width: 420,
            height: 420,
            child: ListView(
              children: [
                ListTile(
                  dense: true,
                  title: const Text('不关联', style: TextStyle(fontSize: 13.5)),
                  trailing: _chapterId == null
                      ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                      : null,
                  onTap: () => Navigator.pop(ctx, const _PickedChapter(null)),
                ),
                ListTile(
                  dense: true,
                  title: Text(
                    isFutureChapterRef(_chapterId ?? '')
                        ? '第${futureChapterNo(_chapterId ?? '')}章（未创建）'
                        : '未创建章节（填章号）',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  trailing: isFutureChapterRef(_chapterId ?? '')
                      ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                      : null,
                  onTap: () async {
                    final n = await _askChapterNo(ctx, futureChapterNo(_chapterId ?? ''));
                    if (n == null || !ctx.mounted) return;
                    Navigator.pop(ctx, _PickedChapter('$futureChapterPrefix$n'));
                  },
                ),
                const Divider(height: 0.7),
                for (final v in widget.volumes) ...[
                  if (widget.volumes.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                      child: Text(
                        v.title,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ),
                  for (var start = 0; start < v.chapters.length; start += size) ...[
                    () {
                      final end = start + size > v.chapters.length
                          ? v.chapters.length
                          : start + size;
                      final selectedIndex =
                          v.chapters.indexWhere((c) => c.id == _chapterId);
                      return ExpansionTile(
                        title: Text('第 ${start + 1}~$end 章',
                            style: const TextStyle(fontSize: 13)),
                        initiallyExpanded:
                            selectedIndex >= start && selectedIndex < end,
                        children: [
                          for (final c in v.chapters.getRange(start, end)) tile(c),
                        ],
                      );
                    }(),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          ],
        );
      },
    );
    if (result != null) setState(() => _chapterId = result.id);
  }

  @override
  Widget build(BuildContext context) {
    String label = '不关联';
    if (isFutureChapterRef(_chapterId ?? '')) {
      final n = futureChapterNo(_chapterId ?? '');
      label = n > 0 ? '第$n章（未创建）' : '未创建章节';
    } else {
      for (final c in _chapters) {
        if (c.id == _chapterId) label = c.title;
      }
    }
    final title = widget.item == null
        ? (widget.parent == null ? '新增节点' : '添加子节点')
        : '编辑节点';

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(title),
        actions: [TextButton(onPressed: _save, child: const Text('保存'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
        children: [
          if (widget.parent != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('挂在「${widget.parent!.title}」下面',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            ),
          TextField(
            controller: _title,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '节点标题',
              hintText: '如「卷一：初入山门」',
              isDense: true,
            ),
            style: const TextStyle(fontSize: 13.5),
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickChapter,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line),
              ),
              child: Row(
                children: [
                  const Text('关联章节（可选）',
                      style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                  const Spacer(),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: _chapterId == null ? AppColors.inkSoft : AppColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down, size: 18, color: AppColors.inkSoft),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text('细纲要素',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          const Text(
            '关联到章节后，这些字段会放进 AI 写章请求；缺失项会在「AI 协作」里提示。',
            style: TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.5),
          ),
          const SizedBox(height: 6),
          ListenableBuilder(
            listenable: Listenable.merge([
              _coreEvent,
              _emotion,
              _goal,
              _openingHook,
              _payoff,
              _endingHook,
              _beats,
            ]),
            builder: (context, _) {
              final preview = OutlineItem(
                id: '',
                title: '',
                coreEvent: _coreEvent.text,
                emotion: _emotion.text,
                goal: _goal.text,
                openingHook: _openingHook.text,
                payoff: _payoff.text,
                endingHook: _endingHook.text,
                beats: _beats.text,
              );
              final missing = missingOutlineFields(preview);
              return Text(
                missing.isEmpty ? '细纲要素齐全' : '细纲还缺：${missing.join('、')}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: missing.isEmpty ? AppColors.accent : AppColors.inkSoft,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          _outlineField(_coreEvent, '核心事件', '这一章最关键发生了什么（一句话）'),
          const SizedBox(height: 12),
          _outlineField(_emotion, '目标情绪', '如：紧 → 爽 → 悬'),
          const SizedBox(height: 12),
          _outlineField(_goal, '主角目标 / 关键选择', '主角要什么、在关键节点怎么选', minLines: 2),
          const SizedBox(height: 12),
          _outlineField(_openingHook, '章首钩子', '开篇接什么钩子或直接进什么冲突'),
          const SizedBox(height: 12),
          _outlineField(_payoff, '爽点', '这一章给读者的情绪回报或反转'),
          const SizedBox(height: 12),
          _outlineField(_endingHook, '章末钩子', '章末停在什么动作、悬念或转折上'),
          const SizedBox(height: 12),
          _outlineField(_beats, '情节走向', '按顺序写 5~8 个情节点，每行一个', minLines: 4),
          const SizedBox(height: 18),
          TextField(
            controller: _content,
            minLines: 4,
            maxLines: null,
            decoration: const InputDecoration(
              labelText: '补充备注',
              hintText: '人物关系、设定对账、需要先埋的细节（可空）',
              alignLabelWithHint: true,
            ),
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}
