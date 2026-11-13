import 'dart:convert';
import 'dart:math' as math;

import 'store.dart';

/// 强制锁定（小黑屋）。
///
/// 这套东西的意义只有一个：把「今天必须写完」变成不能反悔的约束。
/// 所以进度只认两个来源 —— 今天真实新增的字数、真正在写的时长，
/// 而不是「打开了软件多久」。
enum LockMode { word, time, mixed, random }

extension LockModeLabel on LockMode {
  String get label => switch (this) {
        LockMode.word => '字数锁定',
        LockMode.time => '时间锁定',
        LockMode.mixed => '时间 + 字数',
        LockMode.random => '随机目标',
      };

  String get id => name;

  static LockMode byId(String id) => LockMode.values.firstWhere(
        (e) => e.name == id,
        orElse: () => LockMode.word,
      );
}

class WriterLock {
  WriterLock({
    this.active = false,
    this.mode = LockMode.word,
    this.targetWords = 1000,
    this.targetMinutes = 30,
    this.upperWords = 0,
    this.upperMinutes = 0,
    this.startedAt,
    this.endAt,
    this.password = '',
    this.baseWords = 0,
    this.activeSeconds = 0,
  });

  bool active;
  LockMode mode;

  /// 目标字数 / 目标分钟。random 模式在创建时就已解析成具体数值。
  int targetWords;
  int targetMinutes;

  /// 上限：达到后无论目标是否完成都解锁，防止误锁死
  int upperWords;
  int upperMinutes;

  DateTime? startedAt;

  /// 固定结束时间（到点自动解锁），可空
  DateTime? endAt;

  /// 紧急解锁密码，空表示必须完成目标
  String password;

  /// 开始锁定当天已经写过的字数（只算增量）
  int baseWords;

  /// 累计写作秒数（只在应用前台累加）
  int activeSeconds;

  bool get needsPassword => password.trim().isNotEmpty;

  int get remainingWords => math.max(0, targetWords - _doneWordsCached);
  double get wordsRatio => targetWords <= 0 ? 1 : (_doneWordsCached / targetWords).clamp(0.0, 1.0);
  double get timeRatio => targetMinutes <= 0 ? 1 : (activeSeconds / (targetMinutes * 60)).clamp(0.0, 1.0);

  /// 进度由调用方注入当前字数后计算，避免模型里再去查统计。
  int _doneWordsCached = 0;

  int doneWords(int todayWords) {
    _doneWordsCached = math.max(0, todayWords - baseWords);
    return _doneWordsCached;
  }

  bool isSatisfied(int todayWords) {
    final w = doneWords(todayWords);
    if (upperWords > 0 && w >= upperWords) return true;
    if (upperMinutes > 0 && activeSeconds >= upperMinutes * 60) return true;
    if (endAt != null && DateTime.now().isAfter(endAt!)) return true;

    final wordsOk = targetWords <= 0 || w >= targetWords;
    final timeOk = targetMinutes <= 0 || activeSeconds >= targetMinutes * 60;
    return switch (mode) {
      LockMode.word || LockMode.random => wordsOk,
      LockMode.time => timeOk,
      LockMode.mixed => wordsOk && timeOk,
    };
  }

  String get summary {
    final parts = <String>[];
    if (targetWords > 0) parts.add('$targetWords 字');
    if (targetMinutes > 0) parts.add('$targetMinutes 分钟');
    if (parts.isEmpty) return '未设置目标';
    return parts.join(' + ');
  }

  Map<String, dynamic> toJson() => {
        'active': active,
        'mode': mode.id,
        'targetWords': targetWords,
        'targetMinutes': targetMinutes,
        'upperWords': upperWords,
        'upperMinutes': upperMinutes,
        'startedAt': startedAt?.toIso8601String(),
        'endAt': endAt?.toIso8601String(),
        'password': password,
        'baseWords': baseWords,
        'activeSeconds': activeSeconds,
      };

  factory WriterLock.fromJson(Map<String, dynamic> j) => WriterLock(
        active: j['active'] == true,
        mode: LockModeLabel.byId((j['mode'] ?? 'word') as String),
        targetWords: (j['targetWords'] as num?)?.toInt() ?? 0,
        targetMinutes: (j['targetMinutes'] as num?)?.toInt() ?? 0,
        upperWords: (j['upperWords'] as num?)?.toInt() ?? 0,
        upperMinutes: (j['upperMinutes'] as num?)?.toInt() ?? 0,
        startedAt: DateTime.tryParse((j['startedAt'] ?? '') as String),
        endAt: DateTime.tryParse((j['endAt'] ?? '') as String),
        password: (j['password'] ?? '') as String,
        baseWords: (j['baseWords'] as num?)?.toInt() ?? 0,
        activeSeconds: (j['activeSeconds'] as num?)?.toInt() ?? 0,
      );

  /// 生成随机目标：字数 500–3000，时间 15–60 分钟，至少一个够狠。
  static WriterLock random({String password = ''}) {
    final r = math.Random();
    return WriterLock(
      active: true,
      mode: LockMode.random,
      targetWords: (r.nextInt(26) + 5) * 100,
      targetMinutes: (r.nextInt(10) + 3) * 5,
      upperWords: 6000,
      upperMinutes: 120,
      password: password,
      startedAt: DateTime.now(),
    );
  }
}

/// 锁定状态落盘。放独立文件，避免和写作偏好互相覆盖。
class LockStore {
  static const _file = 'lock.json';

  static Future<WriterLock> load() async {
    final j = await Store.readJson(_file);
    if (j == null) return WriterLock();
    try {
      return WriterLock.fromJson(j);
    } catch (_) {
      return WriterLock();
    }
  }

  static Future<void> save(WriterLock lock) => Store.writeJson(_file, lock.toJson());

  static Future<void> clear() => Store.writeJson(_file, WriterLock().toJson());
}

/// 番茄钟配置与状态。存一份，重启后继续。
class PomodoroState {
  PomodoroState({
    this.workMinutes = 25,
    this.restMinutes = 5,
    this.running = false,
    this.resting = false,
    this.remainingSeconds = 25 * 60,
    this.rounds = 0,
    this.baseWords = 0,
  });

  int workMinutes;
  int restMinutes;
  bool running;

  /// true 表示当前处于休息阶段
  bool resting;
  int remainingSeconds;

  /// 完成的番茄数
  int rounds;

  /// 开始本轮时今日字数，用来算「这一轮写了多少」
  int baseWords;

  double get progress {
    final total = (resting ? restMinutes : workMinutes) * 60;
    if (total <= 0) return 0;
    return ((total - remainingSeconds) / total).clamp(0.0, 1.0);
  }

  String get clock {
    final m = (remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (remainingSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Map<String, dynamic> toJson() => {
        'workMinutes': workMinutes,
        'restMinutes': restMinutes,
        'running': running,
        'resting': resting,
        'remainingSeconds': remainingSeconds,
        'rounds': rounds,
        'baseWords': baseWords,
      };

  factory PomodoroState.fromJson(Map<String, dynamic> j) => PomodoroState(
        workMinutes: (j['workMinutes'] as num?)?.toInt() ?? 25,
        restMinutes: (j['restMinutes'] as num?)?.toInt() ?? 5,
        running: j['running'] == true,
        resting: j['resting'] == true,
        remainingSeconds: (j['remainingSeconds'] as num?)?.toInt() ?? 25 * 60,
        rounds: (j['rounds'] as num?)?.toInt() ?? 0,
        baseWords: (j['baseWords'] as num?)?.toInt() ?? 0,
      );

  static PomodoroState fromJsonString(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is Map) return PomodoroState.fromJson(j.cast<String, dynamic>());
    } catch (_) {}
    return PomodoroState();
  }
}
