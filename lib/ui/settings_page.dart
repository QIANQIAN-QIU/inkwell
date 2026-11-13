import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../data/store.dart';
import '../data/sync_service.dart';
import '../state/app_state.dart';
import 'common.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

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
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            const PageHeader(title: '设置', subtitle: '写作偏好与本机数据'),
            _block('写作默认', [
              _tile(
                icon: Icons.palette_outlined,
                title: '写作底色',
                value: EditorPalette.byId(state.prefs.theme).label,
                onTap: () => _pickTheme(state),
              ),
              _tile(
                icon: Icons.format_size,
                title: '正文字号',
                value: '${state.prefs.fontSize.round()}',
                onTap: () => _pickFontSize(state),
              ),
              _tile(
                icon: Icons.format_line_spacing,
                title: '行距',
                value: state.prefs.lineHeight.toStringAsFixed(1),
                onTap: () => _pickLineHeight(state),
              ),
              _tile(
                icon: Icons.font_download_outlined,
                title: '正文字体',
                value: EditorFonts.options
                    .firstWhere((e) => e.key == state.prefs.fontFamily,
                        orElse: () => const MapEntry('PuHuiTi', '普惠体'))
                    .value,
                onTap: () => _pickFont(state),
              ),
              _switch(
                title: '段首自动缩进',
                subtitle: '回车换段时自动补两个全角空格',
                value: state.prefs.autoIndent,
                onChanged: (v) => state.updatePrefs((p) => p.autoIndent = v),
              ),
              _switch(
                title: '打字机模式',
                subtitle: '输入时光标所在行保持在屏幕中部',
                value: state.prefs.typewriter,
                onChanged: (v) => state.updatePrefs((p) => p.typewriter = v),
              ),
              _switch(
                title: '标点计入字数',
                subtitle: '关闭后只统计汉字与英文单词',
                value: state.prefs.countPunctuation,
                onChanged: (v) => state.updatePrefs((p) => p.countPunctuation = v),
              ),
            ]),
            _block('数据', [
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
            _SyncBlock(onChanged: _refresh),
            _block('关于', [
              _tile(
                icon: Icons.info_outline,
                title: '版本',
                value: '1.0.0',
                onTap: () {},
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Text(
                  '墨匣 · 本地优先的小说写作工具\n'
                  '正文按章分文件存储，不依赖账号即可写作。同步为预留能力：链路已就绪、服务端未接入，'
                  '本版本不会向任何服务器上传内容。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
              ),
            ]),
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
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text(title, style: const TextStyle(fontSize: 12, color: AppColors.inkSoft, letterSpacing: 0.6)),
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

  void _pickFontSize(AppState state) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [14, 16, 18, 20, 22, 24, 28]
              .map((s) => ListTile(
                    title: Text('$s 号', style: const TextStyle(fontSize: 13.5)),
                    trailing: state.prefs.fontSize.round() == s
                        ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                        : null,
                    onTap: () {
                      state.updatePrefs((x) => x.fontSize = s.toDouble());
                      Navigator.pop(ctx);
                    },
                  ))
              .toList(),
        ),
      ),
    );
  }

  void _pickFont(AppState state) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: EditorFonts.options
              .map((e) => ListTile(
                    title: Text(e.value,
                        style: TextStyle(fontSize: 14, fontFamily: e.key.isEmpty ? null : e.key)),
                    trailing: state.prefs.fontFamily == e.key
                        ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                        : null,
                    onTap: () {
                      state.updatePrefs((x) => x.fontFamily = e.key);
                      Navigator.pop(ctx);
                    },
                  ))
              .toList(),
        ),
      ),
    );
  }

  void _pickLineHeight(AppState state) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [1.5, 1.7, 1.9, 2.1, 2.4]
              .map((s) => ListTile(
                    title: Text('行距 $s', style: const TextStyle(fontSize: 13.5)),
                    trailing: state.prefs.lineHeight == s
                        ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                        : null,
                    onTap: () {
                      state.updatePrefs((x) => x.lineHeight = s);
                      Navigator.pop(ctx);
                    },
                  ))
              .toList(),
        ),
      ),
    );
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
  bool _showAdvanced = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    final c = AppScope.read(context).sync;
    _url = TextEditingController(text: c.url);
    _user = TextEditingController(text: c.user);
    _token = TextEditingController(text: c.token);
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _save(AppState state) async {
    final c = state.sync
      ..url = _url.text.trim()
      ..user = _user.text.trim()
      ..token = _token.text.trim();
    await state.saveSyncConfig(c);
  }

  Future<void> _run(Future<SyncResult> Function(AppState) action) async {
    if (AppScope.read(context).syncing) return;
    final state = AppScope.read(context);
    await _save(state);
    final r = await action(state);
    if (!mounted) return;
    setState(() => _message = r.message);
    widget.onChanged();
    if (!r.ok) {
      toast(context, r.message);
    } else if (r.demo) {
      toast(context, '演示流程已完成（未联网）');
    } else {
      toast(context, r.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final progress = state.syncProgress;
    final busy = state.syncing;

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
                  child: const Text('预留',
                      style: TextStyle(fontSize: 9.5, color: AppColors.accent, height: 1.5)),
                ),
              ],
            ),
          ),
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
                  '本版本所有书稿只存在本机，不依赖账号即可写作。'
                  '同步链路（配置校验 → 打包 → 传输 → 落盘）已打通，服务端尚未接入，'
                  '当前按钮只会走一遍流程演示，不会上传任何内容。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.65),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text('启用同步',
                          style: const TextStyle(fontSize: 13.5, color: AppColors.ink)),
                    ),
                    Switch.adaptive(
                      value: state.sync.enabled && _url.text.trim().isNotEmpty,
                      activeThumbColor: AppColors.accent,
                      onChanged: busy
                          ? null
                          : (v) async {
                              if (v && _url.text.trim().isEmpty) {
                                setState(() => _showAdvanced = true);
                                toast(context, '先填写服务器地址');
                                return;
                              }
                              await _save(state);
                              final c = state.sync..enabled = v;
                              await state.saveSyncConfig(c);
                              widget.onChanged();
                            },
                    ),
                  ],
                ),
                InkWell(
                  onTap: () => setState(() => _showAdvanced = !_showAdvanced),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(_showAdvanced ? Icons.expand_less : Icons.expand_more,
                            size: 17, color: AppColors.inkSoft),
                        const SizedBox(width: 4),
                        const Text('服务器配置',
                            style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
                        const SizedBox(width: 6),
                        Text(
                          _url.text.trim().isEmpty ? '未填写' : '已填写',
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showAdvanced) ...[
                  const SizedBox(height: 4),
                  TextField(
                    controller: _url,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'https://dav.example.com/dav/inkwell/',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 12.5),
                    onChanged: (_) => setState(() {}),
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
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _token,
                          enabled: !busy,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: '应用密码', isDense: true),
                          style: const TextStyle(fontSize: 12.5),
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
                          '设备标识 ${_shortId(state.sync.deviceId)}',
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                        ),
                      ),
                      const Text('用于多端区分，暂不可更改',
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
                        onPressed: busy ? null : () => _run((s) => s.testSync()),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.accent,
                          side: const BorderSide(color: AppColors.line),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('测试配置', style: TextStyle(fontSize: 12.5)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: busy ? null : () => _run((s) => s.syncPush()),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('上传', style: TextStyle(fontSize: 12.5)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy
                            ? null
                            : () async {
                                final ok = await confirm(
                                  context,
                                  title: '用云端快照覆盖本机？',
                                  message: '本机当前数据会先自动备份，再被替换。服务端接入后此操作不可撤销。',
                                  confirm: '继续',
                                  danger: true,
                                );
                                if (!ok) return;
                                await _run((s) => s.syncPull());
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.accent,
                          side: const BorderSide(color: AppColors.line),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('下载', style: TextStyle(fontSize: 12.5)),
                      ),
                    ),
                  ],
                ),
                if (_message.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(_message,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.5)),
                ],
                if (state.sync.lastSyncAt.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('上次同步：${_fmtTime(state.sync.lastSyncAt)}',
                      style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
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
                                  style: const TextStyle(
                                      fontSize: 10.5, color: AppColors.inkSoft)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  r.message,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 10.5, color: AppColors.inkSoft),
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
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 15, color: AppColors.inkSoft),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '同步策略（接入后生效）：整包覆盖式，不做行级合并。'
                    '两台设备同时改同一章，以最后一次上传为准；覆盖前一律先在本机留一份快照。',
                    style: TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _shortId(String id) =>
      id.length <= 8 ? (id.isEmpty ? '未生成' : id) : id.substring(0, 8);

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
