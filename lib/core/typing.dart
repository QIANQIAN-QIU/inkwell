import 'package:flutter/services.dart';

/// 段首缩进用普通空格。内置的阿里普惠体没有 U+3000 的字形映射，
/// 用全角空格会出现「文件里有、屏幕上零宽」的假缩进。
const String kParagraphIndent = '    ';

/// 回车后的缩进处理。
///
/// 抽成纯函数是为了能写测试：之前这段逻辑只在「空行」上补缩进，
/// 正常分段永远不触发，肉眼很难第一时间发现。
({String text, int caret}) indentAfterEnter(
  String text,
  int caret, {
  required bool enabled,
  required bool blankLine,
}) {
  if (!enabled || caret <= 0 || caret > text.length) return (text: text, caret: caret);
  if (text[caret - 1] != '\n') return (text: text, caret: caret);
  final after = caret <= text.length ? text.substring(caret) : '';
  // 新行已经是缩进过的，就别再叠一层
  if (after.startsWith('　　') || after.startsWith(kParagraphIndent)) {
    return (text: text, caret: caret);
  }
  final indent = blankLine ? '\n$kParagraphIndent' : kParagraphIndent;
  return (
    text: '${text.substring(0, caret)}$indent${text.substring(caret)}',
    caret: caret + indent.length,
  );
}

class WriteFormatter extends TextInputFormatter {
  WriteFormatter({
    required this.autoIndent,
    required this.blankLine,
    required this.autoPair,
    required this.cnEnSpace,
  });

  final bool autoIndent;
  final bool blankLine;
  final bool autoPair;
  final bool cnEnSpace;

  static const _pairs = {
    '“': '”',
    '‘': '’',
    '（': '）',
    '《': '》',
    '【': '】',
    '「': '」',
    '『': '』',
    '〔': '〕',
  };

  static bool _isAsciiWord(int c) =>
      (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isHan(int c) =>
      (c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF);

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final added = newValue.text.length - oldValue.text.length;
    if (added < 1 || added > 2 || !newValue.selection.isCollapsed) return newValue;
    final offset = newValue.selection.baseOffset;
    // 只接受换行（\n 或 \r\n），避免把粘贴的两个字符当成回车
    if (added == 2 && newValue.text[offset - 2] != '\r') return newValue;
    if (offset <= 0 || offset > newValue.text.length) return newValue;

    final inserted = newValue.text[offset - 1];
    var text = newValue.text;
    var caret = offset;

    // 自动配对括号/引号
    if (autoPair && _pairs.containsKey(inserted)) {
      final closer = _pairs[inserted]!;
      final next = offset < text.length ? text[offset] : '';
      if (next != closer) {
        text = '${text.substring(0, offset)}$closer${text.substring(offset)}';
        caret = offset;
      }
    }

    // 中英文之间补空格
    if (cnEnSpace && caret > 0 && caret <= text.length) {
      final prev = caret > 1 ? text.codeUnitAt(caret - 2) : 0;
      final cur = text.codeUnitAt(caret - 1);
      final prevChar = prev == 0 ? '' : String.fromCharCode(prev);
      if ((_isHan(prev) && _isAsciiWord(cur)) || (_isAsciiWord(prev) && _isHan(cur))) {
        if (prevChar != ' ' && prevChar != '\u3000') {
          text = '${text.substring(0, caret - 1)} ${text.substring(caret - 1)}';
          caret += 1;
        }
      }
    }

    // 回车补缩进。
    // 之前只在「空行」上补，正常分段时 before 是上一段文字、永远不满足条件，
    // 所以首行缩进看着像没生效。这里改成每次回车都补，除非新行本身已经以全角空格开头。
    if (autoIndent && text[caret - 1] == '\n') {
      final r = indentAfterEnter(text, caret, enabled: autoIndent, blankLine: blankLine);
      text = r.text;
      caret = r.caret;
    }

    if (text == newValue.text && caret == offset) return newValue;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: caret));
  }
}


/// 检测「刚刚只插入了一个换行」，并返回补好缩进的结果。
///
/// 为什么不只靠 TextInputFormatter：在 Windows/部分输入法下，
/// 回车的提交路径会绕过 formatter（实测 formatter 里的断点不触发）。
/// 所以监听文本变化时再兜一层，保证回车一定补缩进。
({String text, int caret}) indentOnInsertedNewline(
  String oldText,
  String newText,
  int caret, {
  required bool enabled,
  required bool blankLine,
}) {
  if (!enabled) return (text: newText, caret: caret);

  // 求公共前后缀，插入段可能是 \n，也可能是 \r\n
  var p = 0;
  while (p < oldText.length && p < newText.length && oldText.codeUnitAt(p) == newText.codeUnitAt(p)) {
    p++;
  }
  var s = 0;
  while (s < oldText.length - p &&
      s < newText.length - p &&
      oldText.codeUnitAt(oldText.length - 1 - s) ==
          newText.codeUnitAt(newText.length - 1 - s)) {
    s++;
  }
  final inserted = newText.substring(p, newText.length - s);
  if (inserted.isEmpty) return (text: newText, caret: caret);
  if (inserted.replaceAll('\r', '').replaceAll('\n', '').isNotEmpty) {
    return (text: newText, caret: caret);
  }
  if (!inserted.contains('\n')) return (text: newText, caret: caret);

  final pos = caret >= p && caret <= newText.length - s ? caret : p + inserted.length;
  final after = pos <= newText.length ? newText.substring(pos) : '';
  if (after.startsWith('　　') || after.startsWith(kParagraphIndent)) {
    return (text: newText, caret: caret);
  }
  final indent = blankLine ? '\n$kParagraphIndent' : kParagraphIndent;
  return (
    text: '${newText.substring(0, pos)}$indent${newText.substring(pos)}',
    caret: pos + indent.length,
  );
}
