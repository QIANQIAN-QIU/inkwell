import 'dart:convert';

/// 一条标注式修订：改 / 删 / 增。
/// 与「整章覆盖式改写」不同，这里每条都带定位原文，由作者逐条审核后再应用。
class RevisionItem {
  RevisionItem({
    required this.op,
    this.original = '',
    this.replacement = '',
    this.anchor = '',
    this.position = 'after',
    this.reason = '',
  });

  final RevisionOp op;
  /// 改 / 删：正文里要被替换或删除的原文片段（必须能唯一定位）。
  String original;
  /// 改 / 增：改后的片段 / 要新增的内容。
  String replacement;
  /// 增：插在哪段原文附近；留空表示插在正文末尾。
  String anchor;
  /// 增：'after'（锚点之后）或 'before'（锚点之前）。
  String position;
  String reason;

  String get opLabel => switch (op) {
        RevisionOp.replace => '改',
        RevisionOp.delete => '删',
        RevisionOp.insert => '增',
      };

  RevisionItem copy() => RevisionItem(
        op: op,
        original: original,
        replacement: replacement,
        anchor: anchor,
        position: position,
        reason: reason,
      );
}

enum RevisionOp { replace, delete, insert }

extension RevisionOpLabel on RevisionOp {
  String get label => switch (this) {
        RevisionOp.replace => '改',
        RevisionOp.delete => '删',
        RevisionOp.insert => '增',
      };
}

class RevisionResult {
  const RevisionResult(this.body, this.warnings);

  final String body;
  final List<String> warnings;
}

/// 默认标注要求：用户自己的提示词放在【修改要求】里，这里只补 JSON 格式约定。
const String defaultRevisionInstruction = '请按我的要求润色这一章，但不要直接改写整章。'
    '逐条列出要「改」「删」「增」的地方，每条都写清楚原文定位，方便我逐条审核。';

/// 组装发给 AI 的请求：正文 + 作者自己的提示词 + 标注格式约定。
String buildRevisionPrompt({
  required String body,
  required String instruction,
  String chapterTitle = '',
}) {
  final buf = StringBuffer();
  buf.writeln('你是中文网文编辑。下面是作者自己写的正文，请按作者的要求提出修订意见。');
  if (chapterTitle.trim().isNotEmpty) buf.writeln('章节：${chapterTitle.trim()}');
  buf.writeln();
  buf.writeln('【作者的修改要求】');
  buf.writeln(instruction.trim().isEmpty ? defaultRevisionInstruction : instruction.trim());
  buf.writeln();
  buf.writeln('【正文】');
  buf.writeln(body);
  buf.writeln();
  buf.writeln('【输出要求】');
  buf.writeln('- 只返回一个 JSON 对象，不要解释，不要 Markdown 代码围栏。');
  buf.writeln('- 用 changes 数组逐条标注，每条的 op 只能是 "改"、"删"、"增" 之一'
      '（也接受 replace / delete / insert）。');
  buf.writeln('- "改"：给 original（正文里的原句原文，要能唯一定位）和 replacement（改后的句子），可选 reason。');
  buf.writeln('- "删"：给 original（要删掉的原文），可选 reason。');
  buf.writeln('- "增"：给 replacement（要新增的文字），并给 anchor（插在哪句原文附近，留空表示插在末尾）；'
      '可选 position（"after" 或 "before"，默认 after）和 reason。');
  buf.writeln('- original / anchor 必须是正文里一字不差的连续片段，不要概括、不要省略号，'
      '否则作者无法定位。若正文里某片段出现多次，请把上下文一起带上使其唯一。');
  buf.writeln('- 不要输出整章改写稿，只输出逐条标注。没有需要改的地方就返回 {"changes":[]}。');
  buf.writeln('【格式示例】');
  buf.writeln('{"changes":['
      '{"op":"改","original":"原文里的一句","replacement":"改后的一句","reason":"理由"},'
      '{"op":"删","original":"要删掉的一句","reason":"理由"},'
      '{"op":"增","anchor":"插在这句后面","replacement":"新增的一句","position":"after","reason":"理由"}'
      ']}');
  return buf.toString();
}

/// 解析 AI 返回的标注 JSON，兼容代码围栏、顶层数组、中文字段名。
List<RevisionItem> parseRevisionReply(String raw) {
  var text = raw.trim();
  if (text.isEmpty) throw const FormatException('内容为空，请先粘贴 AI 返回的标注 JSON');
  if (text.startsWith('```')) {
    final nl = text.indexOf('\n');
    if (nl >= 0) text = text.substring(nl + 1).trim();
    if (text.endsWith('```')) text = text.substring(0, text.length - 3).trim();
  }
  final arrStart = text.indexOf('[');
  final objStart = text.indexOf('{');
  dynamic decoded;
  try {
    if (arrStart >= 0 && (objStart < 0 || arrStart < objStart)) {
      final end = text.lastIndexOf(']');
      if (end <= arrStart) throw const FormatException('bad');
      decoded = jsonDecode(text.substring(arrStart, end + 1));
    } else {
      final j = jsonDecode(text);
      if (j is Map) {
        decoded = j['changes'] ?? j['revisions'] ?? j['items'] ?? j['list'] ?? j['标注'] ?? j['修改'];
        if (decoded == null) throw const FormatException('bad');
      } else {
        decoded = j;
      }
    }
  } catch (_) {
    throw const FormatException('没看懂 AI 返回的内容：需要包含 changes 数组的 JSON');
  }
  if (decoded is! List) {
    throw const FormatException('最外层应该是 changes 数组或包含 changes 的 JSON 对象');
  }

  String s(Map<String, dynamic> m, String key, [String? alt]) {
    final v = m[key] ?? (alt != null ? m[alt] : null);
    return v == null ? '' : '$v'.trim();
  }

  RevisionOp parseOp(String rawOp) {
    final t = rawOp.trim().toLowerCase();
    if (t.contains('删') || t.contains('delete') || t.contains('remove')) return RevisionOp.delete;
    if (t.contains('增') || t.contains('insert') || t.contains('add')) return RevisionOp.insert;
    if (t.contains('改') || t.contains('replace') || t.contains('edit') || t.contains('modify')) {
      return RevisionOp.replace;
    }
    return RevisionOp.replace;
  }

  final out = <RevisionItem>[];
  for (final e in decoded) {
    if (e is! Map) continue;
    final m = e.cast<String, dynamic>();
    final opRaw = s(m, 'op', 'type');
    final op = parseOp(opRaw.isEmpty ? s(m, '操作') : opRaw);
    var rep = s(m, 'replacement', 'new');
    if (rep.isEmpty) rep = s(m, '新文', '改为');
    if (rep.isEmpty) rep = s(m, 'text', '新增');
    final orig = s(m, 'original', '原文');
    final item = RevisionItem(
      op: op,
      original: orig.isEmpty ? s(m, '要删', '删除') : orig,
      replacement: rep,
      anchor: s(m, 'anchor', '定位'),
      position: s(m, 'position') == 'before' ? 'before' : 'after',
      reason: s(m, 'reason', '理由'),
    );
    if (item.original.isEmpty && item.replacement.isEmpty) continue;
    if (op == RevisionOp.replace && (item.original.isEmpty || item.replacement.isEmpty)) continue;
    if (op == RevisionOp.delete && item.original.isEmpty) continue;
    if (op == RevisionOp.insert && item.replacement.isEmpty) continue;
    out.add(item);
  }
  if (out.isEmpty) {
    throw const FormatException('没解析出可用的标注条目：每条至少要有 op 和对应的原文/新文');
  }
  return out;
}

/// 把作者勾选的标注逐条应用到正文。
///
/// 定位要求唯一：找不到或出现多次都跳过并给警告，绝不瞎猜着改。
/// 所有定位按在正文中的起点从后往前应用，避免前面的改动带偏后面的位置。
RevisionResult applyRevisions(String body, List<RevisionItem> items) {
  final warnings = <String>[];
  final located = <({int start, int end, String text, RevisionItem item})>[];

  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    final no = i + 1;
    if (it.op == RevisionOp.insert) {
      final anchor = it.anchor.trim();
      int pos;
      if (anchor.isEmpty) {
        pos = body.length;
      } else {
        final first = body.indexOf(anchor);
        if (first < 0) {
          warnings.add('第 $no 条「增」：找不到锚点「${_short(anchor)}」，已跳过');
          continue;
        }
        if (body.indexOf(anchor, first + anchor.length) >= 0) {
          warnings.add('第 $no 条「增」：锚点「${_short(anchor)}」出现多次，请补充上下文，已跳过');
          continue;
        }
        pos = it.position == 'before' ? first : first + anchor.length;
      }
      located.add((start: pos, end: pos, text: it.replacement, item: it));
    } else {
      final original = it.original;
      if (original.isEmpty) {
        warnings.add('第 $no 条「${it.opLabel}」：没有原文定位，已跳过');
        continue;
      }
      final first = body.indexOf(original);
      if (first < 0) {
        warnings.add('第 $no 条「${it.opLabel}」：找不到原文「${_short(original)}」，已跳过');
        continue;
      }
      if (body.indexOf(original, first + original.length) >= 0) {
        warnings.add('第 $no 条「${it.opLabel}」：原文「${_short(original)}」出现多次，请补充上下文，已跳过');
        continue;
      }
      located.add((
        start: first,
        end: first + original.length,
        text: it.op == RevisionOp.delete ? '' : it.replacement,
        item: it,
      ));
    }
  }

  // 从后往前应用
  located.sort((a, b) => b.start.compareTo(a.start));
  var out = body;
  for (var k = 0; k < located.length; k++) {
    final cur = located[k];
    // 检查与已应用的区间是否重叠（后面的区间起点 >= 当前终点即重叠）
    if (k > 0) {
      var overlap = false;
      for (var j = 0; j < k; j++) {
        final later = located[j];
        if (later.start < cur.end && later.end > cur.start) {
          overlap = true;
          break;
        }
      }
      if (overlap) {
        warnings.add('「${_short(cur.item.original.isEmpty ? cur.item.anchor : cur.item.original)}」与其它标注范围重叠，已跳过');
        continue;
      }
    }
    out = out.substring(0, cur.start) + cur.text + out.substring(cur.end);
  }
  return RevisionResult(out, warnings);
}

String _short(String s) => s.length <= 24 ? s : '${s.substring(0, 24)}…';
