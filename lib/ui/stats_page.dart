import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'common.dart';

class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final stats = state.stats;
    final today = stats.wordsOn(DateTime.now());
    final goal = stats.dailyGoal;
    final totalBookWords = state.books.fold<int>(0, (s, b) => s + b.words);

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: PageWidth(
          child: ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            const PageHeader(title: '统计', subtitle: '写得怎么样，数字最诚实'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: _TodayCard(today: today, goal: goal, streak: stats.streak, minutes: stats.minutes[dateKey(DateTime.now())] ?? 0),
            ),
            const SizedBox(height: 18),
            _Section(
              title: '最近 7 天',
              child: SizedBox(height: 150, child: _WeekChart(stats: stats)),
            ),
            _Section(
              title: '近 30 天打卡',
              child: _Heatmap(stats: stats),
            ),
            _Section(
              title: '总览',
              child: Column(
                children: [
                  _row('作品数', '${state.books.length} 部'),
                  _row('书稿总字数', '${groupDigits(totalBookWords)} 字'),
                  _row('累计码字（有记录）', '${groupDigits(stats.totalWords)} 字'),
                  _row('日均', '${groupDigits(_avg(stats))} 字'),
                  _row('单日最高', '${groupDigits(stats.daily.values.fold<int>(0, math.max))} 字'),
                  _row('连续天数', '${stats.streak} 天'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
              child: OutlinedButton.icon(
                onPressed: () => _editGoal(context, state, goal),
                icon: const Icon(Icons.flag_outlined, size: 17),
                label: Text('每日目标：$goal 字'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accent,
                  side: const BorderSide(color: AppColors.line),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  int _avg(StatsData s) {
    if (s.daily.isEmpty) return 0;
    final active = s.daily.values.where((e) => e > 0).length;
    return active == 0 ? 0 : s.totalWords ~/ active;
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Text(k, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          const Spacer(),
          Text(v, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.ink)),
        ],
      ),
    );
  }

  Future<void> _editGoal(BuildContext context, AppState state, int current) async {
    final v = await promptText(context, title: '每日目标（字）', initial: '$current');
    if (v == null) return;
    final n = int.tryParse(v.trim());
    if (n != null && n > 0) await state.setDailyGoal(n);
  }
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.today, required this.goal, required this.streak, required this.minutes});

  final int today;
  final int goal;
  final int streak;
  final int minutes;

  @override
  Widget build(BuildContext context) {
    final progress = goal <= 0 ? 0.0 : (today / goal).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 92,
            height: 92,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 92,
                  height: 92,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 7,
                    backgroundColor: AppColors.accentSoft,
                    valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${(progress * 100).round()}%',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    Text('目标', style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('今日码字', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(groupDigits(today),
                        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: AppColors.ink)),
                    const SizedBox(width: 4),
                    Text('/ ${shortNumber(goal)}', style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _pill(Icons.local_fire_department_outlined, '连续 $streak 天'),
                    const SizedBox(width: 8),
                    _pill(Icons.schedule, minutes == 0 ? '今天还没动笔' : '专注 ${minutes ~/ 60} 分'),
                  ],
                ),
                if (today >= goal && goal > 0) ...[
                  const SizedBox(height: 8),
                  const Text('目标已达成，可以收工了',
                      style: TextStyle(fontSize: 11.5, color: AppColors.ok)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: AppColors.paper, borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: AppColors.accent),
          const SizedBox(width: 4),
          Text(text, style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
        ],
      ),
    );
  }
}

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.stats});

  final StatsData stats;

  @override
  Widget build(BuildContext context) {
    final days = List.generate(7, (i) => DateTime.now().subtract(Duration(days: 6 - i)));
    final values = days.map(stats.wordsOn).toList();
    final maxV = math.max(1, values.fold<int>(0, math.max));

    return LayoutBuilder(
      builder: (context, c) {
        final barWidth = (c.maxWidth - 12) / 7 * 0.46;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: days.asMap().entries.map((e) {
            final v = values[e.key];
            final h = (v / maxV) * 96;
            final isToday = e.key == 6;
            return Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(v == 0 ? '' : shortNumber(v),
                      style: const TextStyle(fontSize: 9.5, color: AppColors.inkSoft)),
                  const SizedBox(height: 4),
                  Container(
                    width: barWidth,
                    height: math.max(3, h),
                    decoration: BoxDecoration(
                      color: isToday ? AppColors.accent : AppColors.accentSoft,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isToday ? '今天' : '${e.value.month}/${e.value.day}',
                    style: TextStyle(
                      fontSize: 10,
                      color: isToday ? AppColors.accent : AppColors.inkSoft,
                      fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.stats});

  final StatsData stats;

  @override
  Widget build(BuildContext context) {
    final days = List.generate(30, (i) => DateTime.now().subtract(Duration(days: 29 - i)));
    final values = days.map(stats.wordsOn).toList();
    final maxV = math.max(1, values.fold<int>(0, math.max));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 30,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 15,
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
            childAspectRatio: 1,
          ),
          itemBuilder: (context, i) {
            final v = values[i];
            final intensity = v == 0 ? 0.0 : (v / maxV).clamp(0.16, 1.0);
            return Tooltip(
              message: '${days[i].month}/${days[i].day}：$v 字',
              child: Container(
                decoration: BoxDecoration(
                  color: v == 0
                      ? AppColors.paper
                      : AppColors.accent.withValues(alpha: 0.18 + intensity * 0.72),
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(color: AppColors.line, width: 0.5),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('${days.first.month}/${days.first.day}', style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
            const Spacer(),
            Text('今天', style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
          ],
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 22, 14),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.line, width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}
