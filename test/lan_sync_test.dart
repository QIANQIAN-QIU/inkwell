import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/data/lan_sync.dart';
import 'package:inkwell/data/sync_service.dart';
import 'package:inkwell/models/models.dart';

void main() {
  /// 服务端内存里的书库故意保持「0 部」，模拟刚启动、还没 reload 的状态。
  /// 这正是之前上传后 /meta 报 0 部的根因场景。
  test('上传后服务端的 /meta 反映客户端快照，而不是服务端自己的空库', () async {
    final serverMeta = SyncMeta(
      deviceId: 'server',
      deviceName: '接收端',
      at: DateTime.now().subtract(const Duration(hours: 2)),
      books: 0,
      chapters: 0,
      words: 0,
    );
    var applied = Uint8List(0);
    var appliedCount = 0;
    var refreshCount = 0;

    final server = LanSyncServer(
      pack: () async => Uint8List.fromList(utf8.encode('server-local')),
      apply: (bytes) async {
        applied = bytes;
        appliedCount++;
      },
      meta: () => serverMeta,
      onApplied: () async => refreshCount++,
      port: 0,
    );
    await server.start();
    final port = server.boundPort!;
    addTearDown(server.stop);

    final client = LanSyncClient(
      pack: () async => Uint8List.fromList(List<int>.filled(2048, 65)),
      apply: (bytes) async {},
    );
    final config = SyncConfig(url: 'http://127.0.0.1:$port');
    final clientMeta = SyncMeta(
      deviceId: 'sender',
      deviceName: '发送端',
      at: DateTime.now(),
      books: 3,
      chapters: 12,
      words: 45678,
    );

    final r = await client.push(config, meta: clientMeta);
    expect(r.ok, isTrue, reason: r.message);
    expect(appliedCount, 1);
    expect(applied.length, 2048);
    expect(refreshCount, 1);
    // 结果文案必须是真实大小，不是"未知大小 / 0.0 MB"
    expect(r.message, contains('2.0 KB'));
    expect(r.message, contains('3 部作品 / 12 章'));

    // 再探测服务端，应该看到客户端的 3 部作品，而不是服务端的 0 部
    final probe = await client.probe(config);
    expect(probe.ok, isTrue, reason: probe.error);
    expect(probe.meta?.deviceId, 'sender');
    expect(probe.meta?.books, 3);
    expect(probe.meta?.words, 45678);
    expect(probe.meta?.bytes, 2048);
  });

  test('反向用例：空 body 被服务端拒绝，不会覆盖缓存', () async {
    final server = LanSyncServer(
      pack: () async => Uint8List.fromList(utf8.encode('server-local')),
      apply: (bytes) async => throw StateError('不该被调用'),
      meta: () => SyncMeta(
        deviceId: 'server',
        deviceName: '接收端',
        at: DateTime.now(),
      ),
      port: 0,
    );
    await server.start();
    addTearDown(server.stop);

    final client = HttpClient();
    final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.boundPort}/snapshot'));
    req.contentLength = 0;
    final resp = await req.close();
    expect(resp.statusCode, 400);
    await resp.drain();
    client.close(force: true);
  });

  test('normalizeLanUrl 兼容带或不带协议的地址', () {
    expect(normalizeLanUrl('192.168.1.5:8765'), 'http://192.168.1.5:8765');
    expect(normalizeLanUrl(' http://192.168.1.5:8765 '), 'http://192.168.1.5:8765');
  });
}
