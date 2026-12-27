import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/data/rich_text.dart';

void main() {
  group('样式区间', () {
    test('插入文字在区间之前：区间整体后移', () {
      final spans = [const RichSpan(start: 5, end: 8, bold: true)];
      final out = adjustForEdit(spans, 'abcdefghij', 'XXabcdefghij');
      expect(out.single.start, 7);
      expect(out.single.end, 10);
      expect(out.single.bold, isTrue);
    });

    test('在区间末尾之后追加：区间不动', () {
      final spans = [const RichSpan(start: 0, end: 3, italic: true)];
      final out = adjustForEdit(spans, 'abc', 'abcdef');
      expect(out.single.start, 0);
      expect(out.single.end, 3);
    });

    test('在区间中间插入：区间尾部被拉伸', () {
      final spans = [const RichSpan(start: 0, end: 6, underline: true)];
      final out = adjustForEdit(spans, 'abcdef', 'abcXXdef');
      expect(out.single.start, 0);
      expect(out.single.end, 8);
    });

    test('区间之前的删除不会影响区间内容长度', () {
      final spans = [const RichSpan(start: 4, end: 6, bold: true)];
      final out = adjustForEdit(spans, 'abcdefg', 'aefg');
      expect(out.single.end - out.single.start, 2);
    });

    test('删除了整个区间后该样式消失', () {
      final spans = [const RichSpan(start: 2, end: 4, bold: true)];
      final out = adjustForEdit(spans, 'abcdef', 'ab');
      expect(out, isEmpty);
    });

    test('开关加粗：选区内整体有则取消，否则加上', () {
      var spans = <RichSpan>[];
      final (on, applied) = toggleStyle(spans, 0, 3, RichStyle.bold);
      expect(applied, isTrue);
      expect(hasStyleAt(on, 0, 3, RichStyle.bold), isTrue);

      final (off, applied2) = toggleStyle(on, 0, 3, RichStyle.bold);
      expect(applied2, isFalse);
      expect(hasStyleAt(off, 0, 3, RichStyle.bold), isFalse);
    });

    test('取消加粗时只抠掉选中部分，旁边保留', () {
      final spans = [const RichSpan(start: 0, end: 6, bold: true)];
      final (out, _) = toggleStyle(spans, 2, 4, RichStyle.bold);
      expect(hasStyleAt(out, 0, 2, RichStyle.bold), isTrue);
      expect(hasStyleAt(out, 2, 4, RichStyle.bold), isFalse);
      expect(hasStyleAt(out, 4, 6, RichStyle.bold), isTrue);
    });

    test('只覆盖一半时不算"已有该样式"', () {
      final spans = [const RichSpan(start: 0, end: 3, bold: true)];
      expect(hasStyleAt(spans, 0, 6, RichStyle.bold), isFalse);
    });

    test('上色会覆盖旧颜色片段，不留重叠', () {
      final spans = [const RichSpan(start: 0, end: 4, color: 0xFFFF0000)];
      final out = setColor(spans, 2, 6, 0xFF0000FF);
      expect(out.length, 2);
      expect(out[0].end, 2);
      expect(out[1].start, 2);
      expect(out[1].color, 0xFF0000FF);
    });

    test('字号为空表示恢复默认', () {
      final spans = [const RichSpan(start: 0, end: 3, size: 24)];
      final out = setSize(spans, 0, 3, null);
      expect(out, isEmpty);
    });

    test('序列化往返', () {
      final span = const RichSpan(
        start: 1,
        end: 5,
        bold: true,
        italic: true,
        underline: true,
        color: 0xFF112233,
        size: 22,
      );
      final back = RichSpan.fromJson(span.toJson());
      expect(back.start, 1);
      expect(back.end, 5);
      expect(back.bold && back.italic && back.underline, isTrue);
      expect(back.color, 0xFF112233);
      expect(back.size, 22);
    });

    test('坏数据不炸，直接丢弃', () {
      final list = RichSpan.listFromJson([
        {'s': 0, 'e': 2, 'b': 1},
        {'s': 'x'},
        null,
      ]);
      expect(list.length, 1);
    });
  });
}
