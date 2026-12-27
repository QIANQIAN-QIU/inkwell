import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/data/sync_service.dart';
import 'package:inkwell/data/webdav.dart';
import 'package:inkwell/models/models.dart';

/// 一个够用的最小 WebDAV 服务端：只实现同步会用到的 5 个动词。
///
/// 用真实 HTTP 跑测试，而不是 mock 掉 WebDavClient —— 否则
/// 「认证头拼错」「URL 多了个斜杠」这类问题永远测不出来。
class MiniDav {
  late HttpServer _server;
  final Map<String, List<int>> files = {};
  final Map<String, DateTime> modified = {};
  String user = 'writer';
  String pass = 'app-token';
  bool requireAuth = true;

  int get port => _server.port;

  String get url => 'http://127.0.0.1:$port/dav/inkwell/';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> stop() => _server.close(force: true);

  bool _authorized(HttpRequest req) {
    if (!requireAuth) return true;
    final raw = req.headers.value(HttpHeaders.authorizationHeader);
    if (raw == null || !raw.startsWith('Basic ')) return false;
    final decoded = utf8.decode(base64Decode(raw.substring(6)));
    return decoded == '$user:$pass';
  }

  String _name(String path) {
    final clean = path.split('?').first;
    return clean.replaceFirst('/dav/inkwell/', '');
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      if (!_authorized(req)) {
        req.response.statusCode = 401;
        await req.response.close();
        return;
      }
      final name = _name(req.uri.path);
      switch (req.method) {
        case 'PROPFIND':
          req.response.statusCode = 207;
          await req.response.close();
        case 'MKCOL':
          req.response.statusCode = 201;
          await req.response.close();
        case 'PUT':
          final builder = BytesBuilder(copy: false);
          await for (final chunk in req) {
            builder.add(chunk);
          }
          files[name] = builder.takeBytes();
          modified[name] = DateTime.now();
          req.response.statusCode = 201;
          await req.response.close();
        case 'GET':
          final data = files[name];
          if (data == null) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 200;
            req.response.add(data);
          }
          await req.response.close();
        case 'HEAD':
          final data = files[name];
          if (data == null) {
            req.response.statusCode = 404;
          } else {
            req.response.statusCode = 200;
            req.response.headers.contentLength = data.length;
            req.response.headers.set(
              HttpHeaders.lastModifiedHeader,
              HttpDate.format(modified[name] ?? DateTime.now()),
            );
          }
          await req.response.close();
        default:
          req.response.statusCode = 405;
          await req.response.close();
      }
    } catch (_) {
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  }
}

void main() {
  late MiniDav dav;

  setUp(() async {
    dav = MiniDav();
    await dav.start();
  });

  tearDown(() async {
    await dav.stop();
  });

  SyncConfig cfg({String? pass}) => SyncConfig(
        url: dav.url,
        user: dav.user,
        token: pass ?? dav.pass,
        deviceId: 'dev-a',
      );

  WebDavSyncService serviceFor(
    Uint8List payload, {
    void Function(Uint8List)? onApply,
    Future<Uint8List> Function()? pack,
    Duration? packDelay,
  }) {
    return WebDavSyncService(
      pack: pack ??
          () async {
            if (packDelay != null) await Future<void>.delayed(packDelay);
            return payload;
          },
      apply: (bytes) async => onApply?.call(bytes),
    );
  }

  SyncMeta meta() => SyncMeta(
        deviceId: 'dev-a',
        deviceName: '公司电脑',
        at: DateTime.now(),
        books: 2,
        chapters: 18,
        words: 52310,
      );

  group('WebDAV 客户端', () {
    test('认证失败要给出 401，而不是「连接失败」', () async {
      final client = WebDavClient(baseUrl: dav.url, user: dav.user, token: 'wrong');
      final err = await client.test();
      expect(err, isNotNull);
      expect(err, contains('401'));
    });

    test('上传后可 HEAD 到大小与时间', () async {
      final client = WebDavClient(baseUrl: dav.url, user: dav.user, token: dav.pass);
      expect(await client.test(), isNull);
      expect(await client.upload('a.zip', Uint8List.fromList([1, 2, 3])), isNull);
      final (err, entry) = await client.stat('a.zip');
      expect(err, isNull);
      expect(entry?.length, 3);
      expect(entry?.modified, isNotNull);
    });

    test('下载不存在的文件返回 NOT_FOUND', () async {
      final client = WebDavClient(baseUrl: dav.url, user: dav.user, token: dav.pass);
      final (err, bytes) = await client.download('nope.zip');
      expect(err, 'NOT_FOUND');
      expect(bytes, isNull);
    });
  });

  group('同步往返', () {
    test('空云端：探测通过且明确说没有快照', () async {
      final svc = serviceFor(Uint8List.fromList([1]));
      final probe = await svc.probe(cfg());
      expect(probe.ok, isTrue);
      expect(probe.exists, isFalse);
      expect(probe.remoteAt, isNull);
    });

    test('上传：zip 与说明书都要落盘', () async {
      final payload = Uint8List.fromList(utf8.encode('假装这是一份 zip'));
      final svc = serviceFor(payload);
      final stages = <SyncStage>[];
      final r = await svc.push(cfg(), meta: meta(), onProgress: (p) => stages.add(p.stage));
      expect(r.ok, isTrue, reason: r.message);
      expect(stages.first, SyncStage.packing);
      expect(stages.last, SyncStage.done);

      expect(dav.files.containsKey('inkwell-snapshot.zip'), isTrue);
      expect(dav.files.containsKey('inkwell-snapshot.json'), isTrue);
      expect(dav.files['inkwell-snapshot.zip'], payload);

      final json = jsonDecode(utf8.decode(dav.files['inkwell-snapshot.json']!)) as Map;
      expect(json['deviceName'], '公司电脑');
      expect(json['words'], 52310);
      expect(json['bytes'], payload.length);
    });

    test('上传后探测能读回快照摘要', () async {
      final svc = serviceFor(Uint8List.fromList(List.filled(128, 7)));
      await svc.push(cfg(), meta: meta());
      final probe = await svc.probe(cfg());
      expect(probe.exists, isTrue);
      expect(probe.meta?.deviceName, '公司电脑');
      expect(probe.meta?.books, 2);
      expect(probe.remoteAt, isNotNull);
    });

    test('下载：拿到的字节与上传的一致', () async {
      final payload = Uint8List.fromList(List.generate(512, (i) => i % 251));
      final up = serviceFor(payload);
      await up.push(cfg(), meta: meta());

      Uint8List? applied;
      final down = serviceFor(Uint8List(0), onApply: (b) => applied = b);
      final r = await down.pull(cfg());
      expect(r.ok, isTrue, reason: r.message);
      expect(applied, isNotNull);
      expect(applied, payload);
    });

    test('云端没有快照时下载失败，且不写本机', () async {
      var applied = false;
      final svc = serviceFor(Uint8List(0), onApply: (_) => applied = true);
      final r = await svc.pull(cfg());
      expect(r.ok, isFalse);
      expect(r.message, contains('先点一次上传'));
      expect(applied, isFalse);
    });

    test('密码错：上传失败，文案是认证问题', () async {
      final svc = serviceFor(Uint8List.fromList([1, 2]));
      final r = await svc.push(cfg(pass: 'bad'), meta: meta());
      expect(r.ok, isFalse);
      expect(r.message, contains('401'));
    });

    test('打包后取消：返回 cancelled，不上传', () async {
      final svc = serviceFor(
        Uint8List.fromList([9]),
        packDelay: const Duration(milliseconds: 150),
      );
      final future = svc.push(cfg(), meta: meta());
      await Future<void>.delayed(const Duration(milliseconds: 40));
      svc.cancel();
      final r = await future;
      expect(r.ok, isFalse);
      expect(r.stage, SyncStage.cancelled);
      expect(dav.files.containsKey('inkwell-snapshot.zip'), isFalse);
    });

    test('打包为空：拒绝上传，避免用空快照覆盖云端', () async {
      final svc = serviceFor(Uint8List(0));
      final r = await svc.push(cfg(), meta: meta());
      expect(r.ok, isFalse);
      expect(r.message, contains('没有可同步'));
      expect(dav.files, isEmpty);
    });
  });
}
