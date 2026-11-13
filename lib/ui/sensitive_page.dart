import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../data/sensitive.dart';
import '../models/models.dart';
import 'common.dart';
import 'editor_page.dart';

/// 敏感词：词表维护 + 全书体检。
class SensitivePage extends StatefulWidget {
  const SensitivePage({super.key});

  @override
  State<SensitivePage> createState() => _SensitivePageState();
}

class _HitRow {
  const _HitRow(this.book, this.chapter, this.count, this.samples);

  final Book book;
  final ChapterMeta chapter;
  final int count;
  final List<String> samples;
}

class _SensitivePageState extends State<SensitivePage> {
  List<_HitRow>? _rows;
  bool _scanning = false;

  Future<void> _manage() async {
    final state = AppScope.read(context);
    final ctrl = TextEditingController(text: state.sensitiveWords.join('\n'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('敏感词表'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '一行一个词，也支持顿号/逗号分隔。词表只存在本机，不参与同步。\n'
                '各平台尺度不同，建议按你投稿平台的规则自己维护。',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                minLines: 7,
                maxLines: 12,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '一行一个词',
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5, height: 1.6),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final words = ctrl.text
        .split(RegExp(r'[\n,，、;；]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await state.saveSensitiveWords(words);
    if (!mounted) return;
    setState(() => _rows = null);
    toast(context, '词表已保存（${state.sensitiveWords.length} 个）');
  }

  Future<void> _scan() async {
    final state = AppScope.read(context);
    if (state.sensitiveWords.isEmpty) {
      await _manage();
      return;
    }
    setState(() {
      _scanning = true;
      _rows = null;
    });
    final rows = <_HitRow>[];
    for (final book in state.books) {
      for (final v in book.volumes) {
        for (final c in v.chapters) {
          final body = await state.loadBody(book.id, c.id);
          final hits = findHits(body, state.sensitiveWords);
          if (hits.isEmpty) continue;
          rows.add(_HitRow(
            book,
            c,
            hits.length,
            hits.map((h) => h.word).toSet().take(4).toList(),
          ));
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _scanning = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final rows = _rows;
    final total = rows?.fold<int>(0, (s, r) => s + r.count) ?? 0;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('敏感词'),
        actions: [
          IconButton(
            tooltip: '词表',
            onPressed: _manage,
            icon: const Icon(Icons.edit_note, size: 22),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.sensitiveWords.isEmpty
                            ? '还没有词表，先添加几个词'
                            : '词表 ${state.sensitiveWords.length} 个：${state.sensitiveWords.take(4).join('、')}'
                                '${state.sensitiveWords.length > 4 ? '…' : ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft),
                      ),
                      if (rows != null && rows.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text('共 $rows.length 章命中 $total 处',
                              style: const TextStyle(fontSize: 11, color: AppColors.danger)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: _scanning ? null : _scan,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  ),
                  child: Text(_scanning ? '扫描中' : (rows == null ? '全书检查' : '重新检查'),
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _scanning
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : rows == null
                    ? const EmptyState(
                        icon: Icons.gpp_maybe_outlined,
                        title: '还没检查',
                        description: '点右上角「全书检查」，会把所有章节过一遍词表。',
                      )
                    : rows.isEmpty
                        ? const EmptyState(
                            icon: Icons.verified_outlined,
                            title: '没有命中',
                            description: '词表里的词一处都没出现。换个平台就换一份词表。',
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
                            itemCount: rows.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 7),
                            itemBuilder: (_, i) {
                              final r = rows[i];
                              return InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () {
                                  Navigator.of(context).push(MaterialPageRoute(
                                    builder: (_) => EditorPage(
                                      bookId: r.book.id,
                                      chapterId: r.chapter.id,
                                      initialQuery: r.samples.isEmpty ? null : r.samples.first,
                                    ),
                                  ));
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(color: AppColors.line, width: 0.7),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(r.chapter.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 13, fontWeight: FontWeight.w600)),
                                            const SizedBox(height: 3),
                                            Text(
                                              '${r.book.title} · ${r.samples.join('、')}'
                                              '${r.samples.length >= 4 ? '…' : ''}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 10.5, color: AppColors.inkSoft),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppColors.danger.withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Text('${r.count} 处',
                                            style: const TextStyle(
                                                fontSize: 10.5, color: AppColors.danger)),
                                      ),
                                      const SizedBox(width: 4),
                                      const Icon(Icons.chevron_right, size: 16, color: AppColors.inkSoft),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
