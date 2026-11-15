import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/core/typing.dart';

void main() {
  group('回车缩进', () {
    test('正常分段：行尾回车后补两个全角空格', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: true, blankLine: false);
      expect(r.text, '第一段。\n　　');
      expect(r.caret, r.text.length);
    });

    test('段间空行模式：先多一个空行再缩进', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: true, blankLine: true);
      expect(r.text, '第一段。\n\n　　');
    });

    test('开关关闭时不动', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: false, blankLine: false);
      expect(r.text, text);
    });

    test('新行已经有缩进时不会叠第二层', () {
      const text = '第一段。\n　　';
      final r = indentAfterEnter(text, 5, enabled: true, blankLine: false);
      expect(r.text, text);
    });

    test('不是回车触发就不处理', () {
      const text = '第一段。';
      final r = indentAfterEnter(text, text.length, enabled: true, blankLine: false);
      expect(r.text, text);
    });
  });
}
