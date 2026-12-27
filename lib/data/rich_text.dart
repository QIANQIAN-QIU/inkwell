/// 富文本样式区间。
///
/// 正文仍是纯文本（导出、同步、断电恢复都不受影响），
/// 加粗/斜体/下划线/颜色/字号这些"表现层"单独存一份区间表。
/// 这样既不用把 Quill Delta 那套搬进来，也不至于让 B/I/U 变成假按钮。
library;

enum RichStyle { bold, italic, underline }

class RichSpan {
  const RichSpan({
    required this.start,
    required this.end,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.size,
  });

  final int start;
  final int end;
  final bool bold;
  final bool italic;
  final bool underline;

  /// 0xAARRGGBB
  final int? color;

  /// 相对字号（pt），null 表示跟随全局
  final double? size;

  bool get isEmpty => end <= start;

  RichSpan copyWith({
    int? start,
    int? end,
    bool? bold,
    bool? italic,
    bool? underline,
    int? color,
    double? size,
    bool clearColor = false,
    bool clearSize = false,
  }) =>
      RichSpan(
        start: start ?? this.start,
        end: end ?? this.end,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        color: clearColor ? null : (color ?? this.color),
        size: clearSize ? null : (size ?? this.size),
      );

  Map<String, dynamic> toJson() => {
        's': start,
        'e': end,
        if (bold) 'b': 1,
        if (italic) 'i': 1,
        if (underline) 'u': 1,
        if (color != null) 'c': color,
        if (size != null) 'z': size,
      };

  factory RichSpan.fromJson(Map<String, dynamic> j) => RichSpan(
        start: (j['s'] as num?)?.toInt() ?? 0,
        end: (j['e'] as num?)?.toInt() ?? 0,
        bold: j['b'] == 1,
        italic: j['i'] == 1,
        underline: j['u'] == 1,
        color: (j['c'] as num?)?.toInt(),
        size: (j['z'] as num?)?.toDouble(),
      );

  static List<RichSpan> listFromJson(List? raw) {
    if (raw == null) return [];
    return raw
        .map((e) {
          try {
            return RichSpan.fromJson((e as Map).cast<String, dynamic>());
          } catch (_) {
            return null;
          }
        })
        .whereType<RichSpan>()
        .where((e) => !e.isEmpty)
        .toList();
  }

  static List<Map<String, dynamic>> listToJson(List<RichSpan> spans) =>
      spans.map((e) => e.toJson()).toList();
}

/// 编辑正文后同步样式区间。
///
/// 用「公共前缀 + 公共后缀」定位被替换的那一段：
/// - 区间整个在改动点之前：不动；
/// - 整个在之后：整体平移；
/// - 跨过改动点：只拉伸/收缩尾部，避免样式跑到别的段上。
List<RichSpan> adjustForEdit(List<RichSpan> spans, String oldText, String newText) {
  if (spans.isEmpty || oldText == newText) return spans;
  var prefix = 0;
  final minLen = oldText.length < newText.length ? oldText.length : newText.length;
  while (prefix < minLen && oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < minLen - prefix &&
      oldText.codeUnitAt(oldText.length - 1 - suffix) ==
          newText.codeUnitAt(newText.length - 1 - suffix)) {
    suffix++;
  }
  final oldChangeEnd = oldText.length - suffix;
  final newChangeEnd = newText.length - suffix;
  final delta = newChangeEnd - oldChangeEnd;

  final out = <RichSpan>[];
  for (final r in spans) {
    if (r.end <= prefix) {
      out.add(r);
    } else if (r.start >= oldChangeEnd) {
      out.add(r.copyWith(start: r.start + delta, end: r.end + delta));
    } else {
      var end = r.end + delta;
      if (end < r.start + 1) end = r.start + 1;
      if (end > newText.length) end = newText.length;
      if (end > r.start) out.add(r.copyWith(end: end));
    }
  }
  return out.where((e) => e.end > e.start).toList();
}

/// 选区里是否已经整体拥有某个样式。
bool hasStyleAt(List<RichSpan> spans, int start, int end, RichStyle style) {
  if (end <= start) return false;
  var covered = 0;
  for (final r in spans) {
    if (r.start > start || r.end < end) continue;
    final on = switch (style) {
      RichStyle.bold => r.bold,
      RichStyle.italic => r.italic,
      RichStyle.underline => r.underline,
    };
    if (on) covered = end - start;
  }
  return covered >= end - start;
}

/// 把 [start,end) 从带该样式的区间里抠掉，其余部分保留。
List<RichSpan> _subtract(List<RichSpan> spans, int start, int end, RichStyle style) {
  final out = <RichSpan>[];
  for (final r in spans) {
    final on = switch (style) {
      RichStyle.bold => r.bold,
      RichStyle.italic => r.italic,
      RichStyle.underline => r.underline,
    };
    if (!on || r.end <= start || r.start >= end) {
      out.add(r);
      continue;
    }
    if (r.start < start) {
      out.add(r.copyWith(end: start));
    }
    if (r.end > end) {
      out.add(r.copyWith(start: end));
    }
  }
  return out;
}

/// 开关某个样式。返回 (新区间表, 是否已开启)。
(List<RichSpan>, bool) toggleStyle(
  List<RichSpan> spans,
  int start,
  int end,
  RichStyle style,
) {
  if (end <= start) return (spans, false);
  final already = hasStyleAt(spans, start, end, style);
  if (already) {
    return (_subtract(spans, start, end, style), false);
  }
  final span = RichSpan(
    start: start,
    end: end,
    bold: style == RichStyle.bold,
    italic: style == RichStyle.italic,
    underline: style == RichStyle.underline,
  );
  return ([...spans, span], true);
}

/// 给选区上色。颜色是"最后一次设置生效"，所以先清掉覆盖部分再追加。
List<RichSpan> setColor(List<RichSpan> spans, int start, int end, int? color) {
  if (end <= start) return spans;
  final out = <RichSpan>[];
  for (final r in spans) {
    if (r.end <= start || r.start >= end) {
      out.add(r);
      continue;
    }
    if (r.start < start) out.add(r.copyWith(end: start));
    if (r.end > end) out.add(r.copyWith(start: end));
  }
  if (color != null) {
    out.add(RichSpan(start: start, end: end, color: color));
  }
  return out;
}

/// 给选区设字号。含义同上：后设置的覆盖先前的。
List<RichSpan> setSize(List<RichSpan> spans, int start, int end, double? size) {
  if (end <= start) return spans;
  final out = <RichSpan>[];
  for (final r in spans) {
    if (r.end <= start || r.start >= end) {
      out.add(r);
      continue;
    }
    if (r.start < start) out.add(r.copyWith(end: start));
    if (r.end > end) out.add(r.copyWith(start: end));
  }
  if (size != null) {
    out.add(RichSpan(start: start, end: end, size: size));
  }
  return out;
}

/// 清掉选区内的全部样式（加粗/斜体/下划线/颜色/字号）。
List<RichSpan> clearRange(List<RichSpan> spans, int start, int end) {
  if (end <= start) return spans;
  final out = <RichSpan>[];
  for (final r in spans) {
    if (r.end <= start || r.start >= end) {
      out.add(r);
      continue;
    }
    if (r.start < start) out.add(r.copyWith(end: start));
    if (r.end > end) out.add(r.copyWith(start: end));
  }
  return out;
}
