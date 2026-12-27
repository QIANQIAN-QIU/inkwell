/// 从一整份 TXT 里切章节。
///
/// 网文导入的痛点不是读文件，而是「怎么认出哪一行是章节标题」。
/// 这里只认最常见的几种写法，宁可少切一刀，也不要把正文误当标题切碎：
/// - `第一章 …` / `第12节 …` / `第三回 …` / `第 5 卷 …`（后面可跟标题）
/// - `楔子` `序章` `序言` `引子` `尾声` `后记` `番外…`
///
/// 判断依据是「整行只有标题」——标题后面跟着正文的句子不算。
library;

class ImportedChapter {
  const ImportedChapter({required this.title, required this.body});

  final String title;
  final String body;

  int get words => body.replaceAll(RegExp(r'\s'), '').length;
}

/// 章节标题行。用行首行尾锚定 + 限长，避免把「他说，第三章还没写完」这种句子切出来。
final _headingPattern = RegExp(
  r'^[ \t\u3000]*('
  r'第[ \t\u3000]*[0-9零一二三四五六七八九十百千万两]{1,12}[ \t\u3000]*[章节回卷][^\n]{0,40}'
  r'|楔子[^\n]{0,20}'
  r'|序章[^\n]{0,20}'
  r'|序言[^\n]{0,20}'
  r'|引子[^\n]{0,20}'
  r'|尾声[^\n]{0,20}'
  r'|后记[^\n]{0,20}'
  r'|番外[^\n]{0,20}'
  r')[ \t\u3000]*$',
  multiLine: true,
);

/// 拆分正文。永远返回至少一章（没有标题就整篇当一章）。
List<ImportedChapter> splitChapters(String raw) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceFirst('\uFEFF', '');
  if (text.trim().isEmpty) return const [];

  final matches = _headingPattern.allMatches(text).toList();
  if (matches.isEmpty) {
    return [ImportedChapter(title: '导入内容', body: _trimBlankLines(text))];
  }

  final out = <ImportedChapter>[];

  // 第一个标题之前如果还有整段文字，说明是书名页/简介，单独留一章
  final lead = _trimBlankLines(text.substring(0, matches.first.start));
  if (lead.length >= 80) {
    out.add(ImportedChapter(title: '开篇', body: lead));
  } else if (lead.isNotEmpty) {
    // 太短的当书名/作者行丢掉，避免生成一堆一行章
  }

  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final title = m.group(0)!.trim().replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
    final body = _trimBlankLines(text.substring(m.end, end));
    out.add(ImportedChapter(
      title: title.length <= 60 ? title : title.substring(0, 60),
      body: body,
    ));
  }
  return out;
}

/// 去掉首尾空白行，但保留正文的段首缩进。
///
/// 用 `String.trim()` 会把每章第一段的两个全角空格一起吃掉，
/// 导进来就得每章手动补缩进 —— 这正是导入功能最容易被骂的地方。
String _trimBlankLines(String s) {
  final lines = s.split('\n');
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  if (start >= end) return '';
  return lines.sublist(start, end).join('\n');
}

/// 给用户看的拆分摘要。
String describeSplit(List<ImportedChapter> chapters) {
  if (chapters.isEmpty) return '没有可导入的内容';
  final words = chapters.fold<int>(0, (s, c) => s + c.words);
  final empty = chapters.where((c) => c.body.trim().isEmpty).length;
  final emptyHint = empty == 0 ? '' : '，其中 $empty 章没有正文';
  return '识别到 ${chapters.length} 章 · 约 $words 字$emptyHint';
}
