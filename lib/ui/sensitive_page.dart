import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import 'common.dart';

/// 敏感词管理：只维护词表，不做全书扫描。
class SensitivePage extends StatefulWidget {
  const SensitivePage({super.key});

  @override
  State<SensitivePage> createState() => _SensitivePageState();
}

class _SensitivePageState extends State<SensitivePage> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: AppScope.read(context).sensitiveWords.join('\n'),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<String> get _words => _ctrl.text
      .split(RegExp(r'[\n,，、;；]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  Future<void> _save() async {
    final words = _words;
    await AppScope.read(context).saveSensitiveWords(words);
    if (!mounted) return;
    setState(() {});
    toast(context, '词表已保存（${words.length} 个）');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('敏感词管理'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '一行一个词，也支持顿号/逗号分隔。词表只存在本机，不参与同步。\n'
                '各平台尺度不同，建议按你投稿平台的规则自己维护。',
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft, height: 1.7),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: TextField(
                    controller: _ctrl,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '一行一个词',
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    style: const TextStyle(fontSize: 13.5, height: 1.7),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text('共 ${_words.length} 个词',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: const Text('保存词表'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
