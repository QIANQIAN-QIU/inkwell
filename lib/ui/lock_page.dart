import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../data/writer_lock.dart';
import 'common.dart';

/// 把锁定界面挂在 Navigator 之上。
///
/// 挂在 HomeShell 里是没用的：用户已经进到编辑器路由了，
/// 覆盖层会被压在下面。必须放在 MaterialApp.builder 这一层。
class LockHost extends StatelessWidget {
  const LockHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Stack(
      children: [
        child,
        if (state.lockActive) const LockOverlay(),
      ],
    );
  }
}

class LockOverlay extends StatefulWidget {
  const LockOverlay({super.key});

  @override
  State<LockOverlay> createState() => _LockOverlayState();
}

class _LockOverlayState extends State<LockOverlay> {
  bool _holding = false;
  double _holdProgress = 0;
  Timer? _holdTimer;
  final _focusNode = FocusNode(debugLabel: 'writer-lock');

  @override
  void initState() {
    super.initState();
    // 锁定时把焦点从编辑器抢过来，否则键盘还能往正文里打字
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.primaryFocus?.unfocus();
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  void _startHold() {
    if (_holding) return;
    setState(() {
      _holding = true;
      _holdProgress = 0;
    });
    _holdTimer = Timer.periodic(const Duration(milliseconds: 60), (t) {
      if (!mounted) return;
      setState(() => _holdProgress += 0.02);
      if (_holdProgress >= 1) {
        t.cancel();
        _holdTimer = null;
        _emergency();
      }
    });
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (!mounted) return;
    setState(() {
      _holding = false;
      _holdProgress = 0;
    });
  }

  Future<void> _emergency() async {
    final state = AppScope.read(context);
    _cancelHold();
    if (state.writerLock.needsPassword) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('输入解锁密码'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            obscureText: true,
            decoration: const InputDecoration(hintText: '开始锁定时设置的密码', isDense: true),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('解锁')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      final success = await state.unlockWithPassword(ctrl.text);
      if (!mounted) return;
      if (!success) {
        toast(context, '密码不对');
      }
      return;
    }
    if (!mounted) return;
    await state.endLock();
    if (mounted) toast(context, '已放弃本次目标');
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final lock = state.writerLock;
    final done = state.lockDoneWords;
    final minutes = lock.activeSeconds ~/ 60;
    final progress = state.lockProgress;

    return Positioned.fill(
      child: Material(
        color: AppColors.ink,
        child: Stack(
          children: [
            // 一层实心遮挡：只画不挡的话，底下书架的按钮仍可能被点到
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                onPanStart: (_) {},
                onLongPress: () {},
                child: const SizedBox.expand(),
              ),
            ),
            Focus(
              focusNode: _focusNode,
              autofocus: true,
              onKeyEvent: (_, _) => KeyEventResult.handled,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline, size: 30, color: Colors.white70),
                      const SizedBox(height: 10),
                      Text(lock.mode.label,
                          style: const TextStyle(fontSize: 13, color: Colors.white60, letterSpacing: 2)),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: 168,
                        height: 168,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 168,
                              height: 168,
                              child: CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 7,
                                backgroundColor: Colors.white12,
                                valueColor: const AlwaysStoppedAnimation(Color(0xFFE0A65E)),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${(progress * 100).round()}%',
                                    style: const TextStyle(
                                        fontSize: 34,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w300)),
                                const SizedBox(height: 2),
                                Text(lock.summary,
                                    style: const TextStyle(fontSize: 11, color: Colors.white54)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),
                      Wrap(
                        spacing: 34,
                        runSpacing: 12,
                        alignment: WrapAlignment.center,
                        children: [
                          if (lock.targetWords > 0)
                            _metric('已写', '$done', '目标 ${lock.targetWords} 字'),
                          if (lock.targetMinutes > 0)
                            _metric('已写', '$minutes 分钟', '目标 ${lock.targetMinutes} 分钟'),
                        ],
                      ),
                      const SizedBox(height: 26),
                      const Text(
                        '完成目标后自动解锁。\n写作时长只统计软件在前台的时间。',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.5, height: 1.8, color: Colors.white38),
                      ),
                      const SizedBox(height: 40),
                      GestureDetector(
                        onTapDown: (_) => _startHold(),
                        onTapUp: (_) => _cancelHold(),
                        onTapCancel: _cancelHold,
                        child: Container(
                          width: 172,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(19),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(19),
                                child: LinearProgressIndicator(
                                  value: _holding ? _holdProgress : 0,
                                  minHeight: 38,
                                  backgroundColor: Colors.transparent,
                                  valueColor: const AlwaysStoppedAnimation(Color(0x33FFFFFF)),
                                ),
                              ),
                              Text(
                                _holding ? '松手即取消…' : '紧急解锁（长按 3 秒）',
                                style: const TextStyle(fontSize: 11.5, color: Colors.white54),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metric(String label, String value, String hint) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.white38)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontSize: 22, color: Colors.white, fontWeight: FontWeight.w500)),
        const SizedBox(height: 2),
        Text(hint, style: const TextStyle(fontSize: 10, color: Colors.white38)),
      ],
    );
  }
}

/// 发起锁定的对话框。返回 null 表示取消。
Future<WriterLock?> showLockDialog(BuildContext context) async {
  final state = AppScope.read(context);
  var mode = LockMode.word;
  final wordsCtrl = TextEditingController(text: '1000');
  final minutesCtrl = TextEditingController(text: '30');
  final upperWordsCtrl = TextEditingController();
  final upperMinutesCtrl = TextEditingController();
  final pwdCtrl = TextEditingController();
  final result = await showDialog<WriterLock>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('强制锁定'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '锁定期间其它页面和编辑功能都会被挡住，只有写字才算数。'
                '目标达成会自动解锁；建议同时设置上限，避免误锁。',
                style: TextStyle(fontSize: 11.5, height: 1.7, color: AppColors.inkSoft),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                children: LockMode.values
                    .map((m) => ChoiceChip(
                          label: Text(m.label, style: const TextStyle(fontSize: 11.5)),
                          selected: mode == m,
                          showCheckmark: false,
                          selectedColor: AppColors.accent,
                          labelStyle: TextStyle(
                            color: mode == m ? Colors.white : AppColors.inkSoft,
                          ),
                          onSelected: (_) => setState(() => mode = m),
                        ))
                    .toList(),
              ),
              if (mode == LockMode.word || mode == LockMode.mixed) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: wordsCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '目标字数', isDense: true),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
              if (mode == LockMode.time || mode == LockMode.mixed) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: minutesCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '目标分钟数（只算前台时间）', isDense: true),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
              if (mode == LockMode.random)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text('随机模式会生成 500–3000 字、15–60 分钟的目标。',
                      style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: upperWordsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '字数上限（可空）', isDense: true),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: upperMinutesCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '时间上限/分钟（可空）', isDense: true),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pwdCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '紧急解锁密码（可空）',
                  helperText: '留空则只能完成目标，或用长按 3 秒放弃',
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12.5),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (mode == LockMode.random) {
                Navigator.pop(ctx, WriterLock.random(password: pwdCtrl.text.trim()));
                return;
              }
              final w = int.tryParse(wordsCtrl.text.trim()) ?? 0;
              final m = int.tryParse(minutesCtrl.text.trim()) ?? 0;
              if ((mode == LockMode.word && w <= 0) ||
                  (mode == LockMode.time && m <= 0) ||
                  (mode == LockMode.mixed && (w <= 0 || m <= 0))) {
                toast(ctx, '目标没填完整');
                return;
              }
              Navigator.pop(
                ctx,
                WriterLock(
                  active: true,
                  mode: mode,
                  targetWords: mode == LockMode.time ? 0 : w,
                  targetMinutes: mode == LockMode.word ? 0 : m,
                  upperWords: int.tryParse(upperWordsCtrl.text.trim()) ?? 0,
                  upperMinutes: int.tryParse(upperMinutesCtrl.text.trim()) ?? 0,
                  password: pwdCtrl.text.trim(),
                ),
              );
            },
            child: const Text('开始锁定'),
          ),
        ],
      ),
    ),
  );
  if (result == null || !context.mounted) return null;
  final ok = await confirm(
    context,
    title: '现在开始？',
    message: '开始后直到目标完成前，软件其它部分都会被锁住。${state.lockActive ? '\n注意：已有锁定正在进行。' : ''}',
    confirm: '开始',
    danger: true,
  );
  if (ok != true) return null;
  await state.startLock(result);
  return result;
}

/// 番茄钟面板。
Future<void> showPomodoroSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.paper,
    isScrollControlled: true,
    builder: (ctx) => const _PomodoroSheet(),
  );
}

class _PomodoroSheet extends StatelessWidget {
  const _PomodoroSheet();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final p = state.pomodoro;
    final total = (p.resting ? p.restMinutes : p.workMinutes) * 60;
    final words = state.pomodoroWords;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(p.resting ? Icons.local_cafe_outlined : Icons.timer_outlined,
                    size: 18, color: AppColors.accent),
                const SizedBox(width: 6),
                Text(p.resting ? '休息一下' : '番茄钟',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text('已完成 ${p.rounds} 个', style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              ],
            ),
            const SizedBox(height: 18),
            Text(p.clock,
                style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w300, letterSpacing: 2)),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: total <= 0 ? 0 : 1 - p.remainingSeconds / total,
                minHeight: 4,
                backgroundColor: AppColors.line,
                valueColor: AlwaysStoppedAnimation(p.resting ? AppColors.ok : AppColors.accent),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              p.running
                  ? (p.resting ? '休息阶段也在计时，写不写随你。' : '本轮已写 $words 字')
                  : '一轮 ${p.workMinutes} 分钟，休息 ${p.restMinutes} 分钟',
              style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: state.resetPomodoro,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.inkSoft,
                      side: const BorderSide(color: AppColors.line),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: const Text('重置', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: p.running ? state.pausePomodoro : state.startPomodoro,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                    child: Text(p.running ? '暂停' : '开始', style: const TextStyle(fontSize: 13)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text('专注', style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                const SizedBox(width: 6),
                DropdownButton<int>(
                  value: p.workMinutes,
                  underline: const SizedBox.shrink(),
                  style: const TextStyle(fontSize: 12, color: AppColors.ink),
                  items: [15, 20, 25, 30, 45, 60]
                      .map((e) => DropdownMenuItem(value: e, child: Text('$e 分钟')))
                      .toList(),
                  onChanged: (v) => state.configurePomodoro(work: v),
                ),
                const SizedBox(width: 14),
                const Text('休息', style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                const SizedBox(width: 6),
                DropdownButton<int>(
                  value: p.restMinutes,
                  underline: const SizedBox.shrink(),
                  style: const TextStyle(fontSize: 12, color: AppColors.ink),
                  items: [3, 5, 10, 15]
                      .map((e) => DropdownMenuItem(value: e, child: Text('$e 分钟')))
                      .toList(),
                  onChanged: (v) => state.configurePomodoro(rest: v),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
