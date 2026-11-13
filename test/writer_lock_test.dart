import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/data/sensitive.dart';
import 'package:inkwell/data/writer_lock.dart';
import 'package:inkwell/models/models.dart';

void main() {
  group('强制锁定', () {
    test('字数模式：达到目标才算完成，达标前不算', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.word,
        targetWords: 500,
        baseWords: 1000,
      );
      expect(lock.isSatisfied(1200), isFalse); // 只写了 200
      expect(lock.isSatisfied(1500), isTrue); // 写了 500
      expect(lock.doneWords(1600), 600);
    });

    test('时间模式：只看累计前台秒数', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.time,
        targetWords: 0,
        targetMinutes: 2,
        activeSeconds: 60,
      );
      expect(lock.isSatisfied(0), isFalse);
      lock.activeSeconds = 120;
      expect(lock.isSatisfied(0), isTrue);
    });

    test('混合模式：两个目标都达成才解锁', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.mixed,
        targetWords: 300,
        targetMinutes: 1,
      );
      lock.activeSeconds = 60;
      expect(lock.isSatisfied(300), isTrue);
      lock.activeSeconds = 59;
      expect(lock.isSatisfied(300), isFalse);
      lock.activeSeconds = 60;
      expect(lock.isSatisfied(299), isFalse);
    });

    test('上限字数到了就解锁，防止误锁死', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.word,
        targetWords: 5000,
        upperWords: 800,
      );
      expect(lock.isSatisfied(700), isFalse);
      expect(lock.isSatisfied(800), isTrue);
    });

    test('固定结束时间到了自动解锁', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.word,
        targetWords: 9999,
        endAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );
      expect(lock.isSatisfied(0), isTrue);
    });

    test('随机模式目标在合理区间，且保留密码', () {
      for (var i = 0; i < 20; i++) {
        final lock = WriterLock.random(password: 'letmein');
        expect(lock.targetWords, inInclusiveRange(500, 3000));
        expect(lock.targetMinutes, inInclusiveRange(15, 60));
        expect(lock.targetWords % 100, 0);
        expect(lock.password, 'letmein');
      }
    });

    test('序列化往返不丢字段', () {
      final lock = WriterLock(
        active: true,
        mode: LockMode.mixed,
        targetWords: 1200,
        targetMinutes: 45,
        upperWords: 6000,
        password: 'p',
        activeSeconds: 88,
        baseWords: 300,
      );
      final back = WriterLock.fromJson(lock.toJson());
      expect(back.mode, LockMode.mixed);
      expect(back.targetWords, 1200);
      expect(back.targetMinutes, 45);
      expect(back.password, 'p');
      expect(back.activeSeconds, 88);
      expect(back.baseWords, 300);
    });
  });

  group('敏感词处理方式', () {
    const text = '这里有一个违禁词和另一个违禁词。';
    final hits = findHits(text, ['违禁词']);

    test('只高亮时正文一个字都不改', () {
      expect(applySensitiveMode(text, hits, 'highlight'), text);
    });

    test('替换为＊：长度不变，词被抹掉', () {
      final out = applySensitiveMode(text, hits, 'mask');
      expect(out.length, text.length);
      expect(out.contains('违禁词'), isFalse);
    });

    test('加分隔线：保留首字，其余变成·，长度不变', () {
      final out = applySensitiveMode(text, hits, 'split');
      expect(out.length, text.length);
      expect(out.contains('违·禁·词'), isFalse); // 实现是首字 + ·，不是逐字
      expect(out.contains('违··'), isTrue);
    });

    test('没有命中时原样返回', () {
      expect(applySensitiveMode('干净文本', const [], 'mask'), '干净文本');
    });
  });

  group('新字段往返', () {
    test('Book 的频道/标签/目标/封面能存能读', () {
      final book = Book(
        id: 'b',
        title: '北行记',
        channel: '女频',
        genre: '悬疑',
        tags: ['群像', '复仇'],
        targetWords: 300000,
        coverPath: r'D:\cover.png',
      );
      final back = Book.fromJson(book.toJson());
      expect(back.channel, '女频');
      expect(back.tags, ['群像', '复仇']);
      expect(back.targetWords, 300000);
      expect(back.coverPath, r'D:\cover.png');
      expect(back.targetProgress, 0);
    });

    test('旧数据没有新字段时给默认值', () {
      final back = Book.fromJson({'id': 'x', 'title': '旧书'});
      expect(back.channel, '男频');
      expect(back.tags, isEmpty);
      expect(back.targetWords, 0);
    });

    test('大纲分类与父子关系', () {
      final it = OutlineItem(
        id: 'o',
        title: '子节点',
        category: 'character',
        parentId: 'p',
      );
      final back = OutlineItem.fromJson(it.toJson());
      expect(back.category, 'character');
      expect(back.parentId, 'p');
    });

    test('随笔名称可空，读写不丢', () {
      final n = InspirationNote(id: 'n', title: '雪夜', text: '火光照着半边脸');
      expect(InspirationNote.fromJson(n.toJson()).title, '雪夜');
      expect(InspirationNote.fromJson({'id': 'x', 'text': 't'}).title, '');
    });

    test('人物卡特长与标志', () {
      final c = CharacterCard(id: 'c', name: '沈砚', specialty: '记路', mark: '捏袖口');
      final back = CharacterCard.fromJson(c.toJson());
      expect(back.specialty, '记路');
      expect(back.mark, '捏袖口');
    });
  });
}
