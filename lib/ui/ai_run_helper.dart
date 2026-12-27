import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_client.dart';
import '../core/theme.dart';
import 'common.dart';
import 'settings_page.dart';

/// 读取剪贴板文本；为空时提示并返回 null。
Future<String?> readClipboardText(BuildContext context) async {
  ClipboardData? data;
  try {
    data = await Clipboard.getData(Clipboard.kTextPlain);
  } catch (_) {
    data = null;
  }
  final text = data?.text?.trim() ?? '';
  if (text.isEmpty) {
    if (context.mounted) toast(context, '剪贴板里没有文本，先把 AI 返回的内容复制下来');
    return null;
  }
  return text;
}

/// AI 协作各页回复区统一的操作按钮：
/// 主按钮「从剪贴板粘贴并解析」一步到位；次按钮「解析输入框里的内容」用于手动改完再解析。
class AiReplyActions extends StatelessWidget {
  const AiReplyActions({
    super.key,
    required this.busy,
    required this.controller,
    required this.onParse,
    this.parseLabel = '解析并写入',
  });

  final bool busy;
  final TextEditingController controller;
  final Future<void> Function() onParse;
  final String parseLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: busy ? null : onParse,
            icon: const Icon(Icons.fact_check_outlined, size: 16),
            label: Text(
              parseLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5),
            ),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(0, 38),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    final text = await readClipboardText(context);
                    if (text == null) return;
                    controller.text = text;
                    await onParse();
                  },
            icon: const Icon(Icons.content_paste_go_outlined, size: 16),
            label: const Text('从剪贴板粘贴', style: TextStyle(fontSize: 11.5)),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(0, 38),
            ),
          ),
        ),
      ],
    );
  }
}

/// 直接调用设置里配置的 AI 接口；边生成边显示，可随时取消。
/// 返回模型输出文本，未配置/取消/失败返回 null。
Future<String?> callAiDirect(BuildContext context, String prompt) async {
  final prefs = AppScope.read(context).prefs;
  if (prefs.aiBaseUrl.trim().isEmpty || prefs.aiModel.trim().isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('还没配置 AI 接口'),
        content: const Text(
          '离线也能用：复制或导出提示词给 AI，再把返回的 JSON 粘回来（「从剪贴板粘贴并解析」一步写入）。\n\n'
          '想一键直连：到「设置 → 排版与码字 → AI 接口」填兼容 OpenAI 协议的地址、密钥和模型名'
          '（本机 Ollama 也可以：http://127.0.0.1:11434/v1）。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsPage(section: 'typeset')),
              );
            },
            child: const Text('去配置'),
          ),
        ],
      ),
    );
    return null;
  }
  final token = AiCancelToken();
  final notifier = ValueNotifier<String>('');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AiStreamDialog(
      text: notifier,
      onCancel: token.cancel,
    ),
  );
  try {
    final out = await AiClient.chatStream(
      baseUrl: prefs.aiBaseUrl,
      apiKey: prefs.aiApiKey,
      model: prefs.aiModel,
      prompt: prompt,
      onDelta: (d) => notifier.value += d,
      cancel: token,
    );
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    return out;
  } on AiCancelledException {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    if (context.mounted) toast(context, '已取消 AI 生成');
    return null;
  } on AiClientException catch (e) {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('调用 AI 失败'),
          content: SingleChildScrollView(child: SelectableText(e.message)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好')),
          ],
        ),
      );
    }
    return null;
  } catch (e) {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    if (!token.cancelled && context.mounted) toast(context, '调用 AI 失败：$e');
    return null;
  }
}

/// 生成中的进度弹窗：实时显示已生成内容、字数和「取消生成」。
class _AiStreamDialog extends StatefulWidget {
  const _AiStreamDialog({required this.text, required this.onCancel});

  final ValueNotifier<String> text;
  final VoidCallback onCancel;

  @override
  State<_AiStreamDialog> createState() => _AiStreamDialogState();
}

class _AiStreamDialogState extends State<_AiStreamDialog> {
  final _scroll = ScrollController();

  void _onTextChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.text.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.text.removeListener(_onTextChanged);
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    final boxW = screenW < 620 ? (screenW - 110).clamp(220.0, 520.0) : 520.0;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.auto_awesome, size: 18, color: AppColors.accent),
            SizedBox(width: 8),
            Expanded(child: Text('AI 正在生成')),
          ],
        ),
        content: SizedBox(
          width: boxW,
          height: 320,
          child: ValueListenableBuilder<String>(
            valueListenable: widget.text,
            builder: (context, text, _) {
              final count = text.replaceAll(RegExp(r'\s'), '').length;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text.isEmpty
                        ? '正在连接 AI，等待第一段内容…'
                        : '已生成 $count 字 · 边生成边显示，可随时取消',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.paper,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.line, width: 0.7),
                      ),
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: text.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : SelectableText(
                                text,
                                style: const TextStyle(fontSize: 12.5, height: 1.65),
                              ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: widget.onCancel,
            child: const Text('取消生成'),
          ),
        ],
      ),
    );
  }
}

/// AI 返回 JSON 的手动粘贴框：默认收起（跟「给 AI 的内容」一样），点开才占地方。
/// 解析报错时会自动展开，让错误提示和粘贴内容都看得见。
class AiReplyBox extends StatefulWidget {
  const AiReplyBox({
    super.key,
    required this.controller,
    required this.hint,
    this.error,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final String? error;
  final ValueChanged<String>? onChanged;

  @override
  State<AiReplyBox> createState() => _AiReplyBoxState();
}

class _AiReplyBoxState extends State<AiReplyBox> {
  final _tile = ExpansibleController();

  @override
  void didUpdateWidget(covariant AiReplyBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    final e = widget.error ?? '';
    if (e.isNotEmpty && e != oldWidget.error) _tile.expand();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpansionTile(
            controller: _tile,
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            title: const Text(
              '点开手动粘贴 AI 返回的 JSON（也可直接点下面「从剪贴板粘贴并解析」）',
              style: TextStyle(fontSize: 11.5),
            ),
            children: [
              TextField(
                controller: widget.controller,
                minLines: 6,
                maxLines: null,
                onChanged: widget.onChanged,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5, height: 1.5),
              ),
            ],
          ),
          if (widget.error != null && widget.error!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                widget.error!,
                style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
              ),
            ),
        ],
      ),
    );
  }
}
