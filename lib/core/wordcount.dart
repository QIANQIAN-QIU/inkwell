/// 字数统计口径。
///
/// 灵感来自中文网文平台的通用做法，但实现独立：
/// - 中日韩统一表意文字（含扩展区）逐字计 1；
/// - 连续的拉丁字母 / 数字串按「一个词」计 1；
/// - 标点、符号默认计入（可关闭）。
class TextCounter {
  TextCounter._();

  static bool _isHan(int code) {
    return (code >= 0x4E00 && code <= 0x9FFF) || // 基本区
        (code >= 0x3400 && code <= 0x4DBF) || // 扩展 A
        (code >= 0xF900 && code <= 0xFAFF) || // 兼容表意
        (code >= 0x20000 && code <= 0x2FA1F); // 扩展 B+
  }

  /// 标点与符号：中文标点区、全角区（排除全角字母数字）、ASCII 符号。
  static bool _isPunct(int code) {
    if (code >= 0x3000 && code <= 0x303F) return true;
    if (code >= 0xFF00 && code <= 0xFFEF) {
      final isFullWidthAlnum = (code >= 0xFF10 && code <= 0xFF19) ||
          (code >= 0xFF21 && code <= 0xFF3A) ||
          (code >= 0xFF41 && code <= 0xFF5A);
      return !isFullWidthAlnum;
    }
    if (code >= 0x21 && code <= 0x2F) return true;
    if (code >= 0x3A && code <= 0x40) return true;
    if (code >= 0x5B && code <= 0x60) return true;
    if (code >= 0x7B && code <= 0x7E) return true;
    // 常见通用标点
    if (code >= 0x2010 && code <= 0x2027) return true;
    if (code == 0x2026 || code == 0x2014) return true;
    return false;
  }

  static bool _isWordChar(int code) {
    return (code >= 0x30 && code <= 0x39) ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        code == 0x27 || // '
        code == 0x2D || // -
        code == 0x5F; // _
  }

  static bool _isSpace(int code) => code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D || code == 0x3000;

  /// 统计字数。[countPunctuation] 为 false 时，纯标点符号将被忽略。
  static int count(String text, {bool countPunctuation = true}) {
    if (text.isEmpty) return 0;
    var total = 0;
    var inWord = false;
    for (final rune in text.runes) {
      if (_isSpace(rune)) {
        inWord = false;
        continue;
      }
      if (_isWordChar(rune)) {
        if (!inWord) {
          total++;
          inWord = true;
        }
        continue;
      }
      inWord = false;
      if (_isHan(rune)) {
        total++;
      } else if (_isPunct(rune)) {
        if (countPunctuation) total++;
      } else {
        // emoji、全角字母等其它可见字符
        total++;
      }
    }
    return total;
  }

  /// 不含空白的字符数（用于「字符数」显示）。
  static int chars(String text) {
    var n = 0;
    for (final r in text.runes) {
      if (!_isSpace(r)) n++;
    }
    return n;
  }

  static int paragraphs(String text) {
    if (text.trim().isEmpty) return 0;
    return text
        .split(RegExp(r'\n+'))
        .where((e) => e.trim().isNotEmpty)
        .length;
  }

  static int lines(String text) => text.isEmpty ? 0 : '\n'.allMatches(text).length + 1;

  /// 估算阅读时长（分钟），按中文 400 字/分钟。
  static int readingMinutes(int words) => (words / 400).ceil();
}

/// 把秒数格式化成 mm:ss 或 h:mm:ss。
String formatDuration(int seconds) {
  if (seconds < 0) seconds = 0;
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// 千分位数字，避免引入 intl。
String groupDigits(int n) {
  final s = n.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return (n < 0 ? '-' : '') + buf.toString();
}

/// 中文习惯的字数缩写：12345 -> 1.2 万
String shortNumber(int n) {
  if (n < 10000) return '$n';
  final w = n / 10000;
  return w >= 100 ? '${w.toStringAsFixed(0)} 万' : '${w.toStringAsFixed(1)} 万';
}
