import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/generators.dart';
import '../core/names.dart';
import '../core/theme.dart';
import 'common.dart';

/// 生成器入口：随机取名 / 微剧情 / 细节描写。
Future<void> showGeneratorMenu(
  BuildContext context, {
  required ValueChanged<String> onInsert,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.paper,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('生成器', style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          ),
          ListTile(
            leading: const Icon(Icons.person_search_outlined, size: 19),
            title: const Text('随机取名'),
            subtitle: const Text('中国人名 / 西方人名 / 装备 / 武学秘笈'),
            onTap: () async {
              Navigator.pop(ctx);
              final r = await showNameGenerator(context);
              if (r != null) onInsert(r);
            },
          ),
          ListTile(
            leading: const Icon(Icons.theater_comedy_outlined, size: 19),
            title: const Text('微剧情'),
            subtitle: const Text('两个人名 + 一个题材，给一段能写的冲突'),
            onTap: () async {
              Navigator.pop(ctx);
              final r = await showMicroPlot(context);
              if (r != null) onInsert(r);
            },
          ),
          ListTile(
            leading: const Icon(Icons.brush_outlined, size: 19),
            title: const Text('细节描写'),
            subtitle: const Text('服饰、外貌、景色、对话'),
            onTap: () async {
              Navigator.pop(ctx);
              final r = await showDetailGenerator(context);
              if (r != null) onInsert(r);
            },
          ),
          const SizedBox(height: 6),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          const SizedBox(height: 6),
        ],
      ),
    ),
  );
}

/// 随机取名：对齐原版的面板结构（标签 + 姓氏 + 四种字数/性别 + 结果宫格）。
Future<String?> showNameGenerator(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.paper,
    isScrollControlled: true,
    builder: (ctx) => const _NameSheet(),
  );
}

class _NameSheet extends StatefulWidget {
  const _NameSheet();

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  final _surname = TextEditingController();
  String _gender = '男';
  bool _two = false;
  List<String> _names = [];
  final _gen = GeneratorCore();

  @override
  void initState() {
    super.initState();
    _refresh();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) _refresh();
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _surname.dispose();
    super.dispose();
  }

  void _refresh() {
    setState(() {
      switch (_tabs.index) {
        case 0:
          _names = NameGen().chineseNames(
            surname: _surname.text,
            gender: _gender,
            twoChars: _two,
          );
        case 1:
          _names = _gen.westernNames();
        case 2:
          _names = _gen.equipNames();
        default:
          _names = _gen.martialNames();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: SizedBox(
          height: 560,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    const Icon(Icons.person_search_outlined, size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    const Text('生成器', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, size: 19),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: AppColors.accent,
                unselectedLabelColor: AppColors.inkSoft,
                indicatorColor: AppColors.accent,
                indicatorSize: TabBarIndicatorSize.label,
                labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                unselectedLabelStyle: const TextStyle(fontSize: 13),
                tabs: const [
                  Tab(text: '中国人名'),
                  Tab(text: '西方人名'),
                  Tab(text: '装备'),
                  Tab(text: '武学秘笈'),
                ],
              ),
              if (_tabs.index == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 78,
                        child: TextField(
                          controller: _surname,
                          decoration: const InputDecoration(
                            labelText: '姓氏',
                            hintText: '可不填',
                            isDense: true,
                          ),
                          style: const TextStyle(fontSize: 12.5),
                          onChanged: (_) => _refresh(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            _chip('一字男名', _gender == '男' && !_two, () {
                              setState(() {
                                _gender = '男';
                                _two = false;
                              });
                              _refresh();
                            }),
                            _chip('二字男名', _gender == '男' && _two, () {
                              setState(() {
                                _gender = '男';
                                _two = true;
                              });
                              _refresh();
                            }),
                            _chip('一字女名', _gender == '女' && !_two, () {
                              setState(() {
                                _gender = '女';
                                _two = false;
                              });
                              _refresh();
                            }),
                            _chip('二字女名', _gender == '女' && _two, () {
                              setState(() {
                                _gender = '女';
                                _two = true;
                              });
                              _refresh();
                            }),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 3.4,
                  ),
                  itemCount: _names.length,
                  itemBuilder: (_, i) => InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: _names[i]));
                      Navigator.pop(context, _names[i]);
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Center(
                      child: Text(_names[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, letterSpacing: 1)),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _refresh,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 13)),
                    child: const Text('生成'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      selected: selected,
      showCheckmark: false,
      selectedColor: AppColors.accent,
      labelStyle: TextStyle(color: selected ? Colors.white : AppColors.inkSoft),
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}

/// 微剧情。
Future<String?> showMicroPlot(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.paper,
    isScrollControlled: true,
    builder: (ctx) => const _MicroPlotSheet(),
  );
}

class _MicroPlotSheet extends StatefulWidget {
  const _MicroPlotSheet();

  @override
  State<_MicroPlotSheet> createState() => _MicroPlotSheetState();
}

class _MicroPlotSheetState extends State<_MicroPlotSheet> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  final _gen = GeneratorCore();
  String _genre = GeneratorCore.microPlotGenres.first;
  String _result = '';

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.theater_comedy_outlined, size: 18, color: AppColors.accent),
                  const SizedBox(width: 6),
                  const Text('微剧情', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: GeneratorCore.microPlotGenres
                    .map((g) => ChoiceChip(
                          label: Text(g, style: const TextStyle(fontSize: 11.5)),
                          selected: _genre == g,
                          showCheckmark: false,
                          selectedColor: AppColors.ink,
                          labelStyle:
                              TextStyle(color: _genre == g ? Colors.white : AppColors.inkSoft),
                          onSelected: (_) => setState(() => _genre = g),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const SizedBox(width: 44, child: Text('人物一', style: TextStyle(fontSize: 13))),
                  Expanded(
                    child: TextField(
                      controller: _a,
                      decoration: const InputDecoration(
                        hintText: '请输入人物一',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const SizedBox(width: 44, child: Text('人物二', style: TextStyle(fontSize: 13))),
                  Expanded(
                    child: TextField(
                      controller: _b,
                      decoration: const InputDecoration(
                        hintText: '请输入人物二',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Center(
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      _result = _gen.microPlot(_genre, _a.text, _b.text);
                    });
                  },
                  style: TextButton.styleFrom(foregroundColor: AppColors.accent),
                  child: const Text('确认生成', style: TextStyle(fontSize: 15)),
                ),
              ),
              if (_result.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: Text(_result, style: const TextStyle(fontSize: 13, height: 1.8)),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => setState(() {
                          _result = _gen.microPlot(_genre, _a.text, _b.text);
                        }),
                        child: const Text('换一个'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _result));
                          Navigator.pop(context, _result);
                        },
                        child: const Text('插入正文'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 细节描写。
Future<String?> showDetailGenerator(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.paper,
    isScrollControlled: true,
    builder: (ctx) => const _DetailSheet(),
  );
}

class _DetailSheet extends StatefulWidget {
  const _DetailSheet();

  @override
  State<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends State<_DetailSheet> {
  final _gen = GeneratorCore();
  String? _category;
  String _result = '';

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: 520,
        child: _category == null
            ? Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
                    child: Row(
                      children: [
                        const Text('细节描写',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        TextButton(
                          onPressed: () => toast(context, '选一个类别，点一下就能生成一段可改写的描写。'),
                          child: const Text('说明', style: TextStyle(fontSize: 11.5)),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.separated(
                      itemCount: GeneratorCore.detailCategories.length,
                      separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                      itemBuilder: (_, i) {
                        final c = GeneratorCore.detailCategories[i];
                        return ListTile(
                          title: Text(c, style: const TextStyle(fontSize: 14)),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => setState(() {
                            _category = c;
                            _result = _gen.detail(c);
                          }),
                        );
                      },
                    ),
                  ),
                ],
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back_ios_new, size: 16),
                          onPressed: () => setState(() => _category = null),
                        ),
                        Text(_category!, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: AppColors.line, width: 0.7),
                          ),
                          child: Text(_result, style: const TextStyle(fontSize: 13.5, height: 1.9)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() => _result = _gen.detail(_category!)),
                            child: const Text('换一段'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _result));
                              Navigator.pop(context, _result);
                            },
                            child: const Text('插入正文'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
