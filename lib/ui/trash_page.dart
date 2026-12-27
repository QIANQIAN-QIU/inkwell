import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../data/trash.dart';
import 'common.dart';

/// 回收站：删掉的章节和整本书都在这里躺 30 天。
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TrashEntry>? _items;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await AppScope.read(context).trashItems();
    if (!mounted) return;
    setState(() => _items = list);
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('回收站'),
        actions: [
          if (items != null && items.isNotEmpty)
            TextButton(
              onPressed: _clearAll,
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('清空', style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
      body: items == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : items.isEmpty
              ? const EmptyState(
                  icon: Icons.delete_outline,
                  title: '回收站是空的',
                  description: '删掉的章节和作品会在这里保留 30 天，期间随时可以恢复。',
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(6, 4, 6, 12),
                      child: Text(
                        '删除的内容会保留 30 天，过期自动清理。恢复章节需要原作品还在书架上。',
                        style: TextStyle(fontSize: 11.5, height: 1.65, color: AppColors.inkSoft),
                      ),
                    ),
                    ...items.map(_tile),
                  ],
                ),
    );
  }

  Widget _tile(TrashEntry e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.accentSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                e.isBook ? Icons.menu_book_outlined : Icons.description_outlined,
                size: 17,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                    '${e.subtitle} · ${_ago(e.deletedAt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => _restore(e),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.accent,
              ),
              child: const Text('恢复', style: TextStyle(fontSize: 12)),
            ),
            IconButton(
              tooltip: '彻底删除',
              icon: const Icon(Icons.close, size: 16),
              color: AppColors.inkSoft,
              visualDensity: VisualDensity.compact,
              onPressed: () => _purge(e),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _restore(TrashEntry e) async {
    final state = AppScope.read(context);
    try {
      final msg = await state.restoreTrash(e);
      if (!mounted) return;
      await _reload();
      if (!mounted) return;
      toast(context, msg);
    } on StateError catch (err) {
      if (!mounted) return;
      toast(context, err.message);
    } catch (err) {
      if (!mounted) return;
      toast(context, '恢复失败：$err');
    }
  }

  Future<void> _purge(TrashEntry e) async {
    final ok = await confirm(
      context,
      title: '彻底删除？',
      message: '「${e.label}」将被永久删除，这一步不能撤销。',
      confirm: '永久删除',
      danger: true,
    );
    if (!ok || !mounted) return;
    await AppScope.read(context).purgeTrash(e);
    if (!mounted) return;
    await _reload();
  }

  Future<void> _clearAll() async {
    final ok = await confirm(
      context,
      title: '清空回收站？',
      message: '里面所有内容都会被永久删除，无法恢复。',
      confirm: '清空',
      danger: true,
    );
    if (!ok || !mounted) return;
    await AppScope.read(context).clearTrash();
    if (!mounted) return;
    await _reload();
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前删除';
    if (d.inHours < 24) return '${d.inHours} 小时前删除';
    return '${d.inDays} 天前删除';
  }
}
