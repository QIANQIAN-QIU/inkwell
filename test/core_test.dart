import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/core/wordcount.dart';
import 'package:inkwell/core/zip.dart';
import 'package:inkwell/data/repository.dart';
import 'package:inkwell/data/sync_service.dart';
import 'package:inkwell/models/models.dart';

void main() {
  SyncMeta meta({int books = 1, int words = 1000}) => SyncMeta(
        deviceId: 'dev',
        deviceName: 'test',
        at: DateTime.now(),
        books: books,
        words: words,
      );

  group('字数统计', () {
    test('纯中文逐字计', () {
      expect(TextCounter.count('你好世界'), 4);
      // 全角空格不计入，汉字 6 个
      expect(TextCounter.count('　全角空格不算　'), 6);
      // 反向用例：全角空格若被算成字，结果会变成 8
      expect(TextCounter.count('　全角空格不算　'), isNot(8));
    });

    test('英文按词计', () {
      expect(TextCounter.count('hello world'), 2);
      expect(TextCounter.count("it's a test"), 3);
      // 反向用例：字母数字混合仍算一个词
      expect(TextCounter.count('abc123'), 1);
    });

    test('标点可开关', () {
      const s = '你好，world！';
      expect(TextCounter.count(s), 5);
      expect(TextCounter.count(s, countPunctuation: false), 3);
      // 反向用例：关掉标点后不应把中文也算掉
      expect(TextCounter.count('你好世界', countPunctuation: false), 4);
    });

    test('空文本与纯空白', () {
      expect(TextCounter.count(''), 0);
      expect(TextCounter.count('   \n\t  '), 0);
      // 反向用例：只有一个标点也应算 1
      expect(TextCounter.count('。'), 1);
    });

    test('段落与行数', () {
      expect(TextCounter.paragraphs('一段\n\n二段\n'), 2);
      expect(TextCounter.paragraphs('   '), 0);
      expect(TextCounter.lines('a\nb\nc'), 3);
    });

    test('数字格式化', () {
      expect(groupDigits(1234567), '1,234,567');
      expect(shortNumber(9999), '9999');
      expect(shortNumber(12345), '1.2 万');
      expect(shortNumber(1234567), '123 万');
    });
  });

  group('ZIP 打包与还原', () {
    test('往返一致（含中文名与二进制）', () {
      final rand = Random(7);
      final entries = <String, List<int>>{
        'library.json': utf8.encode('{"books":[]}'),
        'books/风格测试/chapters/a.txt': utf8.encode('第一章　风起\n　　他抬头看了看天。'),
        'bin/random.bin': List.generate(4096, (_) => rand.nextInt(256)),
        'empty.txt': <int>[],
      };
      final packed = ZipUtil.pack(entries);
      expect(packed.length, greaterThan(0));

      final restored = ZipUtil.unpack(packed);
      expect(restored.keys.toSet(), entries.keys.toSet());
      for (final k in entries.keys) {
        expect(restored[k], equals(entries[k]), reason: '内容应逐字节一致：$k');
      }
    });

    test('大文本可压缩且不丢内容', () {
      final text = List.generate(2000, (i) => '第$i段：这是一段用来测试压缩的重复文本。').join('\n');
      final packed = ZipUtil.pack({'big.txt': utf8.encode(text)});
      // 高度重复的文本应明显小于原文
      expect(packed.length, lessThan(text.length));
      final back = ZipUtil.unpack(packed)['big.txt']!;
      expect(utf8.decode(back), text);
    });

    test('CRC32 与已知向量一致', () {
      // "123456789" 的标准 CRC-32 = 0xCBF43926
      expect(ZipUtil.crc32(utf8.encode('123456789')), 0xCBF43926);
    });

    test('非法数据应抛异常而不是返回空 map', () {
      expect(() => ZipUtil.unpack(Uint8List.fromList([1, 2, 3, 4])), throwsFormatException);
    });
  });

  group('数据模型序列化', () {
    test('Book 往返', () {
      final book = Book(
        id: 'b1',
        title: '测试书',
        genre: '仙侠',
        synopsis: '一句话简介',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章', words: 1234, status: 'done'),
          ]),
        ],
      );
      final back = Book.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, dynamic>);
      expect(back.title, '测试书');
      expect(back.volumes.length, 1);
      expect(back.volumes.first.chapters.first.words, 1234);
      expect(back.words, 1234);
      expect(back.chapterCount, 1);
    });

    test('损坏/缺字段时不应崩溃', () {
      final book = Book.fromJson({'id': 'x'});
      expect(book.title, '未命名');
      expect(book.volumes, isEmpty);
      final extras = BookExtras.fromJson({});
      expect(extras.characters, isEmpty);
      final stats = StatsData.fromJson({});
      expect(stats.dailyGoal, 3000);
    });

    test('统计增量与连续天数', () {
      final s = StatsData();
      final today = DateTime.now();
      s.addWords(today, 500);
      s.addWords(today, -200);
      expect(s.wordsOn(today), 300);
      // 反向用例：扣成负数应夹到 0
      s.addWords(today, -9999);
      expect(s.wordsOn(today), 0);

      final s2 = StatsData();
      s2.addWords(today, 100);
      s2.addWords(today.subtract(const Duration(days: 1)), 100);
      s2.addWords(today.subtract(const Duration(days: 2)), 100);
      expect(s2.streak, 3);
      // 反向用例：中间断一天，连续天数只到今天
      final s3 = StatsData();
      s3.addWords(today, 100);
      s3.addWords(today.subtract(const Duration(days: 2)), 100);
      expect(s3.streak, 1);
    });

    test('偏好默认值可被覆盖', () {
      final p = EditorPrefs.fromJson({'fontSize': 22, 'autoIndent': false});
      expect(p.fontSize, 22);
      expect(p.autoIndent, false);
      expect(p.theme, 'paper');
    });
  });

  group('同步（演示实现）', () {
    final cfg = SyncConfig(
      url: 'https://dav.example.com/dav/',
      user: 'u',
      token: 'p',
    );

    test('配置不全直接失败，不会假装成功', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final r = await svc.push(SyncConfig(), meta: meta());
      expect(r.ok, isFalse);
      expect(r.stage, SyncStage.failed);
      expect(r.message, contains('地址'));
    });

    test('协议不合法要拦住', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final bad = await svc.probe(SyncConfig(
        url: 'ftp://x/y',
        user: 'u',
        token: 'p',
      ));
      expect(bad.ok, isFalse);
      expect(bad.error, contains('http'));
      // 反向用例：合法的 https 配置应通过
      final ok = await svc.probe(cfg);
      expect(ok.ok, isTrue);
    });

    test('缺账号或密码也要拦住（不能等到 401 才发现）', () {
      expect(validateSyncConfig(SyncConfig(url: 'https://a/b')), contains('账号'));
      expect(
        validateSyncConfig(SyncConfig(url: 'https://a/b', user: 'u')),
        contains('密码'),
      );
      expect(validateSyncConfig(cfg), isNull);
    });

    test('完整走完阶段，并明确标注为演示', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final stages = <SyncStage>[];
      final r = await svc.push(cfg, meta: meta(), onProgress: (p) => stages.add(p.stage));
      expect(r.ok, isTrue);
      expect(stages, contains(SyncStage.packing));
      expect(stages.last, SyncStage.done);
      // 关键：演示实现必须自曝身份，不能伪装成真的上传了
      expect(r.message, contains('未上传'));
    });

    test('中途取消返回 cancelled', () async {
      final svc = StubSyncService(stepDelay: const Duration(milliseconds: 80));
      final future = svc.push(cfg, meta: meta());
      await Future<void>.delayed(const Duration(milliseconds: 30));
      svc.cancel();
      final r = await future;
      expect(r.ok, isFalse);
      expect(r.stage, SyncStage.cancelled);
    });
  });

  group('同步决策', () {
    final t0 = DateTime.parse('2026-01-01T10:00:00');

    test('远端没有快照时上传', () {
      expect(
        planSync(localAt: t0, lastPushAt: null, remoteAt: null, remoteExists: false, hasLocalBooks: true),
        SyncPlan.upload,
      );
    });

    test('本机没有书时下载', () {
      expect(
        planSync(localAt: null, lastPushAt: null, remoteAt: t0, remoteExists: true, hasLocalBooks: false),
        SyncPlan.download,
      );
    });

    test('只有本机动过就上传', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(minutes: 5)),
          lastPushAt: t0,
          remoteAt: t0,
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.upload,
      );
    });

    test('只有远端动过就下载', () {
      expect(
        planSync(
          localAt: t0,
          lastPushAt: t0,
          remoteAt: t0.add(const Duration(minutes: 5)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.download,
      );
    });

    test('两边都动过要报冲突，绝不静默覆盖', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(minutes: 5)),
          lastPushAt: t0,
          remoteAt: t0.add(const Duration(minutes: 6)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.conflict,
      );
    });

    test('刚上传完的几秒误差不算远端有新改动', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(seconds: 1)),
          lastPushAt: t0,
          remoteAt: t0.subtract(const Duration(seconds: 1)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.upToDate,
      );
    });

    test('都没有改动时无事可做', () {
      expect(
        planSync(localAt: t0, lastPushAt: t0, remoteAt: t0, remoteExists: true, hasLocalBooks: true),
        SyncPlan.upToDate,
      );
    });
  });

  group('同步记录', () {
    test('历史记录只保留上限条数', () {
      final h = SyncHistory(maxRecords: 3);
      for (var i = 0; i < 10; i++) {
        h.add(SyncRecord(
          at: DateTime.now(),
          direction: 'push',
          ok: true,
          message: '第 $i 次',
        ));
      }
      expect(h.records.length, 3);
      // 最新的在最前
      expect(h.records.first.message, '第 9 次');
    });

    test('同步记录可序列化往返', () {
      final h = SyncHistory()
        ..add(SyncRecord(
          at: DateTime.parse('2026-01-02T03:04:05'),
          direction: 'pull',
          ok: false,
          message: '云端没有备份',
        ));
      final back = SyncHistory.fromJson(jsonDecode(jsonEncode(h.toJson())) as Map<String, dynamic>);
      expect(back.records.single.directionLabel, '下载');
      expect(back.records.single.ok, isFalse);
      expect(back.records.single.at.year, 2026);
    });
  });

  group('草稿恢复', () {
    test('预览会压平换行并截断', () {
      final d = DraftInfo(
        bookId: 'b',
        chapterId: 'c',
        savedAt: DateTime.now(),
        body: '　　第一段。\n\n　　第二段。${'字' * 80}',
      );
      expect(d.preview.contains('\n'), isFalse);
      expect(d.preview.length, lessThanOrEqualTo(41));
      expect(d.length, greaterThan(80));
    });

    test('空白草稿预览为空串，不抛异常', () {
      final d = DraftInfo(
        bookId: 'b',
        chapterId: 'c',
        savedAt: DateTime.now(),
        body: '   \n  \t ',
      );
      expect(d.preview, '');
    });
  });


}
