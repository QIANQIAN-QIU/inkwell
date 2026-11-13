/// 自定义敏感词检测。
///
/// 词表完全由用户维护：不同平台的红线不一样，内置一份「通用词库」
/// 既不准也容易误伤，所以这里只提供能力，不替用户决定什么算敏感。
library;

class SensitiveHit {
  const SensitiveHit({required this.start, required this.end, required this.word});

  final int start;
  final int end;
  final String word;

  int get length => end - start;
}

/// 在正文里找命中。英文不区分大小写，中文按原样。
///
/// 命中之间不重叠：同一段文字里「敏感」和「敏感词」同时存在时，
/// 优先记长的那条，避免列表里出现一堆互相包含的重复项。
List<SensitiveHit> findHits(String text, List<String> words) {
  if (text.isEmpty || words.isEmpty) return const [];
  final normalized = words
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  if (normalized.isEmpty) return const [];

  final lower = text.toLowerCase();
  final hits = <SensitiveHit>[];
  var i = 0;
  while (i < text.length) {
    SensitiveHit? found;
    for (final w in normalized) {
      final needle = w.toLowerCase();
      if (lower.startsWith(needle, i)) {
        found = SensitiveHit(start: i, end: i + needle.length, word: w);
        break; // 已经按长度倒序，先命中的就是最长的
      }
    }
    if (found != null) {
      hits.add(found);
      i = found.end;
    } else {
      i++;
    }
  }
  return hits;
}

/// 把命中替换成等长的屏蔽符，保持字数不变（平台按字数结算，别越改越少）。
String maskHits(String text, List<SensitiveHit> hits, {String mask = '＊'}) {
  if (hits.isEmpty) return text;
  final buffer = StringBuffer();
  var cursor = 0;
  for (final h in hits) {
    if (h.start < cursor) continue;
    buffer.write(text.substring(cursor, h.start));
    buffer.write(mask * h.length);
    cursor = h.end;
  }
  buffer.write(text.substring(cursor));
  return buffer.toString();
}

/// 命中上下文，给列表用。
String hitContext(String text, SensitiveHit hit, {int radius = 12}) {
  final start = (hit.start - radius).clamp(0, text.length);
  final end = (hit.end + radius).clamp(0, text.length);
  final before = text.substring(start, hit.start).replaceAll('\n', ' ');
  final after = text.substring(hit.end, end).replaceAll('\n', ' ');
  return '…$before${hit.word}$after…';
}

/// 按用户选择的处理方式改写正文。
///
/// - mask：整词换成等长 ＊（平台按字数结算，不能越改越少）
/// - split：保留首字，其余用 · 隔开，例如「霸气」→「霸·」
/// - highlight：不改正文，只靠编辑器高亮
String applySensitiveMode(String text, List<SensitiveHit> hits, String mode) {
  if (hits.isEmpty || mode == 'highlight') return text;
  final buffer = StringBuffer();
  var cursor = 0;
  for (final h in hits) {
    if (h.start < cursor) continue;
    buffer.write(text.substring(cursor, h.start));
    if (mode == 'split') {
      final word = text.substring(h.start, h.end);
      buffer.write(word.isEmpty ? '' : '${word[0]}${'·' * (word.length - 1)}');
    } else {
      buffer.write('＊' * h.length);
    }
    cursor = h.end;
  }
  buffer.write(text.substring(cursor));
  return buffer.toString();
}
