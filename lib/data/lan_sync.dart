import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/models.dart';
import 'sync_service.dart';

/// 把用户填的地址规范成 http://host:port 形式。
String normalizeLanUrl(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return '';
  if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'http://$s';
  return s;
}

/// 局域网同步：HTTP 服务端。
/// 双端都能开；Windows 更适合长期常驻，安卓切后台可能被系统限网，
/// 所以 UI 会提示安卓开服务时保持前台。
class LanSyncServer {
  LanSyncServer({
    required this.pack,
    required this.apply,
    required this.meta,
    this.onApplied,
    this.port = 8765,
  });

  final Future<Uint8List> Function() pack;
  final Future<void> Function(Uint8List bytes) apply;
  final SyncMeta Function() meta;
  /// 收到客户端快照并落盘后回调，用于刷新服务端内存里的书库缓存。
  final Future<void> Function()? onApplied;
  final int port;

  HttpServer? _server;
  Uint8List? _cache;
  SyncMeta? _cacheMeta;

  bool get running => _server != null;
  int? get boundPort => _server?.port;

  /// 本机在局域网里的 IPv4 地址（给客户端填）。
  static Future<List<String>> localIps() async {
    final out = <String>[];
    try {
      final ifs = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final ni in ifs) {
        for (final addr in ni.addresses) {
          if (!addr.isLoopback) out.add(addr.address);
        }
      }
    } catch (_) {}
    if (out.isEmpty) out.add('127.0.0.1');
    return out;
  }

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server!.listen(_handle);
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _cache = null;
    _cacheMeta = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.method == 'GET' && req.uri.path == '/ping') {
        final m = _cacheMeta ?? meta();
        res
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'ok': true,
            'device': m.deviceName,
            'at': m.at.toIso8601String(),
            'words': m.words,
            'books': m.books,
          }));
        return;
      }
      if (req.method == 'GET' && req.uri.path == '/meta') {
        final m = _cacheMeta ?? meta();
        res
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(m.toJson()));
        return;
      }
      if (req.method == 'GET' && req.uri.path == '/snapshot') {
        _cache ??= await pack();
        res
          ..headers.contentType = ContentType.binary
          ..headers.set('Content-Length', _cache!.length.toString())
          ..add(_cache!);
        return;
      }
      if (req.method == 'POST' && req.uri.path == '/snapshot') {
        final bytes = await req.fold<BytesBuilder>(
          BytesBuilder(),
          (b, chunk) => b..add(chunk),
        );
        final data = bytes.takeBytes();
        if (data.isEmpty) {
          res.statusCode = 400;
          res.write('empty body');
          return;
        }
        // 客户端把快照说明书一起带过来（base64 编码的 JSON，避免中文头问题）。
        // 不能用服务端自己的 meta()：apply 只写磁盘，服务端内存书库还没刷新，
        // 直接取会报成「0 部 / 0 字」，客户端探测到就以为上传了个空快照。
        final rawMeta = req.headers.value('x-inkwell-meta');
        SyncMeta? clientMeta;
        if (rawMeta != null && rawMeta.isNotEmpty) {
          try {
            clientMeta = SyncMeta.tryParse(utf8.decode(base64.decode(rawMeta)));
          } catch (_) {}
        }
        // 先落盘再更新缓存，避免缓存比磁盘新
        await apply(data);
        if (onApplied != null) await onApplied!();
        _cache = data;
        _cacheMeta = clientMeta?.withBytes(data.length) ?? meta();
        res
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true, 'bytes': data.length}));
        return;
      }
      res.statusCode = 404;
      res.write('not found');
    } catch (e) {
      res.statusCode = 500;
      res.write('$e');
    } finally {
      await res.close();
    }
  }

}

/// 局域网同步客户端：实现同一个 SyncService 接口，复用 AppState 的同步调度。
class LanSyncClient implements SyncService {
  LanSyncClient({
    required this.pack,
    required this.apply,
  });

  final Future<Uint8List> Function() pack;
  final Future<void> Function(Uint8List bytes) apply;

  bool _cancelled = false;
  HttpClient? _client;

  @override
  String get displayName => '局域网直连';

  @override
  bool get online => true;

  @override
  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
    _client = null;
  }

  @override
  void reset() => _cancelled = false;

  Uri _uri(SyncConfig c, String path) {
    return Uri.parse('${normalizeLanUrl(c.url)}$path');
  }

  @override
  Future<SyncProbe> probe(SyncConfig config) async {
    if (config.url.trim().isEmpty) {
      return SyncProbe(error: '请先填服务器地址，例如 http://192.168.1.5:8765');
    }
    try {
      final client = HttpClient();
      _client = client;
      final req = await client.getUrl(_uri(config, '/meta'));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) {
        resp.drain();
        return SyncProbe(error: '服务器返回 ${resp.statusCode}');
      }
      final body = await utf8.decoder.bind(resp).join();
      final m = SyncMeta.tryParse(body);
      return SyncProbe(exists: true, meta: m, modified: DateTime.now());
    } catch (e) {
      return SyncProbe(error: '连不上服务器：$e');
    }
  }

  @override
  Future<SyncResult> push(
    SyncConfig config, {
    required SyncMeta meta,
    void Function(SyncProgress progress)? onProgress,
  }) async {
    if (config.url.trim().isEmpty) {
      return const SyncResult(
          ok: false, message: '请先填服务器地址', stage: SyncStage.failed);
    }
    reset();
    try {
      onProgress?.call(const SyncProgress(SyncStage.packing, ratio: 0.2, message: '打包书稿'));
      final bytes = await pack();
      if (_cancelled) return const SyncResult(ok: false, message: '已取消', stage: SyncStage.cancelled);
      if (bytes.isEmpty) {
        return const SyncResult(
            ok: false, message: '本机没有可上传的数据', stage: SyncStage.failed);
      }
      final full = meta.withBytes(bytes.length);
      onProgress?.call(SyncProgress(
          SyncStage.transferring, ratio: 0.6, message: '上传 ${full.sizeLabel}'));
      final client = HttpClient();
      _client = client;
      final req = await client.postUrl(_uri(config, '/snapshot'));
      req.headers.contentType = ContentType.binary;
      req.headers.set('x-inkwell-meta', base64.encode(utf8.encode(jsonEncode(full.toJson()))));
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close().timeout(const Duration(minutes: 3));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode != 200) {
        return SyncResult(ok: false, message: '上传失败 ${resp.statusCode}：$body', stage: SyncStage.failed);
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
    SyncConfig config, {
    void Function(SyncProgress progress)? onProgress,
  }) async {
    if (config.url.trim().isEmpty) {
      return const SyncResult(
          ok: false, message: '请先填服务器地址', stage: SyncStage.failed);
    }
    reset();
    try {
      onProgress?.call(const SyncProgress(SyncStage.connecting, ratio: 0.2, message: '读取服务器快照'));
      final client = HttpClient();
      _client = client;
      final req = await client.getUrl(_uri(config, '/snapshot'));
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (resp.statusCode == 404) {
        resp.drain();
        return const SyncResult(
            ok: false, message: '服务器上还没有快照，先点一次上传', stage: SyncStage.failed);
      }
      if (resp.statusCode != 200) {
        resp.drain();
        return SyncResult(ok: false, message: '下载失败 ${resp.statusCode}', stage: SyncStage.failed);
      }
      final bytes = await resp.fold<BytesBuilder>(
        BytesBuilder(),
        (b, chunk) => b..add(chunk),
      );
      final data = bytes.takeBytes();
      if (data.isEmpty) {
        return const SyncResult(
            ok: false, message: '服务器快照为空，已中止', stage: SyncStage.failed);
      }
      onProgress?.call(SyncProgress(
          SyncStage.applying, ratio: 0.7,
          message: '写入本机（${(data.length / 1024 / 1024).toStringAsFixed(1)} MB，会先备份）'));
      await apply(data);
      if (_cancelled) {
        return const SyncResult(
            ok: true, message: '已写入本机（取消发生在落盘阶段）', stage: SyncStage.done);
      }
      onProgress?.call(const SyncProgress(SyncStage.done, ratio: 1, message: '完成'));
      return SyncResult(
        ok: true,
        message: '已从局域网服务器下载 ${(data.length / 1024 / 1024).toStringAsFixed(1)} MB',
        stage: SyncStage.done,
      );
    } catch (e) {
      return SyncResult(ok: false, message: '下载失败：$e', stage: SyncStage.failed);
    }
  }
}
