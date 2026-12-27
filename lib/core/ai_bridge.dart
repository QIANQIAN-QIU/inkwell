import 'dart:convert';

import '../models/models.dart';
import 'chapter_binding.dart';
import 'genre_packs.dart';
import 'quality_check.dart';

/// AI 协作的纯函数层：导出「给 AI 的内容」，解析「AI 返回的 JSON」。
/// 不联网、不依赖 Flutter，方便单测。

/// AI 返回的伏笔变更
class ForeshadowUpdate {
  final String title;
  final String status; // planted | resolved
  final String note;
  final String importance; // 高 / 中 / 低
  final int? plannedChapter;
  const ForeshadowUpdate({
    required this.title,
    required this.status,
    this.note = '',
    this.importance = '中',
    this.plannedChapter,
  });
}

/// AI 返回的时间线条目
class TimelineUpdate {
  final String storyTime;
  final String authorTruth;
  final String readerKnown;
  const TimelineUpdate({this.storyTime = '', this.authorTruth = '', this.readerKnown = ''});
}

/// 解析后的 AI 返回
class AiReply {
  final String chapterBody;
  final String summary;
  final String nextHook;
  final String storyTime;
  final List<String> events;
  final List<TrackedCharacter> characters;
  final List<ForeshadowUpdate> foreshadows;
  final List<String> nextCommitments;
  final List<String> continuityRisks;
  final List<TimelineUpdate> timeline;

  const AiReply({
    required this.chapterBody,
    this.summary = '',
    this.nextHook = '',
    this.storyTime = '',
    this.events = const [],
    this.characters = const [],
    this.foreshadows = const [],
    this.nextCommitments = const [],
    this.continuityRisks = const [],
    this.timeline = const [],
  });
}

String _s(Object? v) => v == null ? '' : '$v'.trim();

bool _stageMatches(CharacterStage s, int chapterNo, String chapterId) {
  final b = s.chapterBinding.trim();
  if (b.isNotEmpty) return chapterMatchesBinding(b, chapterNo);
  return s.chapterId == chapterId;
}

/// 修复 AI 常见的 JSON 毛病：
/// 1) 字符串字面量里没转义的换行 / 回车 / 制表符 / 其他控制字符；
/// 2) 对象或数组末尾多余的逗号（`{"a":1,}`）。
String _repairJson(String text) {
  final out = StringBuffer();
  var inStr = false;
  var escaped = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inStr) {
      if (escaped) {
        out.write(ch);
        escaped = false;
        continue;
      }
      if (ch == '\\') {
        out.write(ch);
        escaped = true;
        continue;
      }
      if (ch == '"') {
        inStr = false;
        out.write(ch);
        continue;
      }
      if (ch == '\n') {
        out.write('\\n');
        continue;
      }
      if (ch == '\r') {
        out.write('\\r');
        continue;
      }
      if (ch == '\t') {
        out.write('\\t');
        continue;
      }
      final code = ch.codeUnitAt(0);
      if (code < 0x20) {
        out.write('\\u${code.toRadixString(16).padLeft(4, '0')}');
        continue;
      }
      out.write(ch);
      continue;
    }
    if (ch == '"') {
      inStr = true;
      out.write(ch);
      continue;
    }
    if (ch == ',') {
      var j = i + 1;
      while (j < text.length && (text[j] == ' ' || text[j] == '\n' || text[j] == '\r' || text[j] == '\t')) {
        j++;
      }
      if (j < text.length && (text[j] == '}' || text[j] == ']')) continue;
    }
    out.write(ch);
  }
  return out.toString();
}

/// 从 AI 返回的文本里取出最外层 JSON 对象。允许 ```json 围栏和前后少量文字。
/// 第一次解析失败时自动尝试修复常见毛病（正文里没转义的换行、尾逗号等）再解析一次。
Map<String, dynamic> decodeAiJsonObject(String raw) {
  var text = raw.trim();
  if (text.isEmpty) throw const FormatException('内容为空，请先粘贴 AI 返回的 JSON');
  // 去掉 BOM / 零宽字符，避免 jsonDecode 第一眼就炸
  text = text.replaceAll('\uFEFF', '').replaceAll('\u200B', '');
  if (text.startsWith('```')) {
    final firstNl = text.indexOf('\n');
    if (firstNl >= 0) text = text.substring(firstNl + 1).trim();
    if (text.endsWith('```')) text = text.substring(0, text.length - 3).trim();
  }
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('没有找到 JSON 对象，请确认 AI 返回的是要求格式的 JSON');
  }
  final slice = text.substring(start, end + 1);
  dynamic decoded;
  try {
    decoded = jsonDecode(slice);
  } on FormatException {
    try {
      decoded = jsonDecode(_repairJson(slice));
    } on FormatException {
      throw const FormatException(
          'JSON 格式有误：常见原因是正文里的换行或引号没转义、少了括号或逗号。可以让 AI 重新输出，或手动检查后再试');
    }
  }
  if (decoded is! Map) throw const FormatException('最外层必须是一个 JSON 对象');
  return decoded.cast<String, dynamic>();
}

List<String> _strList(Object? raw) {
  if (raw is List) {
    return raw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
  }
  if (raw is String) {
    final t = raw.trim();
    if (t.isEmpty) return [];
    return t
        .split(RegExp(r'[、,，;；\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return [];
}

int? _intOrNull(Object? raw) {
  if (raw is num) return raw.toInt();
  final t = '${raw ?? ''}'.trim();
  if (t.isEmpty) return null;
  final m = RegExp(r'-?\d+').firstMatch(t);
  return m == null ? null : int.tryParse(m.group(0)!);
}

String _normalizeStatus(Object? raw) {
  final s = _s(raw).toLowerCase();
  if (s == 'resolved' || s == '已回收' || s == '回收' || s == '已收' || s == 'paid' || s == 'payoff') {
    return 'resolved';
  }
  return 'planted';
}

/// 解析 AI 返回内容。允许带 ```json 围栏、前后有少量文字；
/// 找不到合法 JSON 或缺正文时抛出 [FormatException]。
AiReply parseAiReply(String raw) {
  final j = decodeAiJsonObject(raw);

  final body = _s(j['chapter_body'] ?? j['body'] ?? j['content'] ?? j['text']);
  if (body.isEmpty) throw const FormatException('JSON 里缺少 chapter_body（本章正文）');

  final summary = _s(j['summary']);
  final hook = _s(j['next_hook'] ?? j['hook']);
  final storyTime = _s(j['story_time'] ?? j['storyTime']);
  final events = _strList(j['events']);

  final chars = <TrackedCharacter>[];
  final rawChars = j['character_states'] ?? j['characters'];
  if (rawChars is List) {
    for (final e in rawChars) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final name = _s(m['name'] ?? m['人物'] ?? m['角色']);
        if (name.isEmpty) continue;
        chars.add(TrackedCharacter(
          name: name,
          location: _s(m['location'] ?? m['位置'] ?? m['地点']),
          state: _s(m['state'] ?? m['状态']),
          goal: _s(m['goal'] ?? m['目标']),
          abilities: _strList(m['abilities'] ?? m['能力'] ?? m['能力手段']),
          resources: _strList(m['resources'] ?? m['资源'] ?? m['筹码']),
          knowledge: _strList(m['knowledge'] ?? m['已知信息'] ?? m['已知']),
          openThreads: _strList(m['open_threads'] ?? m['openThreads'] ?? m['未结线']),
        ));
      } else {
        final t = _s(e);
        if (t.isNotEmpty) chars.add(TrackedCharacter(name: t));
      }
    }
  }

  final fores = <ForeshadowUpdate>[];
  final rawFores = j['foreshadows'] ?? j['foreshadow_updates'];
  if (rawFores is List) {
    for (final e in rawFores) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final title = _s(m['title'] ?? m['name'] ?? m['伏笔'] ?? m['summary']);
        if (title.isEmpty) continue;
        final imp = _s(m['importance'] ?? m['重要度'] ?? m['level']);
        fores.add(ForeshadowUpdate(
          title: title,
          status: _normalizeStatus(m['status'] ?? m['状态'] ?? m['action']),
          note: _s(m['note'] ?? m['说明'] ?? m['description']),
          importance: imp.isEmpty ? '中' : imp,
          plannedChapter: _intOrNull(m['planned_chapter'] ?? m['plannedChapter'] ?? m['计划回收章']),
        ));
      } else {
        final t = _s(e);
        if (t.isNotEmpty) {
          fores.add(ForeshadowUpdate(title: t, status: 'planted'));
        }
      }
    }
  }

  final timeline = <TimelineUpdate>[];
  final rawTimeline = j['timeline'] ?? j['timeline_events'];
  if (rawTimeline is List) {
    for (final e in rawTimeline) {
      if (e is Map) {
        final m = e.cast<String, dynamic>();
        final tu = TimelineUpdate(
          storyTime: _s(m['story_time'] ?? m['storyTime'] ?? m['time']),
          authorTruth: _s(m['author_truth'] ?? m['authorTruth'] ?? m['fact'] ?? m['真相']),
          readerKnown: _s(m['reader_known'] ?? m['readerKnown'] ?? m['读者已知'] ?? m['已知']),
        );
        if (tu.authorTruth.isNotEmpty || tu.readerKnown.isNotEmpty || tu.storyTime.isNotEmpty) {
          timeline.add(tu);
        }
      }
    }
  }

  return AiReply(
    chapterBody: body,
    summary: summary,
    nextHook: hook,
    storyTime: storyTime,
    events: events,
    characters: chars,
    foreshadows: fores,
    nextCommitments: _strList(j['next_commitments'] ?? j['nextCommitments'] ?? j['下一章承诺']),
    continuityRisks: _strList(j['continuity_risks'] ?? j['continuityRisks'] ?? j['连续性风险']),
    timeline: timeline,
  );
}

/// 提示词里的一个分段：以【标题】开头的一块（【本章】【流派要点：xxx】【文风与硬约束】……）。
class PromptSection {
  final String header;
  final String body;
  const PromptSection(this.header, this.body);
}

/// 按【…】标题把整段提示词切成分段，供界面逐个方框展示、点击进配置。
List<PromptSection> splitPromptSections(String prompt) {
  final result = <PromptSection>[];
  var header = '';
  final body = <String>[];
  void flush() {
    final b = body.join('\n').trim();
    if (header.isEmpty && b.isEmpty) return;
    result.add(PromptSection(header, b));
  }

  for (final line in prompt.split('\n')) {
    final t = line.trimRight();
    if (t.startsWith('【') && t.contains('】')) {
      flush();
      header = t.trim();
      body.clear();
    } else {
      body.add(line);
    }
  }
  flush();
  return result;
}

/// 宽松解析：AI 直接返回小说正文（不是 JSON）时，把整段当作本章正文。
/// 只有明确「没有找到 JSON 对象」且内容够长时才兜底，避免把缺字段的坏 JSON 误当正文。
AiReply parseAiReplyLoose(String raw) {
  final text = raw.trim();
  if (text.isEmpty) throw const FormatException('内容为空，请先粘贴 AI 返回的正文或 JSON');
  try {
    return parseAiReply(text);
  } on FormatException catch (e) {
    if (e.message.contains('没有找到 JSON 对象') && text.length >= 20) {
      return AiReply(chapterBody: text);
    }
    rethrow;
  }
}

/// 组装给 AI 的整章请求文本。包含：作品信息、本章细纲（含细纲要素）、绑定人物/设定、
/// 本章 AI 助写小节配置、前情摘要/上一章结尾原文、人物最近状态、时间线、
/// 未回收伏笔、文风与硬约束、流派要点，以及返回 JSON 的格式要求。
///
/// 单章目标字数、本章写作要求、文风与硬约束、流派要点都取自 [BookExtras.promptConfig]
/// （可配置；[targetWords] 显式传入时覆盖配置）；[previousBody] 为上一章正文，
/// 只取结尾几百字作接文气参考，不整个塞给 AI。
String buildAiChapterPrompt(
  Book book,
  BookExtras extras,
  String chapterId, {
  int? targetWords,
  String previousBody = '',
}) {
  final cfg = extras.promptConfig;
  final rawTarget = targetWords ?? cfg.chapterWords;
  final tw = rawTarget <= 0 ? 2200 : rawTarget;
  final orderedAll = <ChapterMeta>[];
  for (final v in book.volumes) {
    orderedAll.addAll(v.chapters);
  }
  var chapterNo = 0;
  ChapterMeta? chapter;
  ChapterMeta? prevChapter;
  String volumeTitle = '';
  for (final v in book.volumes) {
    for (final c in v.chapters) {
      chapterNo++;
      if (c.id == chapterId) {
        chapter = c;
        volumeTitle = v.title;
        if (chapterNo > 1) prevChapter = orderedAll[chapterNo - 2];
      }
    }
  }
  if (chapter == null) return '';
  final no = chapterNo;
  final prevTrack = prevChapter == null ? null : extras.tracks[prevChapter.id];

  final buf = StringBuffer();
  buf.writeln('你是中文网文作者，请按以下设定与细纲写完整的一章正文，然后只返回一个 JSON。');
  buf.writeln();
  buf.writeln('【作品信息】');
  buf.writeln('频道/分类：${book.channel.trim().isEmpty ? '未选' : book.channel.trim()} / ${book.genre.trim().isEmpty ? '未选' : book.genre.trim()}');
  if (book.tags.isNotEmpty) buf.writeln('标签：${book.tags.join('、')}');
  if (book.synopsis.trim().isNotEmpty) buf.writeln('简介：${book.synopsis.trim()}');
  buf.writeln();
  buf.writeln('【本章】第$no章 ${chapter.title}${volumeTitle.trim().isEmpty ? '' : '（$volumeTitle）'}');
  final band = wordBand(tw);
  final chapterReq = cfg.chapterRequirement.trim();
  buf.writeln('目标字数：约 $tw 字（建议 ${band.low}~${band.high} 字）。$chapterReq');
  if (prevTrack != null && prevTrack.hook.trim().isNotEmpty) {
    buf.writeln('开篇承接：上一章章末钩子「${prevTrack.hook.trim()}」，本章开头要接住它。');
  }
  buf.writeln();

  // 本章大纲/细纲
  final linked = extras.outline.where((e) => e.chapterId == chapterId).toList();
  buf.writeln('【本章细纲】');
  if (linked.isEmpty) {
    buf.writeln('（本书还没给本章关联大纲节点，请按人物与设定自然推进，别写崩人设。）');
  } else {
    final byId = {for (final e in extras.outline) e.id: e};
    for (final item in linked) {
      final chain = <String>[];
      var parentId = item.parentId;
      var guard = 0;
      while (parentId != null && parentId.isNotEmpty && guard < 6) {
        final p = byId[parentId];
        if (p == null) break;
        chain.insert(0, p.title);
        parentId = p.parentId;
        guard++;
      }
      if (chain.isNotEmpty) buf.writeln('所属：${chain.join(' > ')}');
      buf.writeln('节点：${item.title}');
      if (item.coreEvent.trim().isNotEmpty) buf.writeln('核心事件：${item.coreEvent.trim()}');
      if (item.emotion.trim().isNotEmpty) buf.writeln('目标情绪：${item.emotion.trim()}');
      if (item.goal.trim().isNotEmpty) buf.writeln('主角目标/关键选择：${item.goal.trim()}');
      if (item.openingHook.trim().isNotEmpty) buf.writeln('章首钩子：${item.openingHook.trim()}');
      if (item.payoff.trim().isNotEmpty) buf.writeln('爽点：${item.payoff.trim()}');
      if (item.endingHook.trim().isNotEmpty) buf.writeln('章末钩子：${item.endingHook.trim()}');
      if (item.beats.trim().isNotEmpty) buf.writeln('情节走向：\n${item.beats.trim()}');
      if (item.content.trim().isNotEmpty) buf.writeln('补充备注：${item.content.trim()}');
      final missing = missingOutlineFields(item);
      if (missing.isNotEmpty) {
        buf.writeln('（细纲缺项：${missing.join('、')}；请按已有信息合理补全，不要偏离核心事件和人物处境。）');
      }
    }
  }
  buf.writeln();

  // 绑定到本章的人物（没绑定时退回全部）
  final allChars = extras.characters;
  final matchedChars = allChars.where((c) {
    final b = c.chapterBinding.trim();
    if (chapterMatchesBinding(b, no)) return true;
    return c.stages.any((s) => _stageMatches(s, no, chapterId));
  }).toList();
  final chars = matchedChars.isNotEmpty ? matchedChars : allChars;
  buf.writeln('【人物】');
  if (chars.isEmpty) {
    buf.writeln('（暂无人物卡）');
  } else {
    for (var i = 0; i < chars.length; i++) {
      final c = chars[i];
      CharacterStage? stage;
      for (final s in c.stages) {
        if (_stageMatches(s, no, chapterId)) {
          stage = s;
          break;
        }
      }
      final n = i + 1;
      buf.writeln('人物$n：${c.name}');
      if (c.role.trim().isNotEmpty) buf.writeln('人物$n定位：${c.role.trim()}');
      final gender = c.gender.trim();
      final age = stage?.age.trim().isNotEmpty == true
          ? stage!.age.trim()
          : c.age.trim();
      final appearance = stage?.appearance.trim().isNotEmpty == true
          ? stage!.appearance.trim()
          : c.appearance.trim();
      if (gender.isNotEmpty) buf.writeln('人物$n性别：$gender');
      if (age.isNotEmpty) buf.writeln('人物$n年龄：$age');
      if (appearance.isNotEmpty) buf.writeln('人物$n外貌：$appearance');
      final personality = stage?.feature.trim().isNotEmpty == true
          ? stage!.feature.trim()
          : c.personality.trim();
      if (personality.isNotEmpty) buf.writeln('人物$n性格：$personality');
      final background = stage?.background.trim().isNotEmpty == true
          ? stage!.background.trim()
          : c.background.trim();
      if (background.isNotEmpty) buf.writeln('人物$n背景：$background');
      final relations = stage?.relations.trim().isNotEmpty == true
          ? stage!.relations.trim()
          : c.relations.trim();
      if (relations.isNotEmpty) buf.writeln('人物$n关系：$relations');
      if (stage != null && stage.specialty.trim().isNotEmpty) {
        buf.writeln('人物$n特长：${stage.specialty.trim()}');
      }
    }
  }
  buf.writeln();

  // 绑定到本章的设定（没绑定时退回全部）
  final allWorld = extras.world;
  final matchedWorld = allWorld
      .where((w) => chapterMatchesBinding(w.chapterBinding.trim(), no))
      .toList();
  final world = matchedWorld.isNotEmpty ? matchedWorld : allWorld;
  buf.writeln('【设定】');
  if (world.isEmpty) {
    buf.writeln('（暂无设定条目）');
  } else {
    for (final w in world) {
      buf.writeln('${w.category.trim().isEmpty ? '设定' : w.category.trim()}：${w.title}');
      if (w.content.trim().isNotEmpty) buf.writeln(w.content.trim());
    }
  }
  buf.writeln();

  // 本章 AI 助写小节配置
  final sections = extras.aiPrompts[chapterId]?.sections ?? const <AiSection>[];
  if (sections.isNotEmpty) {
    buf.writeln('【本章小节配置】');
    buf.writeln('同一章不同小节按顺序拼接成完整章节；下面的小节正文按小节1 → 小节2 → …依次接续，写整章时保持这个顺序与衔接。');
    for (var i = 0; i < sections.length; i++) {
      final sec = sections[i];
      final peopleNames = extras.characters
          .where((c) => sec.characterIds.contains(c.id))
          .map((e) => e.name)
          .where((e) => e.trim().isNotEmpty)
          .toList();
      final placeNames = extras.world
          .where((w) => sec.locationIds.contains(w.id))
          .map((e) => e.title)
          .where((e) => e.trim().isNotEmpty)
          .toList();
      final scenes = sec.scenes.where((e) => e.trim().isNotEmpty).toList();
      final plots = sec.plots.where((e) => e.trim().isNotEmpty).toList();
      final details = sec.details.where((e) => e.trim().isNotEmpty).toList();
      final foreshadows = sec.foreshadows.where((e) => e.trim().isNotEmpty).toList();
      final sectionBody = sec.body.trim();
      if (peopleNames.isEmpty &&
          placeNames.isEmpty &&
          scenes.isEmpty &&
          plots.isEmpty &&
          details.isEmpty &&
          foreshadows.isEmpty &&
          sectionBody.isEmpty) {
        continue;
      }
      buf.writeln('小节${i + 1}：${sec.title}');
      if (peopleNames.isNotEmpty) buf.writeln('人物：${peopleNames.join('、')}');
      if (placeNames.isNotEmpty) buf.writeln('地点：${placeNames.join('、')}');
      for (var k = 0; k < scenes.length; k++) {
        buf.writeln('场景描写${k + 1}：${scenes[k].trim()}');
      }
      for (var k = 0; k < plots.length; k++) {
        buf.writeln('情节${k + 1}：${plots[k].trim()}');
      }
      for (var k = 0; k < details.length; k++) {
        buf.writeln('注意细节${k + 1}：${details[k].trim()}');
      }
      for (var k = 0; k < foreshadows.length; k++) {
        buf.writeln('伏笔${k + 1}：${foreshadows[k].trim()}');
      }
      if (sectionBody.isNotEmpty) {
        buf.writeln('本节正文：\n$sectionBody');
      }
    }
    buf.writeln();
  }

  // 前情：最近 3 章追踪摘要
  final prevTracks = <(ChapterMeta, ChapterTrack)>[];
  for (final c in orderedAll) {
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
      final evs = e.$2.events.where((x) => x.trim().isNotEmpty).toList();
      if (evs.isNotEmpty) buf.writeln('关键事件：${evs.join('；')}');
      if (e.$2.hook.trim().isNotEmpty) buf.writeln('章末钩子：${e.$2.hook.trim()}');
    }
    buf.writeln();
  }

  // 上一章留下的承诺与风险
  if (prevTrack != null) {
    final commits = prevTrack.nextCommitments.where((e) => e.trim().isNotEmpty).toList();
    if (commits.isNotEmpty) {
      buf.writeln('【上一章留下的承诺（本章要推进或兑现）】');
      for (final c in commits) {
        buf.writeln('- ${c.trim()}');
      }
      buf.writeln();
    }
    final risks = prevTrack.continuityRisks.where((e) => e.trim().isNotEmpty).toList();
    if (risks.isNotEmpty) {
      buf.writeln('【连续性风险（写作时注意对账，别前后矛盾）】');
      for (final r in risks) {
        buf.writeln('- ${r.trim()}');
      }
      buf.writeln();
    }
  }

  // 人物最近状态：按章节顺序取每个角色最后一次出现的状态
  final latestStates = <String, TrackedCharacter>{};
  for (final c in orderedAll) {
    if (c.id == chapterId) break;
    final t = extras.tracks[c.id];
    if (t == null) continue;
    for (final ch in t.characters) {
      final name = ch.name.trim();
      if (name.isNotEmpty) latestStates[name] = ch;
    }
  }
  if (latestStates.isNotEmpty) {
    buf.writeln('【人物最近状态（前几章追踪）】');
    for (final ch in latestStates.values) {
      final parts = <String>[
        if (ch.location.trim().isNotEmpty) '位置：${ch.location.trim()}',
        if (ch.state.trim().isNotEmpty) '状态：${ch.state.trim()}',
        if (ch.goal.trim().isNotEmpty) '眼下目标：${ch.goal.trim()}',
      ];
      buf.writeln('- ${ch.name.trim()}${parts.isEmpty ? '' : '（${parts.join('，')}）'}');
      if (ch.abilities.isNotEmpty) buf.writeln('  能力：${ch.abilities.join('、')}');
      if (ch.resources.isNotEmpty) buf.writeln('  资源：${ch.resources.join('、')}');
      if (ch.knowledge.isNotEmpty) buf.writeln('  已知信息：${ch.knowledge.join('、')}');
      if (ch.openThreads.isNotEmpty) buf.writeln('  未结线索：${ch.openThreads.join('、')}');
    }
    buf.writeln();
  }

  // 双时间线：作者真相 vs 读者已知
  final tl = extras.timeline;
  if (tl.isNotEmpty) {
    buf.writeln('【时间线（作者真相 / 读者已知）】');
    final recent = tl.length <= 6 ? tl : tl.sublist(tl.length - 6);
    for (final e in recent) {
      buf.writeln('- ${e.storyTime.trim().isEmpty ? '' : '[${e.storyTime.trim()}] '}'
          '作者真相：${e.authorTruth.trim().isEmpty ? '—' : e.authorTruth.trim()}；'
          '读者已知：${e.readerKnown.trim().isEmpty ? '—' : e.readerKnown.trim()}');
    }
    buf.writeln();
  }

  // 上一章结尾原文节选：接文气用
  if (previousBody.trim().isNotEmpty) {
    buf.writeln('【上一章结尾原文（接住文气与画面用，不要照抄）】');
    buf.writeln(tailExcerpt(previousBody, 600));
    buf.writeln();
  }

  // 未回收伏笔
  final pending = extras.foreshadows.where((f) => !f.resolved).toList();
  if (pending.isNotEmpty) {
    buf.writeln('【未回收伏笔】');
    for (final f in pending) {
      final tags = <String>[
        if (f.importance.trim().isNotEmpty) '重要度：${f.importance.trim()}',
        if (f.plannedChapter != null) '计划第${f.plannedChapter}章回收',
      ];
      buf.writeln('- ${f.title}${tags.isEmpty ? '' : '（${tags.join('，')}）'}'
          '${f.note.trim().isEmpty ? '' : '：${f.note.trim()}'}');
    }
    buf.writeln();
  }

  final rules = cfg.styleRules.trim();
  if (rules.isNotEmpty || extras.styleNote.trim().isNotEmpty) {
    buf.writeln('【文风与硬约束】');
    if (rules.isNotEmpty) buf.writeln(rules);
    if (extras.styleNote.trim().isNotEmpty) {
      buf.writeln('- 作者习惯 / 本书文风：${extras.styleNote.trim()}');
    }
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
  buf.writeln('  "chapter_body": "本章正文全文，换行用 \\n",');
  buf.writeln('  "summary": "本章发生了什么，一两句话",');
  buf.writeln('  "next_hook": "章末留下的钩子或悬而未决的事",');
  buf.writeln('  "story_time": "本章故事时间，例如：极寒第3天 夜",');
  buf.writeln('  "events": ["本章关键事件1", "本章关键事件2"],');
  buf.writeln('  "character_states": [');
  buf.writeln('    {"name": "人物名", "location": "本章结束时在哪", "state": "状态/伤势/情绪/处境", "goal": "眼下目标", "abilities": ["能力/手段"], "resources": ["物资/筹码"], "knowledge": ["已知信息"], "open_threads": ["没结的线"]}');
  buf.writeln('  ],');
  buf.writeln('  "timeline": [');
  buf.writeln('    {"story_time": "故事时间", "author_truth": "作者知道的真相/隐情", "reader_known": "读者当前知道到什么程度"}');
  buf.writeln('  ],');
  buf.writeln('  "next_commitments": ["下一章必须兑现或推进的事"],');
  buf.writeln('  "continuity_risks": ["需要以后对账的细节/伏笔风险"],');
  buf.writeln('  "foreshadows": [');
  buf.writeln('    {"title": "伏笔名", "status": "planted 或 resolved", "importance": "高/中/低", "planned_chapter": 123, "note": "埋下或回收的说明"}');
  buf.writeln('  ]');
  buf.writeln('}');
  buf.writeln('character_states 只写本章出场或有变化的人物；foreshadows 只记录作者在小节里写明的伏笔（或前文已埋的伏笔）在本章的埋设 / 推进 / 回收，不要自己新编伏笔，也不要把作者写的伏笔改掉；没有就给空数组（planned_chapter 不知道可以写 null）。timeline 只在真相或读者认知有变化时写。');
  buf.writeln('如果只想让 AI 写正文，也可以只返回最基本的 {"chapter_body":"本章正文全文"}；软件会只写入正文，其它字段留空。');
  return buf.toString();
}
