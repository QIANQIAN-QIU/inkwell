import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../models/models.dart';
import 'webdav.dart';

/// 同步阶段。UI 直接消费它来画进度与文案。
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

  static const idle = SyncResult(ok: true, message: '尚未同步', stage: SyncStage.idle);
}

/// 远端快照的说明书。
///
/// 只有 zip 没有说明书时，另一台设备无法知道「这份快照是谁、什么时候传的」，
/// 也就没法判断该不该覆盖本机。所以每次上传都同时写一份 meta。
class SyncMeta {
  const SyncMeta({
    required this.deviceId,
    required this.deviceName,
    required this.at,
    this.schema = 1,
    this.bytes = 0,
    this.books = 0,
    this.chapters = 0,
    this.words = 0,
    this.app = '墨匣',
  });

  final int schema;
  final String deviceId;
  final String deviceName;
  final DateTime at;
  final int bytes;
  final int books;
  final int chapters;
  final int words;
  final String app;

  SyncMeta withBytes(int value) => SyncMeta(
        schema: schema,
        deviceId: deviceId,
        deviceName: deviceName,
        at: at,
        bytes: value,
        books: books,
        chapters: chapters,
        words: words,
        app: app,
      );

  String get sizeLabel {
    if (bytes <= 0) return '未知大小';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  String get summary => '$books 部作品 · $chapters 章 · $words 字 · $sizeLabel';

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'app': app,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'at': at.toIso8601String(),
        'bytes': bytes,
        'books': books,
        'chapters': chapters,
        'words': words,
      };

  static SyncMeta? tryParse(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      return SyncMeta.fromJson(j.cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  factory SyncMeta.fromJson(Map<String, dynamic> j) => SyncMeta(
        schema: (j['schema'] as num?)?.toInt() ?? 1,
        app: (j['app'] ?? '墨匣') as String,
        deviceId: (j['deviceId'] ?? '') as String,
        deviceName: (j['deviceName'] ?? '未知设备') as String,
        at: DateTime.tryParse((j['at'] ?? '') as String) ?? DateTime.now(),
        bytes: (j['bytes'] as num?)?.toInt() ?? 0,
        books: (j['books'] as num?)?.toInt() ?? 0,
        chapters: (j['chapters'] as num?)?.toInt() ?? 0,
        words: (j['words'] as num?)?.toInt() ?? 0,
      );
}

/// 一次探测的结果：服务器通不通、远端有没有快照。
class SyncProbe {
  const SyncProbe({this.error, this.exists = false, this.meta, this.modified});

  final String? error;
  final bool exists;
  final SyncMeta? meta;
  final DateTime? modified;

  bool get ok => error == null;

  /// 远端时间优先用 meta 里的（可信），没有 meta 才退回 HTTP 头。
  DateTime? get remoteAt => meta?.at ?? modified;
}

/// 同步能力的最小契约。
abstract class SyncService {
  String get displayName;

  /// 当前实现是否真的会联网。
  bool get online;

  Future<SyncProbe> probe(SyncConfig config);

  /// 本机 -> 远端
  Future<SyncResult> push(
    SyncConfig config, {
    required SyncMeta meta,
    void Function(SyncProgress progress)? onProgress,
  });

  /// 远端 -> 本机
  Future<SyncResult> pull(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  });

  void cancel();

  /// 清掉上一次的取消标记，开始新一轮。
  void reset();
}

/// 同步决策。抽成纯函数，方便把「谁更新」这件事单独测。
enum SyncPlan { upload, download, conflict, upToDate }

/// 判断这次该往哪边同步。
///
/// - 远端没有快照 → 上传；
/// - 本机没有书 → 下载；
/// - 只有一边在上次同步后动过 → 听那一边的；
/// - 两边都动过 → 冲突，交给用户决定（绝不静默覆盖）。
///
/// [tolerance] 用来吸收「上传完成」与「写入 lastPushAt」之间的几秒误差，
/// 否则每次都会把自己刚传上去的快照判成别人的新改动。
SyncPlan planSync({
  required DateTime? localAt,
  required DateTime? lastPushAt,
  required DateTime? remoteAt,
  required bool remoteExists,
  required bool hasLocalBooks,
  Duration tolerance = const Duration(seconds: 3),
}) {
  if (!remoteExists) return hasLocalBooks ? SyncPlan.upload : SyncPlan.upToDate;
  if (!hasLocalBooks) return SyncPlan.download;
  if (remoteAt == null) return SyncPlan.upload;

  final localChanged = localAt != null &&
      (lastPushAt == null || localAt.isAfter(lastPushAt.add(tolerance)));
  // remoteAt 与 lastPushAt 是同一次上传的两个时间戳，允许一点先后误差
  final remoteChanged = lastPushAt == null || remoteAt.isAfter(lastPushAt.add(tolerance));

  if (localChanged && remoteChanged) return SyncPlan.conflict;
  if (remoteChanged) return SyncPlan.download;
  if (localChanged) return SyncPlan.upload;
  return SyncPlan.upToDate;
}

/// 演示实现：不联网，只走状态机。
///
/// 保留它是因为「没配服务器也想看看流程长什么样」是合理需求，
/// 但它永远不会被当成默认实现，结果文案也明确写「未上传」。
class StubSyncService implements SyncService {
  StubSyncService({this.stepDelay = const Duration(milliseconds: 420)});

  final Duration stepDelay;
  bool _cancelled = false;

  @override
  String get displayName => '演示（不联网）';

  @override
  bool get online => false;

  @override
  void cancel() => _cancelled = true;

  @override
  void reset() => _cancelled = false;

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
  Future<SyncProbe> probe(SyncConfig config) async {
    _cancelled = false;
    final problem = validateSyncConfig(config);
    if (problem != null) return SyncProbe(error: problem);
    await Future<void>.delayed(stepDelay);
    return const SyncProbe(exists: false);
  }

  @override
  Future<SyncResult> push(
    SyncConfig config, {
    required SyncMeta meta,
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final problem = validateSyncConfig(config);
    if (problem != null) return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    if (!await _step(onProgress, SyncStage.packing, 0.3, '打包书稿与设定')) return _cancelResult();
    if (!await _step(onProgress, SyncStage.transferring, 0.8, '上传 ${meta.sizeLabel}')) return _cancelResult();
    onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
    return const SyncResult(
      ok: true,
      message: '演示完成：未上传任何内容',
      stage: SyncStage.done,
    );
  }

  @override
  Future<SyncResult> pull(
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final problem = validateSyncConfig(config);
    if (problem != null) return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    if (!await _step(onProgress, SyncStage.transferring, 0.6, '拉取远端快照')) return _cancelResult();
    return const SyncResult(
      ok: true,
      message: '演示完成：未覆盖本机任何文件',
      stage: SyncStage.done,
    );
  }

  SyncResult _cancelResult() =>
      const SyncResult(ok: false, message: '已取消', stage: SyncStage.cancelled);
}

/// 真实的 WebDAV 同步。
///
/// 打包 / 还原通过回调注入，同步层不反向依赖文件仓库，
/// 这样它可以在没有 UI、没有 path_provider 的测试里跑。
class WebDavSyncService implements SyncService {
  WebDavSyncService({
    required this.pack,
    required this.apply,
    this.snapshotName = 'inkwell-snapshot.zip',
    this.metaName = 'inkwell-snapshot.json',
  });

  final Future<Uint8List> Function() pack;
  final Future<void> Function(Uint8List bytes) apply;
  final String snapshotName;
  final String metaName;

  CancelToken? _token;

  @override
  String get displayName => 'WebDAV（坚果云 / 群晖 / Nextcloud）';

  @override
  bool get online => true;

  @override
  void cancel() => _token?.cancel();

  @override
  void reset() => _token = CancelToken();

  WebDavClient _client(SyncConfig c) =>
      WebDavClient(baseUrl: c.url.trim(), user: c.user.trim(), token: c.token.trim(), cancelToken: _token);

  @override
  Future<SyncProbe> probe(SyncConfig c) async {
    final problem = validateSyncConfig(c);
    if (problem != null) return SyncProbe(error: problem);
    reset();
    final client = _client(c);
    final err = await client.test();
    if (err != null) return SyncProbe(error: humanizeSyncError(err));

    final (statErr, entry) = await client.stat(metaName);
    if (statErr != null) return SyncProbe(error: humanizeSyncError(statErr));

    if (entry == null) {
      // 没有 meta 也允许有 zip（比如从旧版本传上去的），但无法判断时间
      final (zipErr, zipEntry) = await client.stat(snapshotName);
      if (zipErr != null) return SyncProbe(error: humanizeSyncError(zipErr));
      return SyncProbe(exists: zipEntry != null, modified: zipEntry?.modified);
    }

    final (metaErr, metaBytes) = await client.download(metaName);
    if (metaErr != null) {
      return SyncProbe(error: humanizeSyncError(metaErr), exists: true, modified: entry.modified);
    }
    final meta = metaBytes == null ? null : SyncMeta.tryParse(utf8.decode(metaBytes, allowMalformed: true));
    return SyncProbe(exists: true, meta: meta, modified: entry.modified);
  }

  @override
  Future<SyncResult> push(
    SyncConfig c, {
    required SyncMeta meta,
    void Function(SyncProgress progress)? onProgress,
  }) async {
    final problem = validateSyncConfig(c);
    if (problem != null) return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    reset();

    try {
      onProgress?.call(const SyncProgress(SyncStage.packing, ratio: 0.15, message: '打包书稿与设定'));
      final bytes = await pack();
      if (_token?.cancelled == true) return _cancelledResult();
      if (bytes.isEmpty) {
        return const SyncResult(ok: false, message: '本机没有可同步的数据', stage: SyncStage.failed);
      }
      final full = meta.withBytes(bytes.length);

      onProgress?.call(SyncProgress(
        SyncStage.transferring,
        ratio: 0.55,
        message: '上传 ${full.sizeLabel}',
      ));
      final client = _client(c);
      final err = await client.upload(snapshotName, bytes);
      if (err == 'CANCELLED') return _cancelledResult();
      if (err != null) {
        return SyncResult(ok: false, message: humanizeSyncError(err), stage: SyncStage.failed);
      }
      if (_token?.cancelled == true) return _cancelledResult();

      onProgress?.call(const SyncProgress(SyncStage.transferring, ratio: 0.9, message: '写入快照说明'));
      final metaErr = await client.upload(
        metaName,
        Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(full.toJson()))),
      );
      if (metaErr == 'CANCELLED') return _cancelledResult();
      if (metaErr != null) {
        // 稿子已经上去了，只是说明书没写成：如实说，不装成功
        return SyncResult(
          ok: false,
          message: '书稿已上传，但快照说明写入失败（${humanizeSyncError(metaErr)}）。'
              '其他设备仍可下载，但无法判断新旧，建议再点一次上传。',
          stage: SyncStage.failed,
        );
      }

      onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
      return SyncResult(
        ok: true,
        message: '已上传 ${full.sizeLabel}：${full.books} 部作品 / ${full.chapters} 章',
        stage: SyncStage.done,
      );
    } catch (e) {
      return SyncResult(ok: false, message: '上传失败：$e', stage: SyncStage.failed);
    }
  }

  @override
  Future<SyncResult> pull(
    SyncConfig c, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    final problem = validateSyncConfig(c);
    if (problem != null) return SyncResult(ok: false, message: problem, stage: SyncStage.failed);
    reset();

    onProgress?.call(const SyncProgress(SyncStage.connecting, ratio: 0.15, message: '读取远端快照'));
    final client = _client(c);
    final (err, bytes) = await client.download(snapshotName);
    if (err == 'CANCELLED') return _cancelledResult();
    if (err == 'NOT_FOUND') {
      return const SyncResult(ok: false, message: '云端还没有快照，先点一次上传', stage: SyncStage.failed);
    }
    if (err != null) {
      return SyncResult(ok: false, message: humanizeSyncError(err), stage: SyncStage.failed);
    }
    if (bytes == null || bytes.isEmpty) {
      return const SyncResult(ok: false, message: '云端快照为空，已中止（本机未改动）', stage: SyncStage.failed);
    }

    try {
      onProgress?.call(SyncProgress(
        SyncStage.applying,
        ratio: 0.7,
        message: '写入本机（${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MB，会先备份）',
      ));
      await apply(bytes);
      if (_token?.cancelled == true) {
        // 落盘阶段不能中途停，说明清楚比假装取消更诚实
        return const SyncResult(
          ok: true,
          message: '已写入本机（取消发生在落盘阶段，本次已完整完成）',
          stage: SyncStage.done,
        );
      }
      onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
      return const SyncResult(ok: true, message: '已从云端恢复，本机原有数据已留备份', stage: SyncStage.done);
    } catch (e) {
      return SyncResult(ok: false, message: '写入失败，本机已回滚到同步前：$e', stage: SyncStage.failed);
    }
  }

  SyncResult _cancelledResult() =>
      const SyncResult(ok: false, message: '已取消', stage: SyncStage.cancelled);
}

/// 配置校验。格式问题在联网之前就要拦住，省得用户等 15 秒超时。
String? validateSyncConfig(SyncConfig c) {
  final url = c.url.trim();
  if (url.isEmpty) return '先填写服务器地址';
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) return '地址格式不对，需要以 http:// 或 https:// 开头';
  if (uri.scheme != 'http' && uri.scheme != 'https') return '只支持 http / https 协议';
  if (uri.host.isEmpty) return '地址里缺少主机名';
  if (c.user.trim().isEmpty) return '填写 WebDAV 账号';
  if (c.token.trim().isEmpty) return '填写应用密码（不是登录密码）';
  return null;
}

/// 把内部错误码翻译成用户能看懂、且知道下一步干什么的话。
String humanizeSyncError(String raw) {
  if (raw == 'CANCELLED') return '已取消';
  if (raw.startsWith(WebDavClient.errAuth)) return raw.substring(WebDavClient.errAuth.length).trim();
  if (raw.startsWith(WebDavClient.errNetwork)) return raw.substring(WebDavClient.errNetwork.length).trim();
  if (raw == 'NOT_FOUND') return '云端还没有快照';
  return raw;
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

  /// push / pull / test / auto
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
        'auto' => '自动',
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

/// 设备名：让用户在同步记录里认出「这是公司那台电脑」。
String generateDeviceName() {
  final env = Platform.environment;
  final host = env['COMPUTERNAME'] ?? env['HOSTNAME'] ?? '';
  if (host.trim().isNotEmpty) return host.trim();
  return '本机 ${DateTime.now().millisecondsSinceEpoch % 10000}';
}
