import '../models/models.dart';
import 'ai_bridge.dart';
import 'chapter_binding.dart';
import 'genre_packs.dart';
import 'quality_check.dart';

/// 审稿 / 去 AI 味改写 与 细纲生成 两条协作通道的提示词与解析（离线纯函数）。

String _s(Object? v) => v == null ? '' : '$v'.trim();

int _chapterNoOf(Book book, String chapterId) {
  var n = 0;
  for (final v in book.volumes) {
    for (final c in v.chapters) {
      n++;
      if (c.id == chapterId) return n;
    }
  }
  return 0;
}

ChapterMeta? _chapterOf(Book book, String chapterId) {
  for (final v in book.volumes) {
    for (final c in v.chapters) {
      if (c.id == chapterId) return c;
    }
  }
  return null;
}

// ---------------- 审稿 / 去 AI 味改写 ----------------

class ReviewReply {
  final String overall;
  final List<ReviewIssue> issues;
  final String revisedBody;
  final String changeSummary;

  const ReviewReply({
    this.overall = '',
    this.issues = const [],
    this.revisedBody = '',
    this.changeSummary = '',
  });
}

String buildReviewPrompt(
  Book book,
  BookExtras extras,
  String chapterId,
  String body, {
  int? targetWords,
}) {
  final chapter = _chapterOf(book, chapterId);
  if (chapter == null) return '';
  final cfg = extras.promptConfig;
  final rawTarget = targetWords ?? cfg.chapterWords;
  final tw = rawTarget <= 0 ? 2200 : rawTarget;
  final no = _chapterNoOf(book, chapterId);
  final band = wordBand(tw);
  final issues = checkChapterBody(body, targetWords: tw);
  final buf = StringBuffer();
  buf.writeln('你是中文网文资深审稿编辑，专长是去 AI 味和可读性精修。请审下面这一章，并返回一个 JSON。');
  buf.writeln();
  buf.writeln('【作品信息】');
  buf.writeln('频道/分类：${book.channel} / ${book.genre}');
  if (book.tags.isNotEmpty) buf.writeln('标签：${book.tags.join('、')}');
  if (book.synopsis.trim().isNotEmpty) buf.writeln('简介：${book.synopsis.trim()}');
  buf.writeln();
  buf.writeln('【本章】第$no章 ${chapter.title}');
  buf.writeln('目标字数：约 $tw 字（建议 ${band.low}~${band.high} 字）');
  buf.writeln();
  buf.writeln('【规则自检线索】');
  if (issues.isEmpty) {
    buf.writeln('（未发现明显规则问题，请重点看人物、节奏、逻辑与文笔）');
  } else {
    for (final i in issues) {
      buf.writeln('- ${i.label}：${i.detail}');
    }
  }
  buf.writeln();

  // 人物与未回收伏笔，帮助判断 OOC 与连续性
  final charList = extras.characters;
  if (charList.isNotEmpty) {
    buf.writeln('【人物设定（判断 OOC 用）】');
    for (final c in charList.take(12)) {
      final parts = <String>[
        if (c.role.trim().isNotEmpty) c.role.trim(),
        if (c.personality.trim().isNotEmpty) '性格：${c.personality.trim()}',
        if (c.background.trim().isNotEmpty) '背景：${c.background.trim()}',
      ];
      buf.writeln('- ${c.name}${parts.isEmpty ? '' : '（${parts.join('；')}）'}');
    }
    buf.writeln();
  }
  final pending = extras.foreshadows.where((f) => !f.resolved).toList();
  if (pending.isNotEmpty) {
    buf.writeln('【未回收伏笔】');
    for (final f in pending.take(10)) {
      buf.writeln('- ${f.title}${f.note.trim().isEmpty ? '' : '：${f.note.trim()}'}');
    }
    buf.writeln();
  }
  final track = extras.tracks[chapterId];
  if (track != null) {
    if (track.nextCommitments.isNotEmpty) {
      buf.writeln('【本章承诺要推进的事】');
      for (final c in track.nextCommitments) {
        buf.writeln('- $c');
      }
      buf.writeln();
    }
    if (track.continuityRisks.isNotEmpty) {
      buf.writeln('【连续性风险】');
      for (final r in track.continuityRisks) {
        buf.writeln('- $r');
      }
      buf.writeln();
    }
  }

  buf.writeln('【待审正文】');
  buf.writeln(body.trim());
  buf.writeln();
  buf.writeln('【审稿维度与硬要求】');
  buf.writeln('- 查这几类问题：人物 OOC/腔调雷同、节奏拖沓或跳步、逻辑硬伤、伏笔与前后矛盾、爽点不足、AI 腔套话、对话像旁白、工程词泄漏。');
  buf.writeln('- revised_body 给出修改后的完整正文：保留原剧情事实、人名、数字与物资格局，不要新增没铺垫的金手指；重点删废话、改对话、去 AI 套话、让动作具体、让段落更短。');
  buf.writeln('- 字数尽量落在 ${band.low}~${band.high} 字之间；不要输出解释或 Markdown 围栏。');
  if (extras.styleNote.trim().isNotEmpty) {
    buf.writeln('- 作者习惯 / 本书文风：${extras.styleNote.trim()}');
  }
  final pack = effectiveGenrePack(book, cfg);
  if (pack != null) {
    buf.writeln('- 流派要点（${pack.name}）：${pack.guidance.trim().replaceAll('\n', ' ')}');
  }
  buf.writeln();
  buf.writeln('【输出 JSON 格式】');
  buf.writeln('{');
  buf.writeln('  "overall": "总体评价，一两句话",');
  buf.writeln('  "issues": [');
  buf.writeln('    {"level": "高/中/低", "type": "OOC/节奏/逻辑/伏笔/爽点/文笔", "detail": "问题与具体位置"}');
  buf.writeln('  ],');
  buf.writeln('  "revised_body": "修改后的完整正文，换行用 \\n",');
  buf.writeln('  "change_summary": "主要改了什么，2~4 条"}');
  buf.writeln('}');
  return buf.toString();
}

ReviewReply parseReviewReply(String raw) {
  final j = decodeAiJsonObject(raw);
  final revised = _s(j['revised_body'] ?? j['revisedBody'] ?? j['body'] ?? j['chapter_body']);
  if (revised.isEmpty) {
    throw const FormatException('JSON 里缺少 revised_body（改写后的正文）');
  }
  final issues = <ReviewIssue>[];
  final rawIssues = j['issues'];
  if (rawIssues is List) {
    for (final e in rawIssues) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final detail = _s(m['detail'] ?? m['issue'] ?? m['message'] ?? m['问题']);
        final type = _s(m['type'] ?? m['category'] ?? m['类型']);
        final level = _s(m['level'] ?? m['severity'] ?? m['严重度']);
        if (detail.isEmpty && type.isEmpty) continue;
        issues.add(ReviewIssue(
          level: level.isEmpty ? '中' : level,
          type: type,
          detail: detail.isEmpty ? type : detail,
        ));
      } else {
        final t = _s(e);
        if (t.isNotEmpty) issues.add(ReviewIssue(detail: t));
      }
    }
  }
  return ReviewReply(
    overall: _s(j['overall'] ?? j['summary'] ?? j['总评']),
    issues: issues,
    revisedBody: revised,
    changeSummary: _s(j['change_summary'] ?? j['changeSummary'] ?? j['改动说明']),
  );
}

// ---------------- 细纲生成 ----------------

class OutlineDraft {
  final String coreEvent;
  final String emotion;
  final String goal;
  final String openingHook;
  final String payoff;
  final String endingHook;
  final String beats;
  final String notes;

  const OutlineDraft({
    this.coreEvent = '',
    this.emotion = '',
    this.goal = '',
    this.openingHook = '',
    this.payoff = '',
    this.endingHook = '',
    this.beats = '',
    this.notes = '',
  });
}

String buildOutlineGenPrompt(Book book, BookExtras extras, String chapterId) {
  final chapter = _chapterOf(book, chapterId);
  if (chapter == null) return '';
  final no = _chapterNoOf(book, chapterId);
  final ordered = <ChapterMeta>[];
  for (final v in book.volumes) {
    ordered.addAll(v.chapters);
  }
  final idx = ordered.indexWhere((c) => c.id == chapterId);
  final prev = idx > 0 ? ordered[idx - 1] : null;
  final next = idx >= 0 && idx < ordered.length - 1 ? ordered[idx + 1] : null;

  final buf = StringBuffer();
  buf.writeln('你是中文网文大纲策划。请为下面这一章写一份可直接交给写手或模型执行的细纲，只返回一个 JSON。');
  buf.writeln();
  buf.writeln('【作品信息】');
  buf.writeln('频道/分类：${book.channel} / ${book.genre}');
  if (book.tags.isNotEmpty) buf.writeln('标签：${book.tags.join('、')}');
  if (book.synopsis.trim().isNotEmpty) buf.writeln('简介：${book.synopsis.trim()}');
  buf.writeln();
  buf.writeln('【本章】第$no章 ${chapter.title}');
  if (prev != null) buf.writeln('上一章：${prev.title}');
  if (next != null) buf.writeln('下一章：${next.title}');
  buf.writeln();

  // 其他大纲节点标题（了解全书走向）
  if (extras.outline.isNotEmpty) {
    buf.writeln('【已有大纲节点（只列标题，供把握走向）】');
    for (final o in extras.outline.take(20)) {
      buf.writeln('- ${o.title}');
    }
    buf.writeln();
  }

  // 已有本章细纲
  final linked = extras.outline.where((e) => e.chapterId == chapterId).toList();
  if (linked.isNotEmpty) {
    buf.writeln('【本章已有细纲（可在其基础上补全，也可改写）】');
    for (final item in linked) {
      buf.writeln('节点：${item.title}');
      if (item.coreEvent.trim().isNotEmpty) buf.writeln('核心事件：${item.coreEvent.trim()}');
      if (item.emotion.trim().isNotEmpty) buf.writeln('目标情绪：${item.emotion.trim()}');
      if (item.goal.trim().isNotEmpty) buf.writeln('主角目标/关键选择：${item.goal.trim()}');
      if (item.openingHook.trim().isNotEmpty) buf.writeln('章首钩子：${item.openingHook.trim()}');
      if (item.payoff.trim().isNotEmpty) buf.writeln('爽点：${item.payoff.trim()}');
      if (item.endingHook.trim().isNotEmpty) buf.writeln('章末钩子：${item.endingHook.trim()}');
      if (item.beats.trim().isNotEmpty) buf.writeln('情节走向：${item.beats.trim()}');
      if (item.content.trim().isNotEmpty) buf.writeln('补充：${item.content.trim()}');
    }
    buf.writeln();
  }

  // 人物与设定
  final allChars = extras.characters;
  final matched = allChars
      .where((c) => chapterMatchesBinding(c.chapterBinding.trim(), no))
      .toList();
  final chars = matched.isNotEmpty ? matched : allChars;
  if (chars.isNotEmpty) {
    buf.writeln('【人物】');
    for (final c in chars.take(12)) {
      buf.writeln('- ${c.name}${c.role.trim().isEmpty ? '' : '（${c.role.trim()}）'}'
          '${c.personality.trim().isEmpty ? '' : '：${c.personality.trim()}'}'
          '${c.background.trim().isEmpty ? '' : '；背景：${c.background.trim()}'}');
    }
    buf.writeln();
  }
  final allWorld = extras.world;
  final matchedWorld = allWorld
      .where((w) => chapterMatchesBinding(w.chapterBinding.trim(), no))
      .toList();
  final world = matchedWorld.isNotEmpty ? matchedWorld : allWorld;
  if (world.isNotEmpty) {
    buf.writeln('【设定】');
    for (final w in world.take(15)) {
      buf.writeln('- ${w.category}·${w.title}${w.content.trim().isEmpty ? '' : '：${w.content.trim()}'}');
    }
    buf.writeln();
  }

  // 前情追踪
  final prevTracks = <(ChapterMeta, ChapterTrack)>[];
  for (final c in ordered) {
    if (c.id == chapterId) break;
    final t = extras.tracks[c.id];
    if (t != null && (t.summary.trim().isNotEmpty || t.hook.trim().isNotEmpty)) {
      prevTracks.add((c, t));
    }
  }
  if (prevTracks.isNotEmpty) {
    buf.writeln('【前情】');
    for (final e in prevTracks.length <= 3
        ? prevTracks
        : prevTracks.sublist(prevTracks.length - 3)) {
      buf.writeln('${e.$1.title}：${e.$2.summary.trim()}');
      if (e.$2.hook.trim().isNotEmpty) buf.writeln('章末钩子：${e.$2.hook.trim()}');
      if (e.$2.nextCommitments.isNotEmpty) {
        buf.writeln('留下的承诺：${e.$2.nextCommitments.join('；')}');
      }
    }
    buf.writeln();
  }
  final pending = extras.foreshadows.where((f) => !f.resolved).toList();
  if (pending.isNotEmpty) {
    buf.writeln('【未回收伏笔】');
    for (final f in pending.take(10)) {
      buf.writeln('- ${f.title}${f.note.trim().isEmpty ? '' : '：${f.note.trim()}'}');
    }
    buf.writeln();
  }

  final pack = effectiveGenrePack(book, extras.promptConfig);
  buf.writeln('【细纲要领】');
  buf.writeln('- 核心事件一句话说清；主角目标与关键选择要具体；章首钩子/章末钩子必须明确；至少一个爽点或情绪落点。');
  buf.writeln('- beats 给 5~8 个按顺序推进的情节点，每个短句写清“谁做了什么、导致什么”，不要写成正文句子。');
  buf.writeln('- 开篇 300 字内接上章钩子；全章至少一次小转折；章末停在动作或悬念上。');
  if (extras.styleNote.trim().isNotEmpty) {
    buf.writeln('- 作者习惯 / 本书文风：${extras.styleNote.trim()}');
  }
  if (pack != null) {
    buf.writeln('- 流派要点（${pack.name}）：${pack.guidance.trim().replaceAll('\n', ' ')}');
  }
  buf.writeln();
  buf.writeln('【输出 JSON 格式】');
  buf.writeln('{');
  buf.writeln('  "core_event": "本章核心事件，一句话",');
  buf.writeln('  "emotion": "目标情绪，如：紧 → 爽 → 悬",');
  buf.writeln('  "goal": "主角目标 / 关键选择",');
  buf.writeln('  "opening_hook": "章首钩子",');
  buf.writeln('  "payoff": "爽点或情绪落点",');
  buf.writeln('  "ending_hook": "章末钩子",');
  buf.writeln('  "beats": ["情节点1", "情节点2", "情节点3"],');
  buf.writeln('  "notes": "人物关系、设定对账或需要先埋的细节（可空）"');
  buf.writeln('}');
  return buf.toString();
}

OutlineDraft parseOutlineReply(String raw) {
  final j = decodeAiJsonObject(raw);
  final core = _s(j['core_event'] ?? j['coreEvent'] ?? j['核心事件']);
  final rawBeats = j['beats'] ?? j['情节走向'] ?? j['plot_beats'];
  String beats = '';
  if (rawBeats is List) {
    beats = rawBeats
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toList()
        .asMap()
        .entries
        .map((e) => '${e.key + 1}. ${e.value}')
        .join('\n');
  } else if (rawBeats is String) {
    beats = rawBeats.trim();
  }
  if (core.isEmpty && beats.isEmpty) {
    throw const FormatException('JSON 里缺少 core_event（核心事件）或 beats（情节走向）');
  }
  return OutlineDraft(
    coreEvent: core,
    emotion: _s(j['emotion'] ?? j['目标情绪']),
    goal: _s(j['goal'] ?? j['主角目标'] ?? j['key_choice']),
    openingHook: _s(j['opening_hook'] ?? j['openingHook'] ?? j['章首钩子']),
    payoff: _s(j['payoff'] ?? j['爽点'] ?? j['highlight']),
    endingHook: _s(j['ending_hook'] ?? j['endingHook'] ?? j['章末钩子']),
    beats: beats,
    notes: _s(j['notes'] ?? j['note'] ?? j['备注']),
  );
}

// ---------------- 开书资料生成：人物卡 / 设定条目 / 分章细纲 ----------------

List<ChapterMeta> _orderedChapters(Book book) {
  final out = <ChapterMeta>[];
  for (final v in book.volumes) {
    out.addAll(v.chapters);
  }
  return out;
}

/// 规范化 AI 返回的章节绑定；不合法就丢掉（当作未关联），不让脏数据进库。
String _bindingOf(Object? raw) {
  var s = _s(raw)
      .replaceAll('，', ',')
      .replaceAll('、', ',')
      .replaceAll('；', ',')
      .replaceAll(';', ',')
      .replaceAll(' ', '')
      .replaceAll('－', '-')
      .replaceAll('—', '-')
      .replaceAll('~', '-')
      .replaceAll('～', '-');
  if (s.isEmpty) return '';
  if (s == '全章' || s == '全部' || s == '全书') return '全章';
  return validateChapterBinding(s) == null ? s : '';
}

int? _toInt(Object? raw) {
  if (raw is num) return raw.toInt();
  final t = '${raw ?? ''}'.trim();
  if (t.isEmpty) return null;
  final m = RegExp(r'\d+').firstMatch(t);
  return m == null ? null : int.tryParse(m.group(0)!);
}

/// AI 返回的分章细纲草稿（chapterNo 从 1 开始）
class OutlineNodeDraft {
  final int chapterNo;
  final String title;
  final String coreEvent;
  final String emotion;
  final String goal;
  final String openingHook;
  final String payoff;
  final String endingHook;
  final String beats;
  final String notes;

  const OutlineNodeDraft({
    required this.chapterNo,
    this.title = '',
    this.coreEvent = '',
    this.emotion = '',
    this.goal = '',
    this.openingHook = '',
    this.payoff = '',
    this.endingHook = '',
    this.beats = '',
    this.notes = '',
  });
}

/// AI 返回的一整套开书资料
class BookSetupDraft {
  final List<CharacterCard> characters;
  final List<WorldEntry> world;
  final List<OutlineNodeDraft> outlines;

  const BookSetupDraft({
    this.characters = const [],
    this.world = const [],
    this.outlines = const [],
  });

  bool get isEmpty => characters.isEmpty && world.isEmpty && outlines.isEmpty;
}

/// 把 AI 返回的资料合并进书里后的统计（预览与落地共用同一套判定）
class BookSetupStats {
  final int charactersAdded;
  final int charactersSkipped;
  final int worldAdded;
  final int worldSkipped;
  final int outlinesCreated;
  final int outlinesUpdated;
  final int outlinesSkipped;
  final int chaptersCreated;

  const BookSetupStats({
    this.charactersAdded = 0,
    this.charactersSkipped = 0,
    this.worldAdded = 0,
    this.worldSkipped = 0,
    this.outlinesCreated = 0,
    this.outlinesUpdated = 0,
    this.outlinesSkipped = 0,
    this.chaptersCreated = 0,
  });

  int get totalChanged =>
      charactersAdded + worldAdded + outlinesCreated + outlinesUpdated + chaptersCreated;

  String describe() {
    final parts = <String>[
      if (charactersAdded > 0 || charactersSkipped > 0)
        '人物：新增 $charactersAdded${charactersSkipped > 0 ? '，跳过重名 $charactersSkipped' : ''}',
      if (worldAdded > 0 || worldSkipped > 0)
        '设定：新增 $worldAdded${worldSkipped > 0 ? '，跳过重名 $worldSkipped' : ''}',
      if (chaptersCreated > 0) '章节：新建 $chaptersCreated 章',
      if (outlinesCreated > 0 || outlinesUpdated > 0 || outlinesSkipped > 0)
        '细纲：新建 $outlinesCreated，更新 $outlinesUpdated'
            '${outlinesSkipped > 0 ? '，章号不连续或无效跳过 $outlinesSkipped' : ''}',
    ];
    return parts.isEmpty ? '没有可写入的变更' : parts.join('；');
  }
}

String buildBookSetupPrompt(
  Book book,
  BookExtras extras, {
  String requirement = '',
  int fromChapter = 1,
  int chapterCount = 10,
}) {
  final ordered = _orderedChapters(book);
  final total = ordered.length;
  final start = fromChapter.clamp(1, 500);
  final count = chapterCount.clamp(1, 30);
  final end = start + count - 1;
  final buf = StringBuffer();
  buf.writeln('你是中文网文策划编辑。请根据作品信息和已有资料，为这本书补全人物卡、设定条目和分章细纲，只返回一个 JSON。');
  buf.writeln();
  buf.writeln('【作品信息】');
  buf.writeln('频道/分类：${book.channel} / ${book.genre}');
  if (book.tags.isNotEmpty) buf.writeln('标签：${book.tags.join('、')}');
  if (book.synopsis.trim().isNotEmpty) buf.writeln('简介：${book.synopsis.trim()}');
  if (book.targetWords > 0) buf.writeln('目标字数：${book.targetWords}');
  buf.writeln();

  buf.writeln('【已有资料（不要重复生成已有条目）】');
  final names = extras.characters
      .map((c) => c.role.trim().isEmpty ? c.name.trim() : '${c.name.trim()}（${c.role.trim()}）')
      .where((e) => e.trim().isNotEmpty)
      .toList();
  buf.writeln('人物：${names.isEmpty ? '暂无' : names.join('、')}');
  final titles = extras.world
      .map((w) => w.title.trim().isEmpty ? '' : '${w.category.trim().isEmpty ? '设定' : w.category.trim()}·${w.title.trim()}')
      .where((e) => e.isNotEmpty)
      .toList();
  buf.writeln('设定：${titles.isEmpty ? '暂无' : titles.join('、')}');
  final outlined = <String>[];
  for (var i = 0; i < ordered.length; i++) {
    for (final o in extras.outline) {
      if (o.chapterId == ordered[i].id) {
        outlined.add('第${i + 1}章');
        break;
      }
    }
  }
  buf.writeln('已有细纲：${outlined.isEmpty ? '暂无' : outlined.join('、')}');
  buf.writeln();

  buf.writeln('【本次需要生成】');
  buf.writeln('1. 人物卡：3~8 个还没建档的关键人物（缺的主角团成员、反派、对手、导师等），不要与上面已有的人物重名。');
  buf.writeln('2. 设定条目：3~8 条还没建档的地点/势力/物品/功法/规则，不要与已有设定重名。');
  if (total <= 0) {
    buf.writeln('3. 分章细纲：第$start章 到 第$end章（共 $count 章）。本书还没有章节，请给出每章的章节标题（title）与完整细纲，系统会按 title 自动创建章节。');
  } else {
    buf.writeln('3. 分章细纲：第$start章 到 第$end章（共 $count 章），每章一个节点，按已有细纲和人物处境自然推进，不要跳步；已建过细纲的章节可以补全或改写。');
    final lastExisting = end < total ? end : total;
    if (lastExisting >= start) {
      buf.writeln('   现有章节（第$start章 到 第$lastExisting章）：');
      for (var i = start; i <= lastExisting; i++) {
        final c = ordered[i - 1];
        final has = extras.outline.any((o) => o.chapterId == c.id);
        buf.writeln('   - 第$i章 ${c.title}${has ? '（已有细纲，可补全）' : ''}');
      }
    }
    if (end > total) {
      final newFrom = start > total ? start : total + 1;
      if (newFrom <= end) {
        buf.writeln('   第$newFrom章 到 第$end章 是本书还没有的章节（共 ${end - newFrom + 1} 章）：请为它们写出章节标题（title 会用作章名）和完整细纲，系统会自动创建这些章节。');
      }
    }
  }
  final req = requirement.trim();
  buf.writeln('作者补充要求：${req.isEmpty ? '无，按题材与简介合理发挥。' : req}');
  buf.writeln();

  buf.writeln('【细纲要领】');
  buf.writeln('- 核心事件一句话说清；主角目标与关键选择要具体；章首钩子/章末钩子必须明确；至少一个爽点或情绪落点。');
  buf.writeln('- beats 给 5~8 个按顺序推进的情节点，每个短句写清“谁做了什么、导致什么”，不要写成正文句子。');
  if (extras.styleNote.trim().isNotEmpty) {
    buf.writeln('- 作者习惯 / 本书文风：${extras.styleNote.trim()}');
  }
  final cfg = extras.promptConfig;
  final styleRules = cfg.styleRules.trim();
  if (styleRules.isNotEmpty) {
    buf.writeln('【文风与硬约束】（人物设定与细纲要按它来设计）');
    buf.writeln(styleRules);
  }
  final chapterReq = cfg.chapterRequirement.trim();
  if (chapterReq.isNotEmpty) {
    buf.writeln('- 本章写作要求（写给 AI 的硬要求，细纲要按它设计节奏）：$chapterReq');
  }
  final pack = effectiveGenrePack(book, cfg);
  if (pack != null) {
    buf.writeln();
    buf.writeln('【流派要点：${pack.name}】');
    buf.writeln(pack.guidance.trim());
  }
  buf.writeln();

  buf.writeln('【输出要求】');
  buf.writeln('只返回一个 JSON 对象，不要解释，不要 Markdown 代码围栏。字段如下：');
  buf.writeln('{');
  buf.writeln('  "characters": [');
  buf.writeln('    {"name": "姓名", "role": "人物定位（按实际作用写，如主角/反派/导师/对手，不要一律写配角）", "gender": "性别", "age": "年龄", "appearance": "外貌", "personality": "性格", "background": "背景", "relations": "人物关系", "specialty": "特长/本事", "chapter_binding": "全章 或 1-3,5，不确定写空"}');
  buf.writeln('  ],');
  buf.writeln('  "world": [');
  buf.writeln('    {"category": "地点/势力/物品/功法/设定", "title": "名称", "content": "具体设定内容", "chapter_binding": "全章 或 1-3,5，不确定写空"}');
  buf.writeln('  ],');
  buf.writeln('  "outlines": [');
  buf.writeln('    {"chapter": 1, "title": "章节标题（本书没有的章节会按它建章；已有章节可留空沿用原章名）", "core_event": "本章核心事件，一句话", "emotion": "目标情绪，如：紧→爽→悬", "goal": "主角目标/关键选择", "opening_hook": "章首钩子", "payoff": "爽点或情绪落点", "ending_hook": "章末钩子", "beats": ["情节点1", "情节点2", "情节点3"], "notes": "人物关系、设定对账或需要先埋的细节（可空）"}');
  buf.writeln('  ]');
  buf.writeln('}');
  buf.writeln('chapter 用全书连续章号（从 1 开始）；没有的就给空数组。');
  return buf.toString();
}

BookSetupDraft parseBookSetupReply(String raw) {
  final j = decodeAiJsonObject(raw);
  final ts = DateTime.now().microsecondsSinceEpoch;

  final characters = <CharacterCard>[];
  final rawChars = j['characters'] ?? j['character_cards'] ?? j['人物'];
  if (rawChars is List) {
    var i = 0;
    for (final e in rawChars) {
      if (e is! Map) continue;
      final m = e.cast<String, dynamic>();
      final name = _s(m['name'] ?? m['姓名'] ?? m['人物']);
      if (name.isEmpty) continue;
      final role = _s(m['role'] ?? m['定位'] ?? m['身份']);
      characters.add(CharacterCard(
        id: 'p${ts}_${i++}',
        name: name,
        role: role,
        gender: _s(m['gender'] ?? m['性别']),
        age: _s(m['age'] ?? m['年龄']),
        appearance: _s(m['appearance'] ?? m['外貌']),
        personality: _s(m['personality'] ?? m['性格']),
        background: _s(m['background'] ?? m['背景']),
        relations: _s(m['relations'] ?? m['关系'] ?? m['人物关系']),
        specialty: _s(m['specialty'] ?? m['特长'] ?? m['能力']),
        chapterBinding: _bindingOf(m['chapter_binding'] ?? m['chapterBinding'] ?? m['绑定章节']),
      ));
    }
  }

  final world = <WorldEntry>[];
  final rawWorld = j['world'] ?? j['world_entries'] ?? j['settings'] ?? j['设定'];
  if (rawWorld is List) {
    var i = 0;
    for (final e in rawWorld) {
      if (e is! Map) continue;
      final m = e.cast<String, dynamic>();
      final title = _s(m['title'] ?? m['name'] ?? m['名称'] ?? m['标题']);
      if (title.isEmpty) continue;
      final category = _s(m['category'] ?? m['type'] ?? m['分类'] ?? m['类别']);
      world.add(WorldEntry(
        id: 'w${ts}_${i++}',
        category: category.isEmpty ? '设定' : category,
        title: title,
        content: _s(m['content'] ?? m['description'] ?? m['内容'] ?? m['说明']),
        chapterBinding: _bindingOf(m['chapter_binding'] ?? m['chapterBinding'] ?? m['绑定章节']),
      ));
    }
  }

  final outlines = <OutlineNodeDraft>[];
  final rawOutlines = j['outlines'] ?? j['outline'] ?? j['细纲'];
  if (rawOutlines is List) {
    for (final e in rawOutlines) {
      if (e is! Map) continue;
      final m = e.cast<String, dynamic>();
      final no = _toInt(m['chapter'] ?? m['chapter_no'] ?? m['chapterNo'] ?? m['章节'] ?? m['章号'] ?? m['第几章']);
      if (no == null || no < 1) continue;
      final rawBeats = m['beats'] ?? m['情节走向'] ?? m['plot_beats'];
      var beats = '';
      if (rawBeats is List) {
        beats = rawBeats
            .map((x) => '$x'.trim())
            .where((x) => x.isNotEmpty)
            .toList()
            .asMap()
            .entries
            .map((x) => '${x.key + 1}. ${x.value}')
            .join('\n');
      } else if (rawBeats is String) {
        beats = rawBeats.trim();
      }
      outlines.add(OutlineNodeDraft(
        chapterNo: no,
        title: _s(m['title'] ?? m['标题']),
        coreEvent: _s(m['core_event'] ?? m['coreEvent'] ?? m['核心事件']),
        emotion: _s(m['emotion'] ?? m['目标情绪']),
        goal: _s(m['goal'] ?? m['主角目标'] ?? m['key_choice']),
        openingHook: _s(m['opening_hook'] ?? m['openingHook'] ?? m['章首钩子']),
        payoff: _s(m['payoff'] ?? m['爽点'] ?? m['highlight']),
        endingHook: _s(m['ending_hook'] ?? m['endingHook'] ?? m['章末钩子']),
        beats: beats,
        notes: _s(m['notes'] ?? m['note'] ?? m['备注']),
      ));
    }
  }

  final draft = BookSetupDraft(characters: characters, world: world, outlines: outlines);
  if (draft.isEmpty) {
    throw const FormatException('JSON 里没有可写入的人物、设定或大纲');
  }
  return draft;
}

BookSetupStats _planBookSetup(
  Book book,
  BookExtras extras,
  BookSetupDraft draft, {
  required bool apply,
  ChapterMeta? Function(int chapterNo, String title)? createChapter,
  bool allowNewChapters = false,
}) {
  final ordered = _orderedChapters(book);
  final ts = DateTime.now().microsecondsSinceEpoch;
  var cAdd = 0, cSkip = 0, wAdd = 0, wSkip = 0;
  var oCreate = 0, oUpdate = 0, oSkip = 0, chCreate = 0;

  final names = extras.characters.map((e) => e.name.trim()).toSet();
  for (final c in draft.characters) {
    final name = c.name.trim();
    if (name.isEmpty) continue;
    if (names.contains(name)) {
      cSkip++;
      continue;
    }
    names.add(name);
    cAdd++;
    if (apply) extras.characters.add(c);
  }

  final titles = extras.world.map((e) => e.title.trim()).toSet();
  for (final w in draft.world) {
    final title = w.title.trim();
    if (title.isEmpty) continue;
    if (titles.contains(title)) {
      wSkip++;
      continue;
    }
    titles.add(title);
    wAdd++;
    if (apply) extras.world.add(w);
  }

  // 按章号升序处理，保证新建章节按 1、2、3… 连续追加
  final drafts = [...draft.outlines]..sort((a, b) => a.chapterNo.compareTo(b.chapterNo));
  for (final o in drafts) {
    final no = o.chapterNo;
    if (no < 1) {
      oSkip++;
      continue;
    }
    final wantedTitle = o.title.trim();
    ChapterMeta? chapter;
    var createdHere = false;

    if (no <= ordered.length) {
      chapter = ordered[no - 1];
    } else if (no == ordered.length + 1 && apply && createChapter != null) {
      final ch = createChapter(no, wantedTitle);
      if (ch == null) {
        oSkip++;
        continue;
      }
      ordered.add(ch);
      chCreate++;
      createdHere = true;
      chapter = ch;
    } else if (no == ordered.length + 1 && !apply && allowNewChapters) {
      // 预览：假装会新建这一章（不真正改书）
      final dummy = ChapterMeta(
        id: 'preview_$no',
        title: wantedTitle.isEmpty ? '第$no章' : wantedTitle,
      );
      ordered.add(dummy);
      chCreate++;
      createdHere = true;
      chapter = dummy;
    } else {
      // 章号跳号（比如书里只有 3 章却给了第 7 章）或没有建章入口：跳过，不建错位章节
      oSkip++;
      continue;
    }

    OutlineItem? existing;
    if (!createdHere) {
      for (final e in extras.outline) {
        if (e.chapterId == chapter.id) {
          existing = e;
          break;
        }
      }
    }

    if (existing != null) {
      oUpdate++;
      if (apply) {
        existing
          ..coreEvent = o.coreEvent.trim().isEmpty ? existing.coreEvent : o.coreEvent.trim()
          ..emotion = o.emotion.trim().isEmpty ? existing.emotion : o.emotion.trim()
          ..goal = o.goal.trim().isEmpty ? existing.goal : o.goal.trim()
          ..openingHook = o.openingHook.trim().isEmpty ? existing.openingHook : o.openingHook.trim()
          ..payoff = o.payoff.trim().isEmpty ? existing.payoff : o.payoff.trim()
          ..endingHook = o.endingHook.trim().isEmpty ? existing.endingHook : o.endingHook.trim()
          ..beats = o.beats.trim().isEmpty ? existing.beats : o.beats.trim();
        if (o.notes.trim().isNotEmpty) existing.content = o.notes.trim();
      }
    } else {
      oCreate++;
      if (apply) {
        final nodeTitle = createdHere
            ? '${chapter.title} 细纲'
            : (wantedTitle.isEmpty ? '第$no章 ${chapter.title} 细纲' : wantedTitle);
        extras.outline.add(OutlineItem(
          id: 'o${ts}_$no',
          title: nodeTitle,
          content: o.notes.trim(),
          category: 'book',
          chapterId: chapter.id,
          coreEvent: o.coreEvent.trim(),
          emotion: o.emotion.trim(),
          goal: o.goal.trim(),
          openingHook: o.openingHook.trim(),
          payoff: o.payoff.trim(),
          endingHook: o.endingHook.trim(),
          beats: o.beats.trim(),
        ));
      }
    }
  }

  return BookSetupStats(
    charactersAdded: cAdd,
    charactersSkipped: cSkip,
    worldAdded: wAdd,
    worldSkipped: wSkip,
    outlinesCreated: oCreate,
    outlinesUpdated: oUpdate,
    outlinesSkipped: oSkip,
    chaptersCreated: chCreate,
  );
}

/// 预览：不改动传入的数据，只算会新增/更新多少条。
/// [willCreateChapters] 为 true 时把超出当前章数、且章号连续的新章节也算进去。
BookSetupStats previewBookSetup(
  Book book,
  BookExtras extras,
  BookSetupDraft draft, {
  bool willCreateChapters = false,
}) =>
    _planBookSetup(book, extras, draft, apply: false, allowNewChapters: willCreateChapters);

/// 落地：把人物、设定、细纲写进 extras，并按需通过 [createChapter] 新建缺少的章节。
/// 调用方负责 saveExtras（新建章节由 createChapter 自己落盘）。
BookSetupStats applyBookSetup(
  Book book,
  BookExtras extras,
  BookSetupDraft draft, {
  ChapterMeta? Function(int chapterNo, String title)? createChapter,
}) =>
    _planBookSetup(book, extras, draft, apply: true, createChapter: createChapter);

// ---------------- 拆文分析 ----------------

String buildDeconstructPrompt(
  String source, {
  String kind = '长篇',
  String focus = '',
}) {
  final text = source.trim();
  if (text.isEmpty) return '';
  final short = kind.contains('短');
  final buf = StringBuffer();
  buf.writeln('你是中文网文拆文编辑。请拆解下面这段作品，提炼可复用的卖点、结构与技法，只返回一个 JSON。');
  buf.writeln();
  buf.writeln('【拆文类型】${short ? '短篇（强调开头三行抓人、情绪曲线、反转/爽虐点、结尾回收）' : '长篇（强调开篇钩子/黄金三章、核心卖点、主线推进、分章结构节拍、角色功能与弧光）'}');
  if (focus.trim().isNotEmpty) {
    buf.writeln('【本次重点】${focus.trim()}');
  }
  buf.writeln();
  buf.writeln('【原文】');
  buf.writeln(text);
  buf.writeln();
  buf.writeln('【拆解要求】');
  buf.writeln('- one_line 用一句话说清核心卖点；selling_points 列 3~5 条真正抓人的点，不要空话套话。');
  buf.writeln('- opening 拆开篇是怎么留人的（前 300 字 / 前三章，或短篇开头三行）；structure 按段落或章节段拆节拍，每条写清「这一段讲了什么 + 段末钩子/转折」。');
  buf.writeln('- characters 写清主要人物的定位、剧情功能与变化弧光；highlights 标出关键爽点/情绪点/反转所在位置。');
  buf.writeln('- techniques 给能直接拿去用的写法/节奏/句式技巧（具体到怎么起段、怎么切对话、怎么卡章末）；lessons 写对写作者和本书的启示与注意事项。');
  buf.writeln('- 不要复述全文，不要评价好坏，不要编造原文里没有的情节。');
  buf.writeln();
  buf.writeln('【输出 JSON 格式】');
  buf.writeln('{');
  buf.writeln('  "title": "作品名或片段名（原文没有可自拟）",');
  buf.writeln('  "one_line": "一句话卖点",');
  buf.writeln('  "selling_points": ["核心卖点1", "核心卖点2"],');
  buf.writeln('  "opening": "开篇怎么抓人",');
  buf.writeln('  "structure": [{"part": "第1段/第1-3章", "summary": "这一段讲了什么", "hook": "段末钩子或转折"}],');
  buf.writeln('  "characters": [{"name": "人物", "role": "定位", "function": "剧情功能", "arc": "变化/弧光"}],');
  buf.writeln('  "highlights": ["关键爽点/情绪点/反转（标位置）"],');
  buf.writeln('  "techniques": ["可复用的写法/节奏/句式技巧"],');
  buf.writeln('  "lessons": ["给写作者/本书的启示与注意事项"]');
  buf.writeln('}');
  return buf.toString();
}

DeconstructReport parseDeconstructReply(
  String raw, {
  String kind = '长篇',
  String sourceTitle = '',
}) {
  final j = decodeAiJsonObject(raw);
  final ts = DateTime.now().microsecondsSinceEpoch;

  final structure = <String>[];
  final rawStructure = j['structure'] ?? j['structure_beats'] ?? j['结构'];
  if (rawStructure is List) {
    for (final e in rawStructure) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final part = _s(m['part'] ?? m['section'] ?? m['段落']);
        final summary = _s(m['summary'] ?? m['content'] ?? m['内容']);
        final hook = _s(m['hook'] ?? m['钩子'] ?? m['turn']);
        final t = [
          if (part.isNotEmpty) part,
          if (summary.isNotEmpty) summary,
          if (hook.isNotEmpty) '钩子：$hook',
        ].join('：');
        if (t.trim().isNotEmpty) structure.add(t);
      } else {
        final t = _s(e);
        if (t.isNotEmpty) structure.add(t);
      }
    }
  } else if (rawStructure is String && rawStructure.trim().isNotEmpty) {
    structure.addAll(rawStructure
        .trim()
        .split(RegExp(r'\n+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty));
  }

  final characters = <String>[];
  final rawChars = j['characters'] ?? j['人物'];
  if (rawChars is List) {
    for (final e in rawChars) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final name = _s(m['name'] ?? m['姓名'] ?? m['人物']);
        final role = _s(m['role'] ?? m['定位']);
        final fn = _s(m['function'] ?? m['function_role'] ?? m['功能'] ?? m['剧情功能']);
        final arc = _s(m['arc'] ?? m['弧光'] ?? m['变化']);
        final t = [
          [if (name.isNotEmpty) name, if (role.isNotEmpty) '（$role）'].join(),
          if (fn.isNotEmpty) fn,
          if (arc.isNotEmpty) '弧光：$arc',
        ].where((x) => x.isNotEmpty).join(' - ');
        if (t.trim().isNotEmpty) characters.add(t);
      } else {
        final t = _s(e);
        if (t.isNotEmpty) characters.add(t);
      }
    }
  }

  final oneLine = _s(j['one_line'] ?? j['oneLine'] ?? j['一句话卖点']);
  final opening = _s(j['opening'] ?? j['开篇']);
  final sellingPoints = _strListOf(j['selling_points'] ?? j['sellingPoints'] ?? j['核心卖点']);
  final highlights = _strListOf(j['highlights'] ?? j['爽点']);
  final techniques = _strListOf(j['techniques'] ?? j['可复用技法'] ?? j['技法']);
  final lessons = _strListOf(j['lessons'] ?? j['启示'] ?? j['注意事项']);

  final empty = oneLine.isEmpty &&
      opening.isEmpty &&
      sellingPoints.isEmpty &&
      structure.isEmpty &&
      characters.isEmpty &&
      highlights.isEmpty &&
      techniques.isEmpty &&
      lessons.isEmpty;
  if (empty) {
    throw const FormatException('JSON 里没有拆文内容（one_line / structure / techniques 等至少填一项）');
  }

  return DeconstructReport(
    id: 'd$ts',
    title: _s(j['title'] ?? j['标题'] ?? j['name']).isEmpty
        ? '拆文报告'
        : _s(j['title'] ?? j['标题'] ?? j['name']),
    sourceTitle: sourceTitle.trim(),
    kind: kind,
    oneLine: oneLine,
    sellingPoints: sellingPoints,
    opening: opening,
    structure: structure,
    characters: characters,
    highlights: highlights,
    techniques: techniques,
    lessons: lessons,
    createdAt: DateTime.now().toIso8601String(),
  );
}

List<String> _strListOf(Object? raw) {
  if (raw is List) {
    return raw
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  if (raw is String) {
    final t = raw.trim();
    if (t.isEmpty) return [];
    return t
        .split(RegExp(r'\n+|、|；|;'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return [];
}
