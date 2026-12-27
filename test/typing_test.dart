import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:inkwell/core/typing.dart';

void main() {
  _formatterTests();
  _listenerTests();
  _crlfTests();

  group('回车缩进', () {
    test('正常分段：行尾回车后补两个全角空格', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: true, blankLine: false);
      expect(r.text, '第一段。\n    ');
      expect(r.caret, r.text.length);
    });

    test('段间空行模式：先多一个空行再缩进', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: true, blankLine: true);
      expect(r.text, '第一段。\n\n    ');
    });

    test('开关关闭时不动', () {
      const text = '第一段。\n';
      final r = indentAfterEnter(text, text.length, enabled: false, blankLine: false);
      expect(r.text, text);
    });

    test('新行已经有缩进时不会叠第二层', () {
      const text = '第一段。\n    ';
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

void _formatterTests() {
  group('WriteFormatter 回车缩进（真实输入值）', () {
    WriteFormatter f({bool autoIndent = true, bool blankLine = false}) => WriteFormatter(
          autoIndent: autoIndent,
          blankLine: blankLine,
          autoPair: false,
          cnEnSpace: false,
        );

    test('在段落末尾回车：新行有两个全角空格', () {
      const old = TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 3),
      );
      const now = TextEditingValue(
        text: 'abc\n',
        selection: TextSelection.collapsed(offset: 4),
      );
      final out = f().formatEditUpdate(old, now);
      expect(out.text, 'abc\n    ');
      expect(out.selection.baseOffset, out.text.length);
    });

    test('段间空行模式：回车后先空一行再缩进', () {
      const old = TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 3),
      );
      const now = TextEditingValue(
        text: 'abc\n',
        selection: TextSelection.collapsed(offset: 4),
      );
      final out = f(blankLine: true).formatEditUpdate(old, now);
      expect(out.text, 'abc\n\n    ');
    });

    test('关闭开关时保持原样', () {
      const old = TextEditingValue(
        text: 'abc',
        selection: TextSelection.collapsed(offset: 3),
      );
      const now = TextEditingValue(
        text: 'abc\n',
        selection: TextSelection.collapsed(offset: 4),
      );
      final out = f(autoIndent: false).formatEditUpdate(old, now);
      expect(out.text, 'abc\n');
    });

    test('新行已有缩进不叠加', () {
      const old = TextEditingValue(
        text: 'abc\n    ',
        selection: TextSelection.collapsed(offset: 4),
      );
      const now = TextEditingValue(
        text: 'abc\n\n    ',
        selection: TextSelection.collapsed(offset: 5),
      );
      final out = f().formatEditUpdate(old, now);
      expect(out.text, 'abc\n\n    ');
    });
  });
}

void _listenerTests() {
  group('监听兜底的换行缩进', () {
    test('只插入一个换行时补两个全角空格', () {
      final r = indentOnInsertedNewline('abc', 'abc\n', 4,
          enabled: true, blankLine: false);
      expect(r.text, 'abc\n    ');
      expect(r.caret, r.text.length);
    });

    test('段间空行模式', () {
      final r = indentOnInsertedNewline('abc', 'abc\n', 4,
          enabled: true, blankLine: true);
      expect(r.text, 'abc\n\n    ');
    });

    test('普通打字不误触发', () {
      final r = indentOnInsertedNewline('abc', 'abcd', 4,
          enabled: true, blankLine: false);
      expect(r.text, 'abcd');
    });

    test('关闭开关不处理', () {
      final r = indentOnInsertedNewline('abc', 'abc\n', 4,
          enabled: false, blankLine: false);
      expect(r.text, 'abc\n');
    });
  });
}

void _crlfTests() {
  group('CRLF 回车缩进', () {
    test('\\r\\n 也补两个全角空格', () {
      final r = indentOnInsertedNewline('abc', 'abc\r\n', 5,
          enabled: true, blankLine: false);
      expect(r.text, 'abc\r\n    ');
    });

    test('formatter 接受 \\r\\n', () {
      final f = WriteFormatter(
        autoIndent: true, blankLine: false, autoPair: false, cnEnSpace: false);
      const old = TextEditingValue(text: 'abc', selection: TextSelection.collapsed(offset: 3));
      const now = TextEditingValue(text: 'abc\r\n', selection: TextSelection.collapsed(offset: 5));
      final out = f.formatEditUpdate(old, now);
      expect(out.text, 'abc\r\n    ');
    });

    test('粘贴两个普通字符不触发', () {
      final r = indentOnInsertedNewline('abc', 'abcXY', 5,
          enabled: true, blankLine: false);
      expect(r.text, 'abcXY');
    });
  });
}
