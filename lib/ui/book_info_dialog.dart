import 'dart:io';

import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../core/files.dart';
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
/// 新建 / 编辑作品信息：独立整页（不是弹窗）。
/// book == null 为新建，否则预填并编辑这本书。
class BookInfoPage extends StatefulWidget {
  const BookInfoPage({super.key, this.book});

  final Book? book;

  @override
  State<BookInfoPage> createState() => _BookInfoPageState();
}

class _BookInfoPageState extends State<BookInfoPage> {
  late final TextEditingController _title;
  late final TextEditingController _synopsis;
  late final TextEditingController _tags;
  final _target = TextEditingController();
  final _cover = TextEditingController();
  String _channel = '';
  String _genre = '';

  bool get _isNew => widget.book == null;

  @override
  void initState() {
    super.initState();
    final b = widget.book;
    _title = TextEditingController(text: b?.title ?? '');
    _synopsis = TextEditingController(text: b?.synopsis ?? '');
    _tags = TextEditingController(text: b == null ? '' : b.tags.join('、'));
    _target.text = (b?.targetWords ?? 0) > 0 ? '${b!.targetWords}' : '';
    _cover.text = b?.coverPath ?? '';
    _channel = b?.channel.trim() ?? '';
    _genre = b?.genre.trim() ?? '';
  }

  @override
  void dispose() {
    _title.dispose();
    _synopsis.dispose();
    _tags.dispose();
    _target.dispose();
    _cover.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _title.text.trim();
    if (t.isEmpty) {
      toast(context, '书名不能为空');
      return;
    }
    if (_channel.isEmpty) {
      toast(context, '请先选择频道（男频 / 女频 / 出版）');
      return;
    }
    if (_genre.isEmpty) {
      toast(context, '请先选择分类');
      return;
    }
    final tagList = _tags.text
        .split(RegExp(r'[、,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(5)
        .toList();
    Navigator.pop(
      context,
      BookInfoResult(
        title: t,
        channel: _channel,
        genre: _genre,
        synopsis: _synopsis.text.trim(),
        tags: tagList,
        targetWords: int.tryParse(_target.text.trim()) ?? 0,
        coverPath: _cover.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(_isNew ? '新建作品' : '作品信息'),
        actions: [
          TextButton(onPressed: _submit, child: Text(_isNew ? '创建' : '保存'))
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
        children: [
          Text(
            _isNew
                ? '先填好作品信息，创建后就能用 AI 开书：自动生成人物、设定和分章细纲。'
                : '修改作品信息后点保存即可生效。',
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '书名',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          const Text('频道（需要你选）',
              style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final c in bookChannels)
                ChoiceChip(
                  label: Text(c, style: const TextStyle(fontSize: 12.5)),
                  selected: _channel == c,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) => setState(() => _channel = c),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('分类（需要你选）',
              style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final g in bookGenres)
                ChoiceChip(
                  label: Text(g, style: const TextStyle(fontSize: 12.5)),
                  selected: _genre == g,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) => setState(() => _genre = g),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _tags,
            decoration: const InputDecoration(
              labelText: '标签',
              hintText: '用顿号分隔，最多 5 个，例如：热血、群像、复仇',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _target,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '目标字数（可空）',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Builder(builder: (_) {
                  final p = _cover.text.trim();
                  if (p.isNotEmpty && File(p).existsSync()) {
                    return Image.file(File(p), width: 40, height: 54, fit: BoxFit.cover);
                  }
                  return Container(
                    width: 40,
                    height: 54,
                    color: AppColors.accentSoft,
                    child: const Icon(Icons.image_outlined, size: 18, color: AppColors.accent),
                  );
                }),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  final path = await FilePick.pickImage(subdir: 'covers');
                  if (path == null || !mounted) return;
                  setState(() => _cover.text = path);
                },
                icon: const Icon(Icons.photo_library_outlined, size: 16),
                label: const Text('选择封面', style: TextStyle(fontSize: 12)),
              ),
              if (_cover.text.trim().isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _cover.clear()),
                  child: const Text('移除', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _synopsis,
            maxLines: 5,
            minLines: 4,
            decoration: const InputDecoration(
              labelText: '简介',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 12.5, height: 1.6),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _submit,
            icon: const Icon(Icons.check, size: 18),
            label: Text(_isNew ? '创建作品' : '保存修改'),
          ),
        ],
      ),
    );
  }
}
