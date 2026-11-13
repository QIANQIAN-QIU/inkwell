import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/models.dart';
import 'webdav.dart';

/// 同步阶段。UI 直接消费它来画进度与文案，
/// 这样「空壳」和「真实实现」能共用同一套界面。
enum SyncStage {
  idle,
  preparing,
  packing,
  connecting,
  transferring,
  applying,
  done,
  failed,
  cancelled,
}

extension SyncStageLabel on SyncStage {
  String get label => switch (this) {
        SyncStage.idle => '空闲',
        SyncStage.preparing => '准备中',
        SyncStage.packing => '打包书稿',
        SyncStage.connecting => '连接服务器',
        SyncStage.transferring => '传输数据',
        SyncStage.applying => '写入本机',
        SyncStage.done => '已完成',
        SyncStage.failed => '失败',
        SyncStage.cancelled => '已取消',
      };
}

class SyncProgress {
  const SyncProgress(this.stage, {this.ratio = 0, this.message = ''});

  final SyncStage stage;

  /// 0..1，仅用于进度条；阶段跳变时允许不连续。
  final double ratio;
  final String message;

  bool get isBusy => switch (stage) {
        SyncStage.idle || SyncStage.done || SyncStage.failed || SyncStage.cancelled => false,
        _ => true,
      };
}

class SyncResult {
  const SyncResult({required this.ok, required this.message, required this.stage});

  final bool ok;
  final String message;
  final SyncStage stage;

  /// 空壳实现会把这个置 true，UI 据此显示「演示」标记，避免把演示结果当成真同步。
  bool get demo => stage == SyncStage.done && message.contains('演示');

  static const idle = SyncResult(ok: true, message: '尚未同步', stage: SyncStage.idle);
}

/// 同步能力的最小契约。
///
/// 真实后端（WebDAV / 自建对象存储 / 私有云）只要实现这个接口，
/// 界面层一行都不用改 —— 这就是把同步做成「空壳」而不是「假按钮」的意义。
abstract class SyncService {
  String get displayName;

  /// 当前实现是否真的会联网。
  bool get online;

  Future<SyncResult> test(SyncConfig config);

  /// 本机 -> 远端
  Future<SyncResult> push(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  });

  /// 远端 -> 本机
  Future<SyncResult> pull(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  });

  void cancel();
}

/// 默认实现：**不联网**。
///
/// 它把整条同步链路（校验配置 → 打包 → 连接 → 传输 → 落盘）完整走一遍，
/// 阶段、进度、耗时、失败分支都是真的，唯独没有网络请求。
/// 接服务端时换掉这个类即可，UI 与状态机不用动。
class StubSyncService implements SyncService {
  StubSyncService({this.stepDelay = const Duration(milliseconds: 420)});

  /// 每个阶段的模拟耗时。测试里调成 Duration.zero 即可。
  final Duration stepDelay;

  bool _cancelled = false;

  @override
  String get displayName => '局域网 / 私有云（预留）';

  @override
  bool get online => false;

  @override
  void cancel() => _cancelled = true;

  Future<bool> _step(
    void Function(SyncProgress)? onProgress,
    SyncStage stage,
    double ratio,
    String message,
  ) async {
    if (_cancelled) return false;
    onProgress?.call(SyncProgress(stage, ratio: ratio, message: message));
    if (stepDelay > Duration.zero) await Future<void>.delayed(stepDelay);
    return !_cancelled;
  }

  @override
  Future<SyncResult> test(SyncConfig config) async {
    _cancelled = false;
    final problem = _validate(config);
    if (problem != null) {
      return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    }
    await Future<void>.delayed(stepDelay);
    return const SyncResult(
      ok: true,
      message: '配置格式正确（演示：未发起真实请求）',
      stage: SyncStage.done,
    );
  }

  @override
  Future<SyncResult> push(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final problem = _validate(config);
    if (problem != null) {
      return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    }

    if (!await _step(onProgress, SyncStage.preparing, 0.08, '检查本地数据')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.packing, 0.34, '打包书稿与设定')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.connecting, 0.58, '连接 ${_hostOf(config.url)}')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.transferring, 0.86, '上传增量')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.done, 1, '完成')) {
      return _cancelledResult();
    }

    return SyncResult(
      ok: true,
      message: '演示流程已完成：本机数据未真正上传',
      stage: SyncStage.done,
    );
  }

  @override
  Future<SyncResult> pull(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final problem = _validate(config);
    if (problem != null) {
      return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    }

    if (!await _step(onProgress, SyncStage.preparing, 0.08, '检查本机版本')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.connecting, 0.32, '连接 ${_hostOf(config.url)}')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.transferring, 0.7, '拉取远端快照')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.applying, 0.92, '合并到本机（会先备份）')) {
      return _cancelledResult();
    }
    if (!await _step(onProgress, SyncStage.done, 1, '完成')) {
      return _cancelledResult();
    }

    return SyncResult(
      ok: true,
      message: '演示流程已完成：本机数据未被替换',
      stage: SyncStage.done,
    );
  }

  SyncResult _cancelledResult() =>
      const SyncResult(ok: false, message: '已取消', stage: SyncStage.cancelled);

  String? _validate(SyncConfig c) {
    if (c.url.trim().isEmpty) return '先填写同步服务器地址';
    final uri = Uri.tryParse(c.url.trim());
    if (uri == null || !uri.hasScheme) return '地址格式不对，需要以 http:// 或 https:// 开头';
    if (uri.scheme != 'http' && uri.scheme != 'https') return '只支持 http / https 协议';
    return null;
  }

  String _hostOf(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri?.host.isNotEmpty == true ? uri!.host : '远端';
  }
}

/// 预留的真实实现：服务端接入后，把 AppState 里的 service 换成它即可。
///
/// 打包 / 还原通过回调注入，避免同步层反向依赖文件仓库。
class WebDavSyncService implements SyncService {
  WebDavSyncService({
    required this.pack,
    required this.apply,
    this.remoteName = 'inkwell-latest.zip',
  });

  final Future<Uint8List> Function() pack;
  final Future<void> Function(Uint8List bytes) apply;
  final String remoteName;

  bool _cancelled = false;

  @override
  String get displayName => 'WebDAV';

  @override
  bool get online => true;

  @override
  void cancel() => _cancelled = true;

  WebDavClient _client(SyncConfig c) =>
      WebDavClient(baseUrl: c.url.trim(), user: c.user, token: c.token);

  @override
  Future<SyncResult> test(SyncConfig c) async {
    final err = await _client(c).test();
    return SyncResult(
      ok: err == null,
      message: err ?? '连接正常',
      stage: err == null ? SyncStage.done : SyncStage.failed,
    );
  }

  @override
  Future<SyncResult> push(
    SyncConfig c, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    try {
      onProgress?.call(const SyncProgress(SyncStage.packing, ratio: 0.2, message: '打包书稿'));
      final bytes = await pack();
      if (_cancelled) {
        return const SyncResult(ok: false, message: '已取消', stage: SyncStage.cancelled);
      }
      onProgress?.call(SyncProgress(
        SyncStage.transferring,
        ratio: 0.6,
        message: '上传 ${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MB',
      ));
      final err = await _client(c).upload(remoteName, bytes);
      if (err != null) {
        return SyncResult(ok: false, message: err, stage: SyncStage.failed);
      }
      onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
      return const SyncResult(ok: true, message: '已上传到云端', stage: SyncStage.done);
    } catch (e) {
      return SyncResult(ok: false, message: '上传失败：$e', stage: SyncStage.failed);
    }
  }

  @override
  Future<SyncResult> pull(
    SyncConfig c, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    onProgress?.call(const SyncProgress(SyncStage.transferring, ratio: 0.3, message: '拉取远端快照'));
    final (err, bytes) = await _client(c).download(remoteName);
    if (err == 'NOT_FOUND') {
      return const SyncResult(ok: false, message: '云端还没有备份', stage: SyncStage.failed);
    }
    if (err != null) return SyncResult(ok: false, message: err, stage: SyncStage.failed);
    if (bytes == null || bytes.isEmpty) {
      return const SyncResult(ok: false, message: '云端备份为空', stage: SyncStage.failed);
    }
    try {
      onProgress?.call(const SyncProgress(SyncStage.applying, ratio: 0.8, message: '写入本机'));
      await apply(bytes);
      onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
      return const SyncResult(ok: true, message: '已从云端恢复', stage: SyncStage.done);
    } catch (e) {
      return SyncResult(ok: false, message: '写入失败：$e', stage: SyncStage.failed);
    }
  }
}

/// 同步历史的一条记录，用于「最近同步」列表。
class SyncRecord {
  const SyncRecord({
    required this.at,
    required this.direction,
    required this.ok,
    required this.message,
  });

  final DateTime at;

  /// push / pull / test
  final String direction;
  final bool ok;
  final String message;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'direction': direction,
        'ok': ok,
        'message': message,
      };

  factory SyncRecord.fromJson(Map<String, dynamic> j) => SyncRecord(
        at: DateTime.tryParse((j['at'] ?? '') as String) ?? DateTime.now(),
        direction: (j['direction'] ?? 'push') as String,
        ok: j['ok'] == true,
        message: (j['message'] ?? '') as String,
      );

  String get directionLabel => switch (direction) {
        'push' => '上传',
        'pull' => '下载',
        'test' => '测连接',
        _ => direction,
      };
}

/// 历史记录容器：只留最近 [maxRecords] 条，防止无限增长。
class SyncHistory {
  SyncHistory({List<SyncRecord>? records, this.maxRecords = 30})
      : records = records ?? <SyncRecord>[];

  final List<SyncRecord> records;
  final int maxRecords;

  void add(SyncRecord r) {
    records.insert(0, r);
    if (records.length > maxRecords) {
      records.removeRange(maxRecords, records.length);
    }
  }

  Map<String, dynamic> toJson() => {
        'records': records.map((e) => e.toJson()).toList(),
      };

  factory SyncHistory.fromJson(Map<String, dynamic> j) => SyncHistory(
        records: ((j['records'] as List?) ?? const [])
            .map((e) => SyncRecord.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );

  static SyncHistory empty() => SyncHistory();
}

/// 设备标识：用于多端识别，避免同一台机器重复出现。
String generateDeviceId() {
  final r = math.Random.secure();
  const chars = '0123456789abcdef';
  return List.generate(16, (_) => chars[r.nextInt(16)]).join();
}
