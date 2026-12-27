import 'dart:convert';
import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/txt_import.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'common.dart';

/// 导入 TXT：按章节标题自动拆分，导进指定卷。
/// Windows / 安卓统一用系统文件选择器，不需要手填路径。
class ImportPage extends StatefulWidget {
  const ImportPage({super.key, required this.book});

  final Book book;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  final _pasteCtrl = TextEditingController();
  PlatformFile? _pickedFile;
  String? get _pickedName => _pickedFile?.name;
  List<ImportedChapter> _chapters = const [];
  String _source = '';
  String? _error;
  bool _busy = false;
  late String _volumeId = widget.book.volumes.isEmpty ? '' : widget.book.volumes.first.id;

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['txt'],
      dialogTitle: '选择 TXT 文件',
    );
    if (f == null || !mounted) return;
    setState(() {
      _pickedFile = f;
      _error = null;
    });
  }

  Future<void> _readFile() async {
    final picked = _pickedFile;
    if (picked == null) {
      setState(() => _error = '先选择一个 TXT 文件');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await picked.readAsBytes();
      final text = _decode(bytes);
      if (text == null) {
        setState(() =>
            _error = '这个文件不是 UTF-8 编码。请用记事本另存为 UTF-8 后再导入。');
        return;
      }
      _apply(text, '文件 ${picked.name}');
    } catch (e) {
      setState(() => _error = '读取失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 只接受 UTF-8。GBK 需要整张码表，硬塞进来会让包体多几百 KB，
  /// 不如明确告诉用户转码，免得导进来一整屏乱码还以为软件坏了。
  String? _decode(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }

  void _parsePaste() {
    final text = _pasteCtrl.text;
    if (text.trim().isEmpty) {
      setState(() => _error = '粘贴框是空的');
      return;
    }
    _apply(text, '粘贴内容');
  }

  void _apply(String text, String source) {
    final chapters = splitChapters(text);
    setState(() {
      _chapters = chapters;
      _source = source;
      _error = chapters.isEmpty ? '没有解析出内容' : null;
    });
  }

  Future<void> _import() async {
    if (_chapters.isEmpty) return;
    final state = AppScope.read(context);
    final book = state.bookById(widget.book.id);
    if (book == null) {
      setState(() => _error = '作品已被删除');
      return;
    }
    var volumeId = _volumeId;
    if (volumeId.isEmpty) {
      final v = state.addVolume(book.id, '第${cnNum(book.volumes.length + 1)}卷');
      volumeId = v.id;
    }
    setState(() => _busy = true);
    final n = await state.importChapters(book, volumeId, _chapters);
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.pop(context);
    toast(context, '已导入 $n 章');
  }

  Future<void> _newVolume() async {
    final name = await promptText(
      context,
      title: '新卷名称',
      hint: '第${cnNum(widget.book.volumes.length + 1)}卷',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    final state = AppScope.read(context);
    final v = state.addVolume(widget.book.id, name.trim());
    setState(() => _volumeId = v.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final book = state.bookById(widget.book.id) ?? widget.book;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('导入 TXT')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
        children: [
          const Text(
            '按「第X章 / 楔子 / 番外 / 尾声」这类标题行自动分章。'
            '标题前面的书名页会保留成「开篇」，太短的则丢弃。',
            style: TextStyle(fontSize: 11.5, height: 1.7, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 14),
          _card(
            title: '从文件读取',
            child: Column(
              children: [
                InkWell(
                  onTap: _busy ? null : _pickFile,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.folder_open_outlined, size: 20, color: AppColors.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _pickedName ?? '点击选择 TXT 文件',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: _pickedName == null ? AppColors.inkSoft : AppColors.ink,
                            ),
                          ),
                        ),
                        if (_pickedName != null)
                          const Icon(Icons.check, size: 16, color: AppColors.accent),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Windows 与安卓均从系统选择器挑选；只支持 UTF-8，GBK 请先用记事本另存为 UTF-8。',
                    style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _busy ? null : _readFile,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      side: const BorderSide(color: AppColors.line),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: const Text('读取并解析', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _card(
            title: '或者直接粘贴',
            child: Column(
              children: [
                TextField(
                  controller: _pasteCtrl,
                  minLines: 4,
                  maxLines: null,
                  decoration: const InputDecoration(
                    hintText: '把整本书粘到这里……',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 12.5, height: 1.6),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _busy ? null : _parsePaste,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      side: const BorderSide(color: AppColors.line),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: const Text('解析粘贴内容', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: AppColors.danger.withValues(alpha: 0.25), width: 0.7),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, size: 15, color: AppColors.danger),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(_error!,
                        style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.danger)),
                  ),
                ],
              ),
            ),
          ],
          if (_chapters.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.fact_check_outlined, size: 16, color: AppColors.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          describeSplit(_chapters),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 22, top: 2),
                    child: Text('来源：$_source',
                        style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('导入到', style: TextStyle(fontSize: 12.5)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: book.volumes.any((v) => v.id == _volumeId) ? _volumeId : null,
                          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                          style: const TextStyle(fontSize: 12.5, color: AppColors.ink),
                          items: book.volumes
                              .map((v) => DropdownMenuItem(
                                    value: v.id,
                                    child: Text('${v.title}（${v.chapters.length} 章）',
                                        style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                          onChanged: (v) => setState(() => _volumeId = v ?? ''),
                          hint: const Text('选择卷', style: TextStyle(fontSize: 12.5)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: '新建卷',
                        onPressed: _newVolume,
                        icon: const Icon(Icons.add, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 190,
                    child: ListView.separated(
                      itemCount: _chapters.length,
                      separatorBuilder: (_, _) => const Divider(height: 12),
                      itemBuilder: (_, i) {
                        final c = _chapters[i];
                        return Row(
                          children: [
                            SizedBox(
                              width: 26,
                              child: Text('${i + 1}',
                                  style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                            ),
                            Expanded(
                              child: Text(c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12)),
                            ),
                            Text('${c.words} 字',
                                style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.download_done, size: 18),
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 13)),
                label: Text('导入 ${_chapters.length} 章', style: const TextStyle(fontSize: 13)),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '导入的字数不计入今日统计，避免把打卡数据刷成假的。',
              style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft, height: 1.6),
            ),
          ],
        ],
      ),
    );
  }

  Widget _card({required String title, required Widget child}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft, letterSpacing: 0.4)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}
