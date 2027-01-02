import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../models/models.dart';

/// 一条只读资料：列表标题、摘要、详情页的「字段 → 内容」。
class _RefEntry {
  const _RefEntry({
    required this.title,
    required this.subtitle,
    required this.lines,
  });

  final String title;
  final String subtitle;
  final List<(String label, String value)> lines;
}

/// 资料速查（只读）：贴在屏幕右侧的抽屉面板，与人物 / 设定页的文件夹结构保持一致。
/// 先看到文件夹列表，点进去看条目，再点条目在面板内查看只读详情，不跳转到别的页面、也不能修改。
class ReferencePanel extends StatefulWidget {
  const ReferencePanel({super.key, required this.bookId});

  final String bookId;

  @override
  State<ReferencePanel> createState() => _ReferencePanelState();
}

class _ReferencePanelState extends State<ReferencePanel> {
  BookExtras? _extras;
  bool _loading = true;
  int _tab = 0;
  /// null = 根目录文件夹列表；'' = 默认文件夹；其它 = 文件夹名
  String? _folder;
  /// null = 条目列表；非 null = 正在查看只读详情
  _RefEntry? _detail;

  static const _tabs = ['人物', '设定', '大纲', '随笔'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final extras = await AppScope.read(context).extras(widget.bookId);
    if (!mounted) return;
    setState(() {
      _extras = extras;
      _loading = false;
    });
  }

  void _back() {
    setState(() {
      if (_detail != null) {
        _detail = null;
      } else if (_folder != null) {
        _folder = null;
      }
    });
  }

  /// 文件夹名 → 条目，顺序即显示顺序。
  Map<String, List<_RefEntry>> _foldersOf(BookExtras e) {
    final map = <String, List<_RefEntry>>{};
    void put(String folder, _RefEntry entry) {
      map.putIfAbsent(folder, () => []).add(entry);
    }

    switch (_tab) {
      case 0: // 人物
        for (final name in e.characterGroups) {
          final g = name.trim();
          if (g.isNotEmpty) map.putIfAbsent(g, () => []);
        }
        for (final c in e.characters) {
          final g = c.group.trim();
          if (g.isNotEmpty) map.putIfAbsent(g, () => []);
          final lines = <(String, String)>[
            ('人物定位', c.role),
            ('性别', c.gender),
            ('年龄', c.age),
            ('外貌', c.appearance),
            ('性格', c.personality),
            ('背景', c.background),
            ('人际关系', c.relations),
            ('特长', c.specialty),
            ('绑定章节', c.chapterBinding),
            for (final st in c.stages) ...[
              ('分章状态 · ${st.chapterBinding}', st.feature),
              if (st.specialty.trim().isNotEmpty) ('分章特长', st.specialty),
              if (st.background.trim().isNotEmpty) ('分章背景', st.background),
              if (st.relations.trim().isNotEmpty) ('分章关系', st.relations),
            ],
          ];
          put(
            g,
            _RefEntry(
              title: c.name.trim().isEmpty ? '未命名人物' : c.name,
              subtitle: [
                c.role,
                c.age,
                c.personality,
                c.background,
                c.relations,
              ].where((s) => s.trim().isNotEmpty).join(' · '),
              lines: lines.where((l) => l.$2.trim().isNotEmpty).toList(),
            ),
          );
        }
      case 1: // 设定
        for (final name in e.worldGroups) {
          final g = name.trim();
          if (g.isNotEmpty) map.putIfAbsent(g, () => []);
        }
        for (final w in e.world) {
          final g = w.group.trim();
          if (g.isNotEmpty) map.putIfAbsent(g, () => []);
          put(
            g,
            _RefEntry(
              title: w.title.trim().isEmpty ? '未命名设定' : w.title,
              subtitle: '${w.category} · ${w.content}',
              lines: [
                ('分类', w.category),
                ('绑定章节', w.chapterBinding),
                ('内容', w.content),
              ],
            ),
          );
        }
      case 2: // 大纲按已有的 category 字段归类
        const catNames = {'book': '总纲', 'plot': '情节', 'character': '人物'};
        for (final o in e.outline) {
          final g = catNames[o.category] ?? '其他';
          final lines = <(String, String)>[
            ('分类', catNames[o.category] ?? o.category),
            ('状态', o.done ? '已完成' : '未完成'),
            ('内容', o.content),
            ('核心事件', o.coreEvent),
            ('目标情绪', o.emotion),
            ('主角目标与关键选择', o.goal),
            ('章首钩子', o.openingHook),
            ('爽点', o.payoff),
            ('章末钩子', o.endingHook),
            ('情节走向', o.beats),
          ];
          put(
            g,
            _RefEntry(
              title: o.title.trim().isEmpty ? '未命名大纲' : o.title,
              subtitle: [if (o.done) '已完成', o.content]
                  .where((s) => s.trim().isNotEmpty)
                  .join(' · '),
              lines: lines.where((l) => l.$2.trim().isNotEmpty).toList(),
            ),
          );
        }
      default: // 随笔暂无自定义文件夹，统一放进默认文件夹
        for (final n in e.notes) {
          put(
            '',
            _RefEntry(
              title: n.title.trim().isEmpty
                  ? (n.preview.isEmpty ? '未命名随笔' : n.preview)
                  : n.title,
              subtitle: n.tags.isEmpty ? '查看全部内容' : '${n.tags.join(' · ')} · 查看全部内容',
              lines: [
                ('标签', n.tags.join(' · ')),
                ('创建时间', n.createdAt.toString().substring(0, 16).replaceAll('T', ' ')),
                ('正文', n.text),
              ],
            ),
          );
        }
    }
    return map;
  }

  String _folderLabel(String folder) {
    if (folder.isEmpty) return _tab == 3 ? '全部随笔（未分组）' : '默认文件夹（未分组）';
    return folder;
  }

  Widget _folderCard(String folder, List<_RefEntry> items) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _folder = folder),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Icon(
                  folder.isEmpty ? Icons.folder_special_outlined : Icons.folder_outlined,
                  size: 26,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _folderLabel(folder),
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ),
                Text('${items.length} 项',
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

  Widget _rootBody(Map<String, List<_RefEntry>> folders) {
    if (folders.isEmpty) {
      return Center(
        child: Text('还没有${_tabs[_tab]}资料',
            style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        const Text('点进文件夹查看资料（只读，不能修改）',
            style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        for (final entry in folders.entries) _folderCard(entry.key, entry.value),
      ],
    );
  }

  Widget _itemsBody(List<_RefEntry> items) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final item = items[i];
        return Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _detail = item),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  if (item.subtitle.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(item.subtitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11.5, height: 1.5, color: AppColors.inkSoft)),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 只读详情，仍在同一个右侧面板内，不跳页、不提供任何编辑入口。
  Widget _detailBody(_RefEntry item) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text('只读查看 · 如需修改请到作品页对应分类',
              style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
        ),
        for (final line in item.lines) ...[
          if (line.$2.trim().isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line.$1,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.accent)),
                    const SizedBox(height: 4),
                    SelectableText(
                      line.$2,
                      style: const TextStyle(fontSize: 13.5, height: 1.65, color: AppColors.ink),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final extras = _extras;
    final folders = extras == null ? const <String, List<_RefEntry>>{} : _foldersOf(extras);
    final detail = _detail;
    final inFolder = _folder != null;
    final title = detail != null
        ? detail.title
        : inFolder
            ? _folderLabel(_folder!)
            : '资料速查';
    final canBack = detail != null || inFolder;

    return DefaultTabController(
      length: _tabs.length,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (canBack)
                IconButton(
                  tooltip: '返回',
                  icon: const Icon(Icons.arrow_back, size: 20),
                  onPressed: _back,
                )
              else
                const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const Text('只读查看 · 按文件夹浏览',
                        style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '关闭资料速查',
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          TabBar(
            isScrollable: true,
            labelPadding: const EdgeInsets.symmetric(horizontal: 16),
            labelColor: AppColors.accent,
            unselectedLabelColor: AppColors.inkSoft,
            indicatorColor: AppColors.accent,
            labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            unselectedLabelStyle: const TextStyle(fontSize: 13),
            tabs: [for (final t in _tabs) Tab(text: t)],
            onTap: (i) => setState(() {
              _tab = i;
              _folder = null;
              _detail = null;
            }),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : detail != null
                    ? _detailBody(detail)
                    : inFolder
                        ? _itemsBody(folders[_folder] ?? const <_RefEntry>[])
                        : _rootBody(folders),
          ),
        ],
      ),
    );
  }
}
