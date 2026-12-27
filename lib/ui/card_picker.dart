import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'common.dart';

/// 选择面板里的一条候选：名字、副标题、所属文件夹、章节匹配信息。
class CardPickItem {
  const CardPickItem({
    required this.id,
    required this.name,
    required this.subtitle,
    this.group = '',
    this.chapterMatch = true,
    this.unbound = false,
  });

  final String id;
  final String name;
  final String subtitle;
  /// '' 表示默认文件夹（未分组）。
  final String group;
  /// 当前章节是否落在这条的关联范围内。
  final bool chapterMatch;
  /// 这条是否未关联任何章节。
  final bool unbound;
}

/// 像 Windows 文件夹一样：先看到文件夹列表，点进去再勾选条目。
/// 跨文件夹的选择会保留；确定返回选中的 id 集合，取消返回 null。
Future<Set<String>?> pickCardsFromFolders({
  required BuildContext context,
  required String title,
  required List<CardPickItem> items,
  required List<String> groups,
  required Set<String> selected,
  bool showChapterFilter = false,
}) {
  return Navigator.of(context).push<Set<String>>(
    MaterialPageRoute<Set<String>>(
      builder: (_) => CardFolderPickerPage(
        title: title,
        items: items,
        groups: groups,
        selected: selected,
        showChapterFilter: showChapterFilter,
      ),
    ),
  );
}

class CardFolderPickerPage extends StatefulWidget {
  const CardFolderPickerPage({
    super.key,
    required this.title,
    required this.items,
    required this.groups,
    required this.selected,
    required this.showChapterFilter,
  });

  final String title;
  final List<CardPickItem> items;
  final List<String> groups;
  final Set<String> selected;
  final bool showChapterFilter;

  @override
  State<CardFolderPickerPage> createState() => _CardFolderPickerPageState();
}

class _CardFolderPickerPageState extends State<CardFolderPickerPage> {
  late final Set<String> _cur = {...widget.selected};
  /// null = 根目录文件夹列表；'' = 默认文件夹；其它 = 分组名。
  String? _folder;
  String _query = '';
  bool _showUnbound = false;

  List<String> get _folderNames {
    final out = <String>[];
    for (final g in widget.groups) {
      final name = g.trim();
      if (name.isNotEmpty && !out.contains(name)) out.add(name);
    }
    // 兜底：条目里带了分组但没登记进分组列表的，也照常列出。
    for (final it in widget.items) {
      final name = it.group.trim();
      if (name.isNotEmpty && !out.contains(name)) out.add(name);
    }
    return out;
  }

  List<CardPickItem> _itemsIn(String folder) {
    return widget.items.where((it) {
      final g = it.group.trim();
      return folder.isEmpty ? g.isEmpty : g == folder;
    }).toList();
  }

  List<CardPickItem> get _visibleItems {
    if (_folder == null) return const <CardPickItem>[];
    final base = _itemsIn(_folder!);
    final q = _query.trim();
    return base.where((it) {
      if (widget.showChapterFilter &&
          !(it.chapterMatch || (_showUnbound && it.unbound))) {
        return false;
      }
      if (q.isEmpty) return true;
      return it.name.contains(q) || it.subtitle.contains(q);
    }).toList();
  }

  void _confirm() => Navigator.of(context).pop(_cur);
  void _cancel() => Navigator.of(context).pop();

  Widget _folderCard(String folder, String name, bool isDefault) {
    final all = _itemsIn(folder);
    final chosen = all.where((it) => _cur.contains(it.id)).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() {
            _folder = folder;
            _query = '';
          }),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Icon(
                  isDefault ? Icons.folder_special_outlined : Icons.folder_outlined,
                  size: 26,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(name,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
                Text(
                  '${chosen > 0 ? '已选 $chosen / ' : ''}${all.length} 项',
                  style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _rootBody() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      children: [
        const Text('点进文件夹挑选，可跨文件夹多选',
            style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
        const SizedBox(height: 8),
        _folderCard('', '默认文件夹（未分组）', true),
        for (final g in _folderNames) _folderCard(g, g, false),
      ],
    );
  }

  Widget _folderBody() {
    final visible = _visibleItems;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: TextField(
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: const InputDecoration(
              hintText: '输入名字或关键词搜索',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
        if (widget.showChapterFilter)
          SwitchListTile.adaptive(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            title: const Text('临时显示未关联章节的条目',
                style: TextStyle(fontSize: 12)),
            value: _showUnbound,
            activeThumbColor: AppColors.accent,
            onChanged: (v) => setState(() => _showUnbound = v),
          ),
        Expanded(
          child: visible.isEmpty
              ? const EmptyState(
                  icon: Icons.search_off,
                  title: '没有匹配项',
                  description: '换个关键词试试',
                )
              : ListView(
                  children: [
                    for (final it in visible)
                      CheckboxListTile(
                        dense: true,
                        value: _cur.contains(it.id),
                        title: Text(it.name,
                            style: const TextStyle(fontSize: 13.5)),
                        subtitle: it.subtitle.isEmpty
                            ? null
                            : Text(
                                it.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11, color: AppColors.inkSoft),
                              ),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _cur.add(it.id);
                          } else {
                            _cur.remove(it.id);
                          }
                        }),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final inFolder = _folder != null;
    final folderName = inFolder
        ? (_folder!.isEmpty ? '默认文件夹（未分组）' : _folder!)
        : widget.title;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(folderName, overflow: TextOverflow.ellipsis),
        leading: inFolder
            ? IconButton(
                tooltip: '返回文件夹列表',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _folder = null;
                  _query = '';
                }),
              )
            : IconButton(
                tooltip: '取消',
                icon: const Icon(Icons.close),
                onPressed: _cancel,
              ),
        actions: [
          TextButton(
            onPressed: _confirm,
            child: Text('确定（${_cur.length}）',
                style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Row(
            children: [
              TextButton(onPressed: _cancel, child: const Text('取消')),
              const Spacer(),
              FilledButton(onPressed: _confirm, child: const Text('确定')),
            ],
          ),
        ),
      ),
      body: inFolder ? _folderBody() : _rootBody(),
    );
  }
}
