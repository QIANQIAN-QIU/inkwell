import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/ai_client.dart';
import '../core/app_version.dart';
import '../core/theme.dart';
import '../core/fonts.dart';
import '../data/store.dart';
import '../data/lan_sync.dart';
import '../data/sync_service.dart';
import '../state/app_state.dart';
import 'common.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.section});

  /// null = 设置菜单；writing/typeset/data/about = 二级页
  final String? section;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _size = 0;
  int _backupCount = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    final size = await Store.totalSizeBytes();
    final n = await state.backupCount();
    if (!mounted) return;
    setState(() {
      _size = size;
      _backupCount = n;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (widget.section == null) return _menuPage(state);
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(_sectionTitle(widget.section!))),
      body: SafeArea(
        child: PageWidth(
          child: ListView(
          padding: const EdgeInsets.only(top: 4, bottom: 90),
          children: [
            if (widget.section == 'writing') _block('', [
              _tile(
                icon: Icons.palette_outlined,
                title: '写作底色',
                value: EditorPalette.byId(state.prefs.theme).label,
                onTap: () => _pickTheme(state),
              ),
              _tile(
                icon: Icons.format_list_numbered,
                title: '章节分组',
                value: '每 ${state.prefs.chapterGroupSize} 章一组',
                onTap: () => _pickChapterGroupSize(state),
              ),
              _tile(
                icon: Icons.history,
                title: '历史版本保留',
                value: '每章最多 ${state.prefs.historyMaxVersions} 份',
                onTap: () => _pickHistoryVersions(state),
              ),
              _tile(
                icon: Icons.font_download_outlined,
                title: '正文字体',
                value: _fontLabel(state),
                onTap: () => _pickFont(state),
              ),
              _switch(
                title: '打开章节跳到文末',
                subtitle: '每次写作从上一次停下的地方开始',
                value: state.prefs.jumpToLastPosition,
                onChanged: (v) =>
                    state.updatePrefs((p) => p.jumpToLastPosition = v),
              ),
              _switch(
                title: '标点计入字数',
                subtitle: '关闭后只统计汉字与英文单词',
                value: state.prefs.countPunctuation,
                onChanged: (v) => state.updatePrefs((p) => p.countPunctuation = v),
              ),
            ]),
            if (widget.section == 'typeset') _block('', [
              _switch(
                title: '自动配对标点',
                subtitle: '键入 “ （ 《 时自动补右半边',
                value: state.prefs.autoPairPunctuation,
                onChanged: (v) => state.updatePrefs((p) => p.autoPairPunctuation = v),
              ),
              _switch(
                title: '中英文之间加空格',
                subtitle: '「他说OK」→「他说 OK」',
                value: state.prefs.spaceBetweenCnEn,
                onChanged: (v) => state.updatePrefs((p) => p.spaceBetweenCnEn = v),
              ),
              _switch(
                title: '背景网格线',
                subtitle: '按行距画横线，接近稿纸',
                value: state.prefs.gridLines,
                onChanged: (v) => state.updatePrefs((p) => p.gridLines = v),
              ),
              _switch(
                title: '标记人物卡姓名',
                subtitle: '正文里的角色名加虚线下划线',
                value: state.prefs.autoMarkCards,
                onChanged: (v) => state.updatePrefs((p) => p.autoMarkCards = v),
              ),
              _tile(
                icon: Icons.gpp_maybe_outlined,
                title: '敏感词处理方式',
                value: switch (state.prefs.sensitiveMode) {
                  'mask' => '替换为等长＊',
                  'split' => '首字 + 分隔线',
                  _ => '只高亮，不改正文',
                },
                onTap: () => _pickSensitiveMode(state),
              ),
              _tile(
                icon: Icons.smart_toy_outlined,
                title: 'AI 接口（可选）',
                value: (state.prefs.aiBaseUrl.trim().isEmpty || state.prefs.aiModel.trim().isEmpty)
                    ? '未配置 · 仍可手动复制粘贴协作'
                    : '${state.prefs.aiModel.trim()} · ${state.prefs.aiBaseUrl.trim()}',
                onTap: () => _editAiConfig(state),
              ),
            ]),
            if (widget.section == 'data') _block('', [
              _tile(
                icon: Icons.storage_outlined,
                title: '本机占用',
                value: formatBytes(_size),
                onTap: _refresh,
              ),
              _tile(
                icon: Icons.folder_outlined,
                title: '数据目录',
                value: Store.root.path,
                onTap: () {
                  if (Platform.isWindows) {
                    Process.run('explorer', [Store.root.path]);
                  } else {
                    toast(context, Store.root.path);
                  }
                },
              ),
              _tile(
                icon: Icons.archive_outlined,
                title: '立即备份',
                value: '$_backupCount 个备份',
                onTap: () async {
                  await state.backupNow();
                  await _refresh();
                  if (!context.mounted) return;
                  toast(context, '已生成本地备份');
                },
              ),
              _tile(
                icon: Icons.restore,
                title: '从备份恢复',
                value: '选一个本地备份',
                onTap: _showBackups,
              ),
            ]),
            if (widget.section == 'data') _SyncBlock(onChanged: _refresh),
            if (widget.section == 'about') _block('', [
              _tile(
                icon: Icons.info_outline,
                title: '版本',
                value: appVersionLabel,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('版本信息'),
                    content: Text(
                      '墨匣 $appVersion\n构建号：$appBuild',
                      style: const TextStyle(fontSize: 13, height: 1.7),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好')),
                    ],
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  '墨匣 · 本地优先的小说写作工具\n'
                  '正文按章分文件存储，不依赖账号即可写作。同步走标准 WebDAV，'
                  '你可以把书稿放在坚果云、群晖或自己的 Nextcloud 上，不经过第三方服务器。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
              ),
            ]),
          ],
        ),
        ),
      ),
    );
  }

  String _sectionTitle(String key) => switch (key) {
        'writing' => '写作默认',
        'typeset' => '排版与码字',
        'data' => '数据与同步',
        'about' => '关于',
        _ => '设置',
      };

  Widget _menuPage(AppState state) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: PageWidth(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 90),
            children: [
              const PageHeader(title: '设置', subtitle: '写作偏好与本机数据'),
              _entry(
                icon: Icons.edit_note,
                title: '写作默认',
                subtitle: '底色、字号、行距、正文字体',
                section: 'writing',
              ),
              _entry(
                icon: Icons.format_line_spacing,
                title: '排版与码字',
                subtitle: '标点、网格、敏感词与排版',
                section: 'typeset',
              ),
              _entry(
                icon: Icons.cloud_sync_outlined,
                title: '数据与同步',
                subtitle: '本机占用、备份恢复、WebDAV 同步',
                section: 'data',
              ),
              _entry(
                icon: Icons.info_outline,
                title: '关于',
                subtitle: '版本信息与数据存放说明',
                section: 'about',
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(22, 18, 22, 0),
                child: Text(
                  '所有设置只影响本机，不会上传。',
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _entry({
    required IconData icon,
    required String title,
    required String subtitle,
    required String section,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SettingsPage(section: section)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: AppColors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 21, color: AppColors.accent),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
          ],
        ),
      ),
    );
  }

  Widget _block(String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.inkSoft, letterSpacing: 0.6)),
            ),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  Widget _tile({required IconData icon, required String title, String? value, required VoidCallback onTap}) {
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 19, color: AppColors.accent),
      title: Text(title, style: const TextStyle(fontSize: 13.5)),
      subtitle: value == null
          ? null
          : Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
      trailing: const Icon(Icons.chevron_right, size: 17, color: AppColors.inkSoft),
      onTap: onTap,
    );
  }

  Widget _switch({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile.adaptive(
      dense: true,
      title: Text(title, style: const TextStyle(fontSize: 13.5)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
      value: value,
      activeThumbColor: AppColors.accent,
      onChanged: onChanged,
    );
  }

  Future<void> _pickSensitiveMode(AppState state) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('只高亮，不改正文'),
              subtitle: const Text('最安全，导出时保留原词'),
              trailing: state.prefs.sensitiveMode == 'highlight' ? const Icon(Icons.check, size: 18, color: AppColors.accent) : null,
              onTap: () => Navigator.pop(ctx, 'highlight'),
            ),
            ListTile(
              title: const Text('替换为等长 ＊'),
              subtitle: const Text('保持字数不变，适合直接发平台'),
              trailing: state.prefs.sensitiveMode == 'mask' ? const Icon(Icons.check, size: 18, color: AppColors.accent) : null,
              onTap: () => Navigator.pop(ctx, 'mask'),
            ),
            ListTile(
              title: const Text('加分隔线'),
              subtitle: const Text('「霸气」→「霸·」，保留可读性'),
              trailing: state.prefs.sensitiveMode == 'split' ? const Icon(Icons.check, size: 18, color: AppColors.accent) : null,
              onTap: () => Navigator.pop(ctx, 'split'),
            ),
          ],
        ),
      ),
    );
    if (pick == null) return;
    await state.updatePrefs((p) => p.sensitiveMode = pick);
  }

  void _pickTheme(AppState state) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: EditorPalette.all
              .map((p) => ListTile(
                    leading: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: p.bg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: p.divider),
                      ),
                    ),
                    title: Text(p.label, style: const TextStyle(fontSize: 13.5)),
                    trailing: state.prefs.theme == p.id
                        ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                        : null,
                    onTap: () {
                      state.updatePrefs((x) => x.theme = p.id);
                      Navigator.pop(ctx);
                    },
                  ))
              .toList(),
        ),
      ),
    );
  }

  void _pickHistoryVersions(AppState state) {
    final ctrl = TextEditingController(
      text: '${state.prefs.historyMaxVersions}',
    );
    showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('历史版本保留份数'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '每章最多保留（1~9999）',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              final n = int.tryParse(ctrl.text.trim());
              if (n == null || n < 1 || n > 9999) {
                toast(ctx, '请输入 1~9999 之间的数字');
                return;
              }
              Navigator.pop(ctx, n);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ).then((v) {
      if (v != null) state.updatePrefs((p) => p.historyMaxVersions = v);
    });
  }

  Future<void> _editAiConfig(AppState state) async {
    final base = TextEditingController(text: state.prefs.aiBaseUrl);
    final key = TextEditingController(text: state.prefs.aiApiKey);
    final model = TextEditingController(text: state.prefs.aiModel);
    String status = '';
    var testing = false;
    var okStatus = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          Future<void> runTest() async {
            if (testing) return;
            final b = base.text.trim();
            final m = model.text.trim();
            if (b.isEmpty || m.isEmpty) {
              setDlg(() {
                status = '先填接口地址和模型名';
                okStatus = false;
              });
              return;
            }
            setDlg(() {
              testing = true;
              status = '正在连接…';
              okStatus = false;
            });
            try {
              final out = await AiClient.chat(
                baseUrl: b,
                apiKey: key.text.trim(),
                model: m,
                prompt: '只回复两个字：正常',
                timeoutSeconds: 30,
              );
              if (!ctx.mounted) return;
              final brief = out.trim().replaceAll(RegExp(r'\s+'), ' ');
              setDlg(() {
                testing = false;
                okStatus = true;
                status = '连接成功：${brief.length > 30 ? '${brief.substring(0, 30)}…' : brief}';
              });
            } on AiClientException catch (e) {
              if (!ctx.mounted) return;
              setDlg(() {
                testing = false;
                okStatus = false;
                status = '连接失败：${e.message}';
              });
            } catch (e) {
              if (!ctx.mounted) return;
              setDlg(() {
                testing = false;
                okStatus = false;
                status = '连接失败：$e';
              });
            }
          }

          return AlertDialog(
            title: const Text('AI 接口（可选）'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '只支持 OpenAI 兼容的 chat/completions 接口。不填也能用：AI 协作页复制/导出提示词，'
                      '再把返回 JSON 粘回来即可。密钥只保存在本机 prefs.json。',
                      style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
                    ),
                    const SizedBox(height: 10),
                    const Text('常用预设（点了自动填地址和模型，密钥另填）：',
                        style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final p in const [
                          ('DeepSeek', 'https://api.deepseek.com/v1', 'deepseek-chat'),
                          ('通义千问', 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'qwen-plus'),
                          ('本机 Ollama', 'http://127.0.0.1:11434/v1', 'llama3.1'),
                        ])
                          ActionChip(
                            label: Text(p.$1, style: const TextStyle(fontSize: 11.5)),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onPressed: testing
                                ? null
                                : () {
                                    base.text = p.$2;
                                    model.text = p.$3;
                                    setDlg(() {});
                                  },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: base,
                      decoration: const InputDecoration(
                        labelText: '接口地址（Base URL / v1）',
                        hintText: 'https://api.deepseek.com/v1',
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: key,
                      decoration: const InputDecoration(
                        labelText: 'API Key（本机模型可留空）',
                        isDense: true,
                      ),
                      obscureText: true,
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: model,
                      decoration: const InputDecoration(
                        labelText: '模型名',
                        hintText: '如 deepseek-chat / qwen-plus / llama3.1',
                        isDense: true,
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: testing ? null : runTest,
                          icon: testing
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.wifi_tethering_outlined, size: 17),
                          label: Text(testing ? '测试中…' : '测试连接',
                              style: const TextStyle(fontSize: 12.5)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            status.isEmpty ? '保存前可以先测一下通不通' : status,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.5,
                              color: status.isEmpty
                                  ? AppColors.inkSoft
                                  : (okStatus
                                      ? AppColors.accent
                                      : (status.startsWith('正在连接') ? AppColors.inkSoft : AppColors.danger)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
              TextButton(
                onPressed: () {
                  base.text = '';
                  key.text = '';
                  model.text = '';
                  setDlg(() {});
                },
                child: const Text('清空'),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      await state.updatePrefs((p) {
        p.aiBaseUrl = base.text.trim();
        p.aiApiKey = key.text.trim();
        p.aiModel = model.text.trim();
      });
      if (mounted) toast(context, '已保存 AI 接口配置');
    }
  }

  void _pickChapterGroupSize(AppState state) {
    showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('每多少章为一组'),
        children: [
          for (final n in const [10, 20, 30, 50, 100, 200])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, n),
              child: Row(
                children: [
                  Expanded(child: Text('$n 章')),
                  if (state.prefs.chapterGroupSize == n)
                    const Icon(Icons.check, size: 18, color: AppColors.accent),
                ],
              ),
            ),
        ],
      ),
    ).then((v) {
      if (v != null) state.updatePrefs((p) => p.chapterGroupSize = v);
    });
  }

  String _fontLabel(AppState state) {
    final f = state.prefs.fontFamily;
    if (f.isEmpty || f == 'PuHuiTi') return '阿里普惠体（内置）';
    final builtIn = builtInFontLabel(f);
    if (builtIn.isNotEmpty) return builtIn;
    for (final e in state.prefs.importedFonts) {
      if (e['family'] == f) return '${e['name']}（已导入）';
    }
    return '阿里普惠体（内置）';
  }

  Future<void> _pickFont(AppState state) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('正文字体', style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            ),
            ListTile(
              title: const Text('阿里普惠体（内置）',
                  style: TextStyle(fontSize: 14, fontFamily: 'PuHuiTi')),
              trailing: state.prefs.fontFamily == 'PuHuiTi'
                  ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                  : null,
              onTap: () => Navigator.pop(ctx, 'PuHuiTi'),
            ),
            for (final f in kBuiltInFonts.skip(1))
              ListTile(
                title: Text(f.$1,
                    style: TextStyle(fontSize: 14, fontFamily: resolveFontFamily(f.$2))),
                trailing: state.prefs.fontFamily == f.$2
                    ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, f.$2),
              ),
            for (final f in state.prefs.importedFonts)
              ListTile(
                title: Text('${f['name']}',
                    style: TextStyle(fontSize: 14, fontFamily: f['family'])),
                subtitle: const Text('用户导入', style: TextStyle(fontSize: 10.5)),
                trailing: state.prefs.fontFamily == f['family']
                    ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, f['family']),
              ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.add, size: 19),
              title: const Text('导入字体文件', style: TextStyle(fontSize: 13.5)),
              subtitle: const Text('支持 .ttf / .otf，导入后可长期使用',
                  style: TextStyle(fontSize: 10.5)),
              onTap: () => Navigator.pop(ctx, '__import__'),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
    if (pick == null) return;
    if (pick == '__import__') {
      final name = await state.importFontFromPicker();
      if (!mounted) return;
      toast(context, name == null ? '没有导入字体' : '已导入：$name');
      return;
    }
    await state.updatePrefs((p) => p.fontFamily = pick);
  }

  Future<void> _showBackups() async {
    final state = AppScope.read(context);
    final list = await state.backups();
    if (!mounted) return;
    if (list.isEmpty) {
      toast(context, '还没有备份，先点「立即备份」');
      return;
    }
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('选择要恢复的备份', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final f = list[i];
                    final name = f.path.split(Platform.pathSeparator).last;
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.archive_outlined, size: 18),
                      title: Text(name, style: const TextStyle(fontSize: 12.5)),
                      subtitle: Text(formatBytes(f.lengthSync()),
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                      onTap: () async {
                        Navigator.pop(ctx);
                        final ok = await confirm(
                          this.context,
                          title: '用这个备份覆盖当前数据？',
                          message: '当前数据会先自动备份一份，然后被替换。',
                          confirm: '恢复',
                          danger: true,
                        );
                        if (!ok) return;
                        await state.restoreFromFile(f);
                        await _refresh();
                        if (mounted) toast(this.context, '已恢复');
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- 同步 ----------------

/// 局域网直连面板：双端都能开服务，也都能连别人。
class _LanSyncPanel extends StatefulWidget {
  const _LanSyncPanel({required this.onChanged});

  final VoidCallback onChanged;

  @override
  State<_LanSyncPanel> createState() => _LanSyncPanelState();
}

class _LanSyncPanelState extends State<_LanSyncPanel> {
  late final TextEditingController _url;
  List<String> _ips = [];
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: AppScope.read(context).sync.url);
    _loadIps();
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _loadIps() async {
    final ips = await LanSyncServer.localIps();
    if (mounted) setState(() => _ips = ips);
  }

  Future<void> _toggleServer() async {
    final state = AppScope.read(context);
    if (state.lanServerRunning) {
      await state.stopLanServer();
      if (mounted) toast(context, '已关闭本机同步服务');
    } else {
      setState(() => _starting = true);
      await state.startLanServer();
      if (mounted) setState(() => _starting = false);
      if (mounted) toast(context, '同步服务已开启，把下面的地址告诉另一台设备');
    }
    widget.onChanged();
  }

  Future<void> _saveUrl() async {
    final state = AppScope.read(context);
    state.sync.url = _url.text.trim();
    await state.saveSyncConfig(state.sync);
  }

  Future<void> _run(Future<void> Function(AppState) action) async {
    final state = AppScope.read(context);
    if (state.syncing) return;
    await _saveUrl();
    await action(state);
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  /// 上传 = 把本机快照合并进对方设备，并显示真实上传大小。
  Future<void> _push() async {
    await _run((s) async {
      final r = await s.syncPush();
      if (mounted) toast(context, r.message);
    });
  }

  /// 下载 = 把对方快照合并进本机：两边独有的书都保留，
  /// 同名的书以对方为准更新。动手前先备份，不满意可回滚。
  Future<void> _pull() async {
    final ok = await confirm(
      context,
      title: '合并对方数据到本机？',
      message: '两边独有的书都会保留，同名（重复）的书以对方版本为准更新。\n'
          '本机数据会先自动备份一份，可从「设置 → 数据 → 从备份恢复」找回。',
      confirm: '合并下载',
    );
    if (!ok) return;
    await _run((s) async {
      final r = await s.syncPull();
      if (mounted) toast(context, r.message);
    });
  }

  /// 智能同步：先确认再执行。合并语义下不会删书。
  Future<void> _smartSync() async {
    final ok = await confirm(
      context,
      title: '开始智能同步？',
      message: '自动判断上传或下载。同步采用合并方式：两边独有的书都保留，'
          '同名的书以对方版本为准更新，不会删书。',
      confirm: '继续',
    );
    if (!ok) return;
    await _run((s) => s.syncSmart());
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.sync;
    final running = state.lanServerRunning;
    final port = state.lanServer?.boundPort ?? 8765;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.wifi_tethering, size: 17, color: AppColors.accent),
              const SizedBox(width: 6),
              const Text('局域网直连',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _starting ? null : _toggleServer,
                icon: Icon(running ? Icons.stop_circle_outlined : Icons.play_arrow_rounded,
                    size: 16),
                label: Text(running ? '关闭服务' : '开启服务',
                    style: const TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            running
                ? '服务已开启，另一台设备填下面任一地址（端口 $port）：\n${_ips.map((ip) => 'http://$ip:$port').join('\n')}'
                : '在任意一台设备上开启服务，另一台填它的地址即可同步。手机/平板都支持开服务。',
            style: const TextStyle(fontSize: 11, height: 1.6, color: AppColors.inkSoft),
          ),
          if (Platform.isAndroid)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '安卓开服务时请保持墨匣在前台；切后台久了系统可能限制网络导致服务中断。',
                style: TextStyle(fontSize: 10.5, height: 1.5, color: AppColors.inkSoft),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Windows 开服务后可长期后台运行，适合作同步中心。',
                style: TextStyle(fontSize: 10.5, height: 1.5, color: AppColors.inkSoft),
              ),
            ),
          const SizedBox(height: 10),
          TextField(
            controller: _url,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '对方服务器地址',
              hintText: 'http://192.168.1.5:8765',
              isDense: true,
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _run((s) => s.testSync()),
                  icon: const Icon(Icons.wifi_tethering_outlined, size: 15),
                  label: const Text('测试', style: TextStyle(fontSize: 11.5)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _push,
                  icon: const Icon(Icons.upload_outlined, size: 15),
                  label: const Text('上传', style: TextStyle(fontSize: 11.5)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _pull,
                  icon: const Icon(Icons.download_outlined, size: 15),
                  label: const Text('下载', style: TextStyle(fontSize: 11.5)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: _smartSync,
              icon: const Icon(Icons.sync, size: 16),
              label: const Text('智能同步（自动判断上传/下载）', style: TextStyle(fontSize: 12)),
            ),
          ),
          if (c.lastResult.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(c.lastResult,
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.5)),
          ],
        ],
      ),
    );
  }
}

class _SyncBlock extends StatefulWidget {
  const _SyncBlock({required this.onChanged});

  final VoidCallback onChanged;

  @override
  State<_SyncBlock> createState() => _SyncBlockState();
}

class _SyncBlockState extends State<_SyncBlock> {
  late final TextEditingController _url;
  late final TextEditingController _user;
  late final TextEditingController _token;
  bool _showConfig = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    final c = AppScope.read(context).sync;
    _url = TextEditingController(text: c.url);
    _user = TextEditingController(text: c.user);
    _token = TextEditingController(text: c.token);
    // 没配过的人一进来就该看见该填什么，而不是先点开一个小三角
    _showConfig = !c.configured;
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<AppState> _save() async {
    final state = AppScope.read(context);
    final c = state.sync
      ..url = _url.text.trim()
      ..user = _user.text.trim()
      ..token = _token.text.trim();
    await state.saveSyncConfig(c);
    return state;
  }

  Future<void> _run(Future<void> Function(AppState) action) async {
    if (AppScope.read(context).syncing) return;
    final state = await _save();
    await action(state);
    if (!mounted) return;
    setState(() => _message = state.sync.lastResult);
    widget.onChanged();
  }

  Future<void> _test() => _run((s) async {
        final r = await s.testSync();
        if (!mounted) return;
        if (r.ok) {
          toast(context, r.message);
        } else {
          toast(context, r.message);
        }
      });

  Future<void> _smart() async {
    if (AppScope.read(context).syncing) return;
    final state = await _save();
    final choice = await state.syncSmart();
    if (!mounted) return;

    if (choice.needsChoice) {
      final pick = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('两边都改过了'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '云端和本机在上次同步后都有新内容。整包同步只能选一边，另一边的改动会进本机备份。',
                style: TextStyle(fontSize: 12.5, height: 1.7, color: AppColors.inkSoft),
              ),
              if (choice.remote != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.paper,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.line, width: 0.6),
                  ),
                  child: Text(
                    '云端：${choice.remote!.deviceName} · ${_fmtTime(choice.remote!.at.toIso8601String())}\n'
                    '${choice.remote!.summary}',
                    style: const TextStyle(fontSize: 11.5, height: 1.7, color: AppColors.inkSoft),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('先不处理')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'pull'),
              child: const Text('合并云端到本机'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'push'),
              child: const Text('合并本机到云端'),
            ),
          ],
        ),
      );
      if (pick == 'push') {
        await state.syncPush();
      } else if (pick == 'pull') {
        if (!mounted) return;
        final ok = await confirm(
          context,
          title: '确认合并云端到本机？',
          message: '两边独有的书都保留，同名的书以云端版本为准更新，不会删书。本机数据会先自动备份。',
          confirm: '合并下载',
        );
        if (!ok) return;
        await state.syncPull();
      }
    } else {
      final r = choice.result;
      if (r != null) toast(context, r.message);
    }
    if (!mounted) return;
    setState(() => _message = state.sync.lastResult);
    widget.onChanged();
  }

  Future<void> _push() => _run((s) async {
        final r = await s.syncPush();
        if (mounted) toast(context, r.message);
      });

  Future<void> _pull() async {
    final ok = await confirm(
      context,
      title: '合并云端数据到本机？',
      message: '两边独有的书都会保留，同名的书以云端版本为准更新，不会删书。\n'
          '本机数据会先自动备份一份，可从备份恢复。',
      confirm: '合并下载',
    );
    if (!ok) return;
    await _run((s) async {
      final r = await s.syncPull();
      if (mounted) toast(context, r.message);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = state.sync;
    final progress = state.syncProgress;
    final busy = state.syncing;
    final remoteAt = DateTime.tryParse(c.remoteAt);

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Row(
              children: [
                const Text('同步',
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft, letterSpacing: 0.6)),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.accentSoft,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(c.lanMode ? '局域网' : 'WebDAV',
                      style: const TextStyle(fontSize: 9.5, color: AppColors.accent, height: 1.5)),
                ),
                const Spacer(),
                if (c.enabled && c.configured)
                  Row(
                    children: [
                      Icon(
                        c.lastResult.contains('失败') ? Icons.error_outline : Icons.cloud_done_outlined,
                        size: 13,
                        color: c.lastResult.contains('失败') ? AppColors.danger : AppColors.ok,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        c.lastSyncAt.isEmpty ? '待首次同步' : '已同步 ${_ago(c.lastSyncAt)}',
                        style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('WebDAV 云同步', style: TextStyle(fontSize: 11.5))),
              ButtonSegment(value: true, label: Text('局域网直连', style: TextStyle(fontSize: 11.5))),
            ],
            selected: {c.lanMode},
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onSelectionChanged: busy
                ? null
                : (v) {
                    state.setSyncMode(v.first);
                    widget.onChanged();
                  },
          ),
          const SizedBox(height: 10),
          if (c.lanMode) _LanSyncPanel(onChanged: widget.onChanged),
          if (!c.lanMode)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '书稿同步到你自己的 WebDAV 目录（坚果云、群晖、Nextcloud 都行），'
                  '不经过任何第三方服务器。地址与账号只存在本机。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.65),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text('启用同步', style: const TextStyle(fontSize: 13.5)),
                    ),
                    Switch.adaptive(
                      value: c.enabled && c.configured,
                      activeThumbColor: AppColors.accent,
                      onChanged: busy
                          ? null
                          : (v) async {
                              if (v && !c.configured) {
                                setState(() => _showConfig = true);
                                toast(context, '先把地址、账号、应用密码填完整');
                                return;
                              }
                              final st = await _save();
                              final cfg = st.sync..enabled = v;
                              await st.saveSyncConfig(cfg);
                              widget.onChanged();
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(
                      child: Text('自动上传', style: const TextStyle(fontSize: 13.5)),
                    ),
                    Switch.adaptive(
                      value: c.autoSync,
                      activeThumbColor: AppColors.accent,
                      onChanged: busy
                          ? null
                          : (v) async {
                              final st = await _save();
                              final cfg = st.sync..autoSync = v;
                              await st.saveSyncConfig(cfg);
                              widget.onChanged();
                            },
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 0, bottom: 4),
                  child: Text(
                    '自动上传只在切后台或每 10 分钟检查一次，且只上传不下载 —— 不会在你写作时偷偷换掉正文。',
                    style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft, height: 1.55),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() => _showConfig = !_showConfig),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(_showConfig ? Icons.expand_less : Icons.expand_more,
                            size: 17, color: AppColors.inkSoft),
                        const SizedBox(width: 4),
                        const Text('服务器配置',
                            style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                        const SizedBox(width: 6),
                        Text(
                          c.configured ? c.host : '未填写',
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showConfig) ...[
                  const SizedBox(height: 4),
                  TextField(
                    controller: _url,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'https://dav.jianguoyun.com/dav/墨匣/',
                      helperText: '必须以 http(s):// 开头，指向一个已存在的目录',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 12.5),
                    onChanged: (_) {
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _user,
                          enabled: !busy,
                          decoration: const InputDecoration(labelText: '账号', isDense: true),
                          style: const TextStyle(fontSize: 12.5),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _token,
                          enabled: !busy,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: '应用密码',
                            helperText: '坚果云：账户信息 → 安全选项 → 添加应用',
                            isDense: true,
                          ),
                          style: const TextStyle(fontSize: 12.5),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.devices_outlined, size: 14, color: AppColors.inkSoft),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '设备 ${generateDeviceName()} · ${_shortId(c.deviceId)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                        ),
                      ),
                      const Text('用于判断哪台设备传的快照',
                          style: TextStyle(fontSize: 10, color: AppColors.inkSoft)),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                if (busy) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: progress.ratio == 0 ? null : progress.ratio,
                      minHeight: 4,
                      backgroundColor: AppColors.line,
                      valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${progress.stage.label}${progress.message.isEmpty ? '' : ' · ${progress.message}'}',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
                        ),
                      ),
                      TextButton(
                        onPressed: state.cancelSync,
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('取消', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy ? null : _test,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.accent,
                          side: const BorderSide(color: AppColors.line),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('测试连接', style: TextStyle(fontSize: 12.5)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: busy ? null : _smart,
                        icon: const Icon(Icons.sync, size: 16),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        label: const Text('立即同步', style: TextStyle(fontSize: 12.5)),
                      ),
                    ),
                  ],
                ),
                if (!busy) ...[
                  const SizedBox(height: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _push,
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: const Text('合并上传', style: TextStyle(fontSize: 11.5)),
                      ),
                      Text(
                        '·',
                        style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
                      ),
                      TextButton(
                        onPressed: _pull,
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: const Text('云端合并到本机', style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                ],
                if (remoteAt != null || c.remoteWords > 0) ...[
                  const SizedBox(height: 4),
                  _metaRow(
                    Icons.cloud_outlined,
                    '云端快照',
                    remoteAt == null
                        ? '未知时间'
                        : '${_fmtTime(c.remoteAt)} · ${c.remoteBooks} 部 / ${c.remoteWords} 字',
                  ),
                ],
                if (_message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_message,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.5)),
                ],
                if (state.syncHistory.records.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  const Text('最近记录',
                      style: TextStyle(fontSize: 11, color: AppColors.inkSoft, letterSpacing: 0.4)),
                  const SizedBox(height: 4),
                  ...state.syncHistory.records.take(5).map(
                        (r) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Icon(
                                r.ok ? Icons.check_circle_outline : Icons.error_outline,
                                size: 13,
                                color: r.ok ? AppColors.ok : AppColors.danger,
                              ),
                              const SizedBox(width: 6),
                              Text('${r.directionLabel} · ${_fmtTime(r.at.toIso8601String())}',
                                  style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  r.message,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.paper,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.6),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, size: 15, color: AppColors.inkSoft),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '同步按书合并：两边各自独有的书都会保留，不会删书；同名的书以对方版本更新。'
                        '同一章若两边都改过，以对方版本为准，另一边可在备份里找回。'
                        '封面、人物、设定、大纲都会一起同步；章节历史、草稿、回收站只留在本机。',
                        style: TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.6),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lock_outline, size: 15, color: AppColors.inkSoft),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '应用密码按 WebDAV 标准以 Basic Auth 发送，会明文保存在本机 sync.json 里。'
                        '请使用服务商提供的「应用密码」，不要填登录密码。',
                        style: TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.6),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 13, color: AppColors.inkSoft),
        const SizedBox(width: 5),
        Text('$label · ', style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
          ),
        ),
      ],
    );
  }

  String _shortId(String id) =>
      id.length <= 8 ? (id.isEmpty ? '未生成' : id) : id.substring(0, 8);

  String _ago(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  String _fmtTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.month}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}
