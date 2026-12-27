import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/core/zip.dart';
import 'package:inkwell/data/repository.dart';
import 'package:inkwell/data/store.dart';
import 'package:inkwell/data/sync_service.dart';
import 'package:inkwell/models/models.dart';

import 'webdav_sync_test.dart' show MiniDav;

/// 端到端：真实文件系统 + 真实 HTTP + 真实 zip。
///
/// 这一层专门抓「打包漏了文件」「还原把凭据也覆盖了」「删书没删干净」
/// 这类只在磁盘上才会暴露的问题，纯 HTTP 测试看不到。
void main() {
  late Directory root;
  late MiniDav dav;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('inkwell_sync_test_');
    Store.root = root;
    dav = MiniDav();
    await dav.start();
  });

  tearDown(() async {
    await dav.stop();
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  SyncConfig cfg() => SyncConfig(
        url: dav.url,
        user: dav.user,
        token: dav.pass,
        deviceId: 'dev-a',
      );

  Book buildBook() {
    final ch = ChapterMeta(id: 'c1', title: '第一章 雪夜', words: 12);
    return Book(
      id: 'b1',
      title: '北行记',
      genre: '武侠',
      volumes: [
        Volume(id: 'v1', title: '第一卷', chapters: [ch]),
      ],
    );
  }

  Future<void> seedLocal({bool withCredential = true}) async {
    final book = buildBook();
    await Repository.saveBooks([book]);
    await Store.writeChapter('b1', 'c1', '　　雪是在子时落下来的。');
    await Repository.saveExtras(
      'b1',
      BookExtras(notes: [InspirationNote(id: 'n1', text: '一条随笔')]),
    );
    if (withCredential) {
      await Repository.saveSync(SyncConfig(url: dav.url, user: dav.user, token: 'secret-token'));
      await Store.writeJson('sync_history.json', {'records': []});
    }
    // 只属于本机的东西，绝不能跟着快照上传
    await Repository.saveDraft('b1', 'c1', '未确认的草稿');
    await Repository.saveHistoryIfNeeded('b1', 'c1', '历史快照', force: true);
    await Store.writeText('exports/全书.txt', '导出的正文');
  }

  test('打包排除凭据、草稿、历史、导出', () async {
    await seedLocal();
    final bytes = await Repository.packForSync();
    final entries = ZipUtil.unpack(bytes).keys.toSet();

    expect(entries, contains('library.json'));
    expect(entries, contains('books/b1/chapters/c1.txt'));
    expect(entries, contains('books/b1/extras.json'));
    expect(entries.any((e) => e.startsWith('drafts/')), isFalse);
    expect(entries.any((e) => e.startsWith('history/')), isFalse);
    expect(entries.any((e) => e.startsWith('exports/')), isFalse);
    expect(entries.contains('sync.json'), isFalse);
    expect(entries.contains('sync_history.json'), isFalse);
  });

  test('上传后清空本机，再下载能完整还原', () async {
    await seedLocal();
    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    final meta = SyncMeta(
      deviceId: 'dev-a',
      deviceName: '测试机',
      at: DateTime.now(),
      books: 1,
      chapters: 1,
      words: 12,
    );
    final up = await svc.push(cfg(), meta: meta);
    expect(up.ok, isTrue, reason: up.message);

    // 模拟换一台设备：清空书库
    await Store.deleteDir('books');
    await Store.deleteRelative('library.json');
    expect(await Repository.loadBooks(), isEmpty);

    final down = await svc.pull(cfg());
    expect(down.ok, isTrue, reason: down.message);

    final books = await Repository.loadBooks();
    expect(books.length, 1);
    expect(books.single.title, '北行记');
    expect(await Store.readChapter('b1', 'c1'), contains('雪是在子时'));
    final extras = await Repository.loadExtras('b1');
    expect(extras.notes.single.text, '一条随笔');
  });

  test('还原不会覆盖本机的同步凭据', () async {
    await seedLocal();
    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'dev-a', deviceName: 't', at: DateTime.now()),
    );

    await Repository.saveSync(SyncConfig(url: dav.url, user: dav.user, token: 'local-only'));
    final down = await svc.pull(cfg());
    expect(down.ok, isTrue, reason: down.message);

    final after = await Repository.loadSync();
    expect(after.token, 'local-only');
  });

  test('还原前会留一份 before-sync 备份', () async {
    await seedLocal();
    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'dev-a', deviceName: 't', at: DateTime.now()),
    );
    await svc.pull(cfg());
    final list = await Repository.listBackups();
    expect(list.any((f) => f.path.contains('before-sync')), isTrue);
  });

  test('云端快照缺 library.json 时拒绝写入，且不动本机', () async {
    await seedLocal();
    final bogus = ZipUtil.pack({'books/b1/chapters/c1.txt': utf8.encode('坏快照')});
    dav.files['inkwell-snapshot.zip'] = bogus;
    dav.files['inkwell-snapshot.json'] = utf8.encode(jsonEncode({
      'deviceId': 'x',
      'deviceName': 'x',
      'at': DateTime.now().toIso8601String(),
      'bytes': bogus.length,
    }));

    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    final r = await svc.pull(cfg());
    expect(r.ok, isFalse);
    expect(r.message, contains('library.json'));

    final books = await Repository.loadBooks();
    expect(books.length, 1);
    expect(await Store.readChapter('b1', 'c1'), contains('雪是在子时'));
  });

  test('合并语义：远端没有的书，本机仍保留（不删书）', () async {
    await seedLocal();
    // 本机再加一本，然后上传
    final second = Book(id: 'b2', title: '长夜将尽');
    await Repository.saveBooks([buildBook(), second]);
    await Store.writeChapter('b2', 'c2', '灯塔');

    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'dev-a', deviceName: 't', at: DateTime.now(), books: 2),
    );

    // 远端：删掉 b2 后重新打包上传（远端快照只有 b1）
    await Repository.saveBooks([buildBook()]);
    await Store.deleteDir('books/b2');
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'dev-a', deviceName: 't', at: DateTime.now(), books: 1),
    );

    // 本机仍留有 b2，再拉取远端快照：b2 不该被删掉
    await Repository.saveBooks([buildBook(), second]);
    await Store.writeChapter('b2', 'c2', '灯塔');
    final down = await svc.pull(cfg());
    expect(down.ok, isTrue, reason: down.message);

    final books = await Repository.loadBooks();
    expect(books.map((b) => b.id), containsAll(['b1', 'b2']));
    expect(await Store.dir('books/b2').exists(), isTrue);
    expect(await Store.readChapter('b2', 'c2'), '灯塔');
  });

  test('合并语义：两边都有的书以快照为准更新，本机独有的正文不被覆盖', () async {
    await seedLocal();
    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);

    // 远端快照：b1 的正文是"远端版"
    await Store.writeChapter('b1', 'c1', '远端版正文');
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'remote', deviceName: 'r', at: DateTime.now(), books: 1),
    );

    // 本机把 b1 正文改成本地版，并另加一本 b3
    await Store.writeChapter('b1', 'c1', '本机版正文');
    final third = Book(id: 'b3', title: '只在本地');
    await Repository.saveBooks([buildBook(), third]);
    await Store.writeChapter('b3', 'c3', '本机独有');

    final down = await svc.pull(cfg());
    expect(down.ok, isTrue, reason: down.message);

    // 重复的书 b1：被快照更新
    expect(await Store.readChapter('b1', 'c1'), '远端版正文');
    // 本机独有的书 b3：还在，正文没被碰
    final books = await Repository.loadBooks();
    expect(books.map((b) => b.id), containsAll(['b1', 'b3']));
    expect(await Store.readChapter('b3', 'c3'), '本机独有');
  });

  test('push 传的是真实 zip，不是空壳', () async {
    await seedLocal();
    final svc = WebDavSyncService(pack: Repository.packForSync, apply: Repository.applySync);
    await svc.push(
      cfg(),
      meta: SyncMeta(deviceId: 'dev-a', deviceName: 't', at: DateTime.now()),
    );
    final raw = Uint8List.fromList(dav.files['inkwell-snapshot.zip']!);
    expect(raw.length, greaterThan(100));
    final entries = ZipUtil.unpack(raw);
    expect(entries.length, greaterThan(2));
  });
}
