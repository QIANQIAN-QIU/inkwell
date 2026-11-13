import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';

class BookInfoResult {
  const BookInfoResult({
    required this.title,
    required this.channel,
    required this.genre,
    required this.synopsis,
    required this.tags,
    required this.targetWords,
    required this.coverPath,
  });

  final String title;
  final String channel;
  final String genre;
  final String synopsis;
  final List<String> tags;
  final int targetWords;
  final String coverPath;
}

const bookChannels = ['男频', '女频', '出版'];

const bookGenres = [
  '玄幻', '仙侠', '都市', '历史', '科幻', '悬疑', '言情', '游戏', '短篇', '其他',
];

/// 新建 / 编辑作品信息。原版的新建书籍就是这些字段：
/// 名称、频道、分类、标签、简介、目标字数、封面。
Future<BookInfoResult?> showBookInfoDialog(BuildContext context, {Book? book}) {
  final title = TextEditingController(text: book?.title ?? '');
  final synopsis = TextEditingController(text: book?.synopsis ?? '');
  final tags = TextEditingController(text: book?.tags.join('、') ?? '');
  final target = TextEditingController(
      text: (book?.targetWords ?? 0) > 0 ? '${book!.targetWords}' : '');
  final cover = TextEditingController(text: book?.coverPath ?? '');
  var channel = book?.channel ?? '男频';
  var genre = book?.genre ?? '玄幻';

  return showDialog<BookInfoResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(book == null ? '新建作品' : '作品信息'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: title,
                  autofocus: book == null,
                  decoration: const InputDecoration(labelText: '书名', isDense: true),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('频道', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    const SizedBox(width: 8),
                    ...bookChannels.map((c) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(c, style: const TextStyle(fontSize: 11.5)),
                            selected: channel == c,
                            showCheckmark: false,
                            selectedColor: AppColors.accent,
                            labelStyle: TextStyle(
                                color: channel == c ? Colors.white : AppColors.inkSoft),
                            onSelected: (_) => setState(() => channel = c),
                          ),
                        )),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: bookGenres
                      .map((g) => ChoiceChip(
                            label: Text(g, style: const TextStyle(fontSize: 11.5)),
                            selected: genre == g,
                            showCheckmark: false,
                            selectedColor: AppColors.accent,
                            labelStyle: TextStyle(
                                color: genre == g ? Colors.white : AppColors.inkSoft),
                            onSelected: (_) => setState(() => genre = g),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tags,
                  decoration: const InputDecoration(
                    labelText: '标签',
                    hintText: '用顿号分隔，最多 5 个，例如：热血、群像、复仇',
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: target,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '目标字数（可空）',
                          isDense: true,
                        ),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: cover,
                        decoration: const InputDecoration(
                          labelText: '封面图片路径（可空）',
                          isDense: true,
                        ),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: synopsis,
                  maxLines: 4,
                  minLines: 3,
                  decoration: const InputDecoration(labelText: '简介', isDense: true),
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final t = title.text.trim();
              if (t.isEmpty) {
                toast(ctx, '书名不能为空');
                return;
              }
              final tagList = tags.text
                  .split(RegExp(r'[、,，\s]+'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .take(5)
                  .toList();
              Navigator.pop(
                ctx,
                BookInfoResult(
                  title: t,
                  channel: channel,
                  genre: genre,
                  synopsis: synopsis.text.trim(),
                  tags: tagList,
                  targetWords: int.tryParse(target.text.trim()) ?? 0,
                  coverPath: cover.text.trim(),
                ),
              );
            },
            child: Text(book == null ? '创建' : '保存'),
          ),
        ],
      ),
    ),
  );
}
