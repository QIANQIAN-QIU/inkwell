import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/data/sensitive.dart';

void main() {
  group('敏感词检测', () {
    test('找出全部命中并给出偏移', () {
      const text = '他说的那句违禁词，还有第二个违禁词。';
      final hits = findHits(text, ['违禁词']);
      expect(hits.length, 2);
      expect(text.substring(hits[0].start, hits[0].end), '违禁词');
      expect(text.substring(hits[1].start, hits[1].end), '违禁词');
    });

    test('重叠时只保留最长的那条，不产生互相包含的重复项', () {
      const text = '这里有一个敏感词汇。';
      final hits = findHits(text, ['敏感', '敏感词']);
      expect(hits.length, 1);
      expect(hits.single.word, '敏感词');
    });

    test('英文不区分大小写', () {
      final hits = findHits('BadWord and badword', ['badword']);
      expect(hits.length, 2);
    });

    test('空词表 / 空正文直接返回空，不抛异常', () {
      expect(findHits('随便什么', []), isEmpty);
      expect(findHits('', ['词']), isEmpty);
      expect(findHits('文本', ['  ', '']), isEmpty);
    });

    test('替换后长度不变（平台按字数结算）', () {
      const text = '违禁词和普通词混在一起，违禁词又出现一次。';
      final hits = findHits(text, ['违禁词']);
      final masked = maskHits(text, hits);
      expect(masked.length, text.length);
      expect(masked.contains('违禁词'), isFalse);
      expect(masked, contains('＊'));
    });

    test('没有命中时原文返回，不会把标点也替换掉', () {
      const text = '干干净净的一段。';
      final hits = findHits(text, ['违禁']);
      expect(maskHits(text, hits), text);
    });

    test('上下文带省略号，换行被压平', () {
      const text = '第一行\n第二行出现了违禁词，后面还有内容。';
      final hit = findHits(text, ['违禁词']).single;
      final ctx = hitContext(text, hit, radius: 6);
      expect(ctx.startsWith('…'), isTrue);
      expect(ctx.contains('\n'), isFalse);
    });
  });
}
