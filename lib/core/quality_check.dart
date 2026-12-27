import 'dart:math' as math;

import '../models/models.dart';
import 'wordcount.dart';

/// 一条正文自检提示。全部是确定性规则，不联网、不依赖模型。
class QualityIssue {
  final String label;
  final String detail;
  const QualityIssue(this.label, this.detail);

  @override
  String toString() => '$label：$detail';
}

/// 目标字数带：默认 ±15%（2200 字 → 1870~2530）。
({int low, int high}) wordBand(int targetWords) {
  final t = targetWords <= 0 ? 2200 : targetWords;
  return (low: (t * 0.85).round(), high: (t * 1.15).round());
}

/// 常见 AI 腔/网文套话。
const kAiClichePhrases = <String>[
  '空气仿佛凝固',
  '空气安静了一瞬',
  '空气凝固',
  '安静得可怕',
  '嘴角勾起一抹',
  '嘴角勾起',
  '勾起一抹',
  '微微一怔',
  '微微一僵',
  '瞳孔骤缩',
  '眸子',
  '深邃的',
  '不易察觉',
  '不由自主',
  '下意识',
  '仿佛整个世界',
  '像是被',
  '某种力量',
  '一股莫名',
  '声音不大',
  '听不出情绪',
  '听不出任何',
  '意味不明',
  '不容置疑',
  '缓缓开口',
  '淡淡开口',
  '无声地',
  '在这一刻',
];

/// 不该漏进正文的工程词/写作术语。
const kMetaLeakWords = <String>[
  '细纲',
  '大纲',
  '伏笔',
  '前文',
  '后文',
  '读者',
  '爽点',
  '剧情',
  '人物设定',
  '世界观设定',
  '本章',
  '上一章',
  '下一章',
  '这一章',
];

int _countOccurrences(String text, String needle) {
  if (needle.isEmpty) return 0;
  var from = 0;
  var n = 0;
  while (true) {
    final i = text.indexOf(needle, from);
    if (i < 0) break;
    n++;
    from = i + needle.length;
  }
  return n;
}

/// 对 AI 返回的整章正文做规则自检，返回可读的问题列表；没发现问题返回空表。
List<QualityIssue> checkChapterBody(String body, {int targetWords = 2200}) {
  final issues = <QualityIssue>[];
  final text = body.trim();
  if (text.isEmpty) {
    issues.add(const QualityIssue('正文', '内容为空'));
    return issues;
  }

  // 1) 字数带
  final count = TextCounter.count(text, countPunctuation: true);
  final band = wordBand(targetWords);
  if (count < band.low) {
    issues.add(QualityIssue('字数', '共 $count 字，低于目标约 $targetWords 字的下限 ${band.low} 字'));
  } else if (count > band.high) {
    issues.add(QualityIssue('字数', '共 $count 字，超出目标约 $targetWords 字的上限 ${band.high} 字'));
  }

  // 2) AI 腔/套话
  final clicheHits = <String>[];
  for (final p in kAiClichePhrases) {
    final n = _countOccurrences(text, p);
    if (n > 0) clicheHits.add('“$p”×$n');
  }
  if (clicheHits.isNotEmpty) {
    final head = clicheHits.take(5).join('、');
    final tail = clicheHits.length > 5 ? ' 等 ${clicheHits.length} 类' : '';
    issues.add(QualityIssue('AI 腔', '$head$tail'));
  }

  // 3) 工程词泄漏
  final leaks = <String>[];
  for (final w in kMetaLeakWords) {
    final n = _countOccurrences(text, w);
    if (n > 0) leaks.add('$w×$n');
  }
  if (leaks.isNotEmpty) {
    issues.add(QualityIssue('工程词泄漏', '正文里出现：${leaks.join('、')}'));
  }

  // 4) 复读：相同长句出现两次以上
  final seen = <String, int>{};
  for (final raw in text.split(RegExp(r'[。！？!?\n]+'))) {
    final s = raw.trim();
    if (s.length < 8) continue;
    seen[s] = (seen[s] ?? 0) + 1;
  }
  final dups = seen.entries.where((e) => e.value > 1).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  if (dups.isNotEmpty) {
    final s = dups.first.key;
    final sample = s.length > 14 ? '${s.substring(0, 14)}…' : s;
    issues.add(QualityIssue('复读', '重复句 ${dups.length} 处，例：「$sample」×${dups.first.value}'));
  }

  // 5) 截断：结尾不是句末标点/引号收尾
  const enders = '。！？!?…”」』）)～~—';
  final lastChar = String.fromCharCode(text.runes.last);
  if (!enders.contains(lastChar)) {
    issues.add(QualityIssue('疑似截断', '结尾停在「$lastChar」，不是完整句收尾'));
  }

  // 6) 超长段
  var longParas = 0;
  for (final line in text.split('\n')) {
    final t = line.trim();
    if (t.length > 220) longParas++;
  }
  if (longParas > 0) {
    issues.add(QualityIssue('段落过长', '$longParas 段超过 220 字（竖屏建议 1~2 句一段）'));
  }

  // 7) 标点
  final dupPunct = RegExp(r'([，,。！？!?；;：:、])\1+').allMatches(text).length;
  final halfAfterHan = RegExp(r'[\u4e00-\u9fff][,;!?]').allMatches(text).length;
  final straightQuotes = _countOccurrences(text, '"') + _countOccurrences(text, "'");
  final punct = <String>[
    if (dupPunct > 0) '重复标点 $dupPunct 处',
    if (halfAfterHan > 0) '中文旁半角标点 $halfAfterHan 处',
    if (straightQuotes > 0) '直引号 $straightQuotes 处',
  ];
  if (punct.isNotEmpty) {
    issues.add(QualityIssue('标点', punct.join('；')));
  }

  return issues;
}

/// 摘取正文结尾约 [maxChars] 字，尽量从句末/换行处切开，用于给 AI 做前文气口参考。
String tailExcerpt(String body, int maxChars) {
  final text = body.trim();
  if (text.length <= maxChars) return text;
  var start = text.length - maxChars;
  // 在切片里找第一个句末标点/换行，切到它后面
  final slice = text.substring(start);
  final m = RegExp(r'[。！？!?…”\n]').firstMatch(slice);
  if (m != null && m.end < slice.length - 12) {
    start += m.end;
  }
  return text.substring(math.min(start, text.length)).trim();
}

/// 细纲要素质检：返回缺失的要素名（空表 = 齐了）。
List<String> missingOutlineFields(OutlineItem item) {
  final missing = <String>[];
  if (item.coreEvent.trim().isEmpty) missing.add('核心事件');
  if (item.emotion.trim().isEmpty) missing.add('目标情绪');
  if (item.goal.trim().isEmpty) missing.add('主角目标/关键选择');
  if (item.openingHook.trim().isEmpty) missing.add('章首钩子');
  if (item.payoff.trim().isEmpty) missing.add('爽点');
  if (item.endingHook.trim().isEmpty) missing.add('章末钩子');
  if (item.beats.trim().isEmpty) missing.add('情节走向');
  return missing;
}
