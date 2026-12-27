import '../models/models.dart';
import 'ai_bridge.dart';

/// 从剪贴板导入小节配置的结果：人物/地点按名字匹配已有卡片，其余是多条文本。
class AiSectionImport {
  final List<String> characterIds;
  final List<String> locationIds;
  final List<String> scenes;
  final List<String> plots;
  final List<String> details;
  final List<String> foreshadows;

  /// 没匹配到人物卡/设定条目的名字（提示用户先建档）
  final List<String> unmatched;

  const AiSectionImport({
    this.characterIds = const [],
    this.locationIds = const [],
    this.scenes = const [],
    this.plots = const [],
    this.details = const [],
    this.foreshadows = const [],
    this.unmatched = const [],
  });

  bool get isEmpty =>
      characterIds.isEmpty &&
      locationIds.isEmpty &&
      scenes.isEmpty &&
      plots.isEmpty &&
      details.isEmpty &&
      foreshadows.isEmpty;
}

List<String> _lines(Object? raw) {
  if (raw is List) {
    return raw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
  }
  if (raw is String) {
    return raw
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
  return [];
}

List<String> _names(Object? raw) {
  final items = raw is List
      ? raw
          .map((e) => e is Map ? '${e['name'] ?? e['title'] ?? e['姓名'] ?? ''}' : '$e')
          .toList()
      : (raw is String ? raw.split(RegExp(r'[、,，\n]+')) : const []);
  return items
      .map((e) => '$e'.trim())
      .where((e) => e.isNotEmpty)
      .toList();
}

String _stripPrefix(String line) {
  var s = line.trim();
  final m = RegExp(r'^(?:人物|地点|场景描写|情节|情节描写|注意细节|细节|伏笔)\d*\s*[:：]\s*').firstMatch(s);
  if (m != null) s = s.substring(m.end).trim();
  if (s.startsWith('- ')) s = s.substring(2).trim();
  return s;
}

/// 解析剪贴板里的小节内容。支持 JSON（可带 ```json 围栏），也支持带【人物】/【场景描写】等标题的纯文本。
/// 人物/地点按名字跟本书已有卡片匹配；匹配不到的名字放进 [unmatched]，不会凭空建卡。
AiSectionImport parseAiSectionImport(String raw, BookExtras extras) {
  final text = raw.trim();
  if (text.isEmpty) {
    throw const FormatException('剪贴板里没有内容，请先复制 AI 返回的小节配置');
  }

  final charNames = <String>[];
  final placeNames = <String>[];
  final rawCharIds = <String>[];
  final rawPlaceIds = <String>[];
  final scenes = <String>[];
  final plots = <String>[];
  final details = <String>[];
  final foreshadows = <String>[];

  if (text.startsWith('{') || text.startsWith('```')) {
    final j = decodeAiJsonObject(text);
    charNames.addAll(_names(j['characters'] ?? j['人物'] ?? j['character_names']));
    placeNames.addAll(_names(j['locations'] ?? j['places'] ?? j['world'] ?? j['地点']));
    rawCharIds.addAll(_names(j['characterIds'] ?? j['character_ids']));
    rawPlaceIds.addAll(_names(j['locationIds'] ?? j['location_ids']));
    scenes.addAll(_lines(j['scenes'] ?? j['场景描写'] ?? j['场景']));
    plots.addAll(_lines(j['plots'] ?? j['情节描写'] ?? j['情节']));
    details.addAll(_lines(j['details'] ?? j['注意细节'] ?? j['细节']));
    foreshadows.addAll(_lines(j['foreshadows'] ?? j['伏笔']));
  } else {
    var section = '';
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final header = RegExp(r'^【(.+?)】').firstMatch(t);
      if (header != null) {
        final key = header.group(1)!;
        section = key.contains('人物')
            ? 'characters'
            : (key.contains('地点') || key.contains('场景地点'))
                ? 'locations'
                : key.contains('场景')
                    ? 'scenes'
                    : key.contains('情节')
                        ? 'plots'
                        : (key.contains('细节') || key.contains('注意'))
                            ? 'details'
                            : key.contains('伏笔')
                                ? 'foreshadows'
                                : 'other';
        final rest = t.substring(header.end).trim();
        if (rest.isEmpty) continue;
        if (section == 'characters' || section == 'locations') {
          (section == 'characters' ? charNames : placeNames).addAll(_names(rest));
        } else if (section != 'other') {
          final v = _stripPrefix(rest);
          if (v.isNotEmpty) {
            (section == 'scenes'
                    ? scenes
                    : section == 'plots'
                        ? plots
                        : section == 'details'
                            ? details
                            : foreshadows)
                .add(v);
          }
        }
        continue;
      }
      // 没有【】标题时按行首前缀判断
      if (RegExp(r'^人物\d*\s*[:：]').hasMatch(t)) {
        charNames.addAll(_names(_stripPrefix(t)));
      } else if (RegExp(r'^地点\d*\s*[:：]').hasMatch(t)) {
        placeNames.addAll(_names(_stripPrefix(t)));
      } else if (RegExp(r'^场景(?:描写)?\d*\s*[:：]').hasMatch(t)) {
        scenes.add(_stripPrefix(t));
      } else if (RegExp(r'^情节(?:描写)?\d*\s*[:：]').hasMatch(t)) {
        plots.add(_stripPrefix(t));
      } else if (RegExp(r'^(?:注意细节|细节)\d*\s*[:：]').hasMatch(t)) {
        details.add(_stripPrefix(t));
      } else if (RegExp(r'^伏笔\d*\s*[:：]').hasMatch(t)) {
        foreshadows.add(_stripPrefix(t));
      } else if (section != 'other' && section.isNotEmpty) {
        final v = _stripPrefix(t);
        if (v.isEmpty) continue;
        if (section == 'characters') {
          charNames.addAll(_names(v));
        } else if (section == 'locations') {
          placeNames.addAll(_names(v));
        } else if (section == 'scenes') {
          scenes.add(v);
        } else if (section == 'plots') {
          plots.add(v);
        } else if (section == 'details') {
          details.add(v);
        } else if (section == 'foreshadows') {
          foreshadows.add(v);
        }
      }
    }
  }

  final unmatched = <String>[];
  final charIds = <String>[];
  for (final name in charNames) {
    final found = extras.characters.where((c) => c.name.trim() == name).firstOrNull;
    if (found == null) {
      if (!unmatched.contains('人物：$name')) unmatched.add('人物：$name');
    } else if (!charIds.contains(found.id)) {
      charIds.add(found.id);
    }
  }
  for (final id in rawCharIds) {
    if (extras.characters.any((c) => c.id == id) && !charIds.contains(id)) charIds.add(id);
  }
  final placeIds = <String>[];
  for (final name in placeNames) {
    final found = extras.world.where((w) => w.title.trim() == name).firstOrNull;
    if (found == null) {
      if (!unmatched.contains('地点：$name')) unmatched.add('地点：$name');
    } else if (!placeIds.contains(found.id)) {
      placeIds.add(found.id);
    }
  }
  for (final id in rawPlaceIds) {
    if (extras.world.any((w) => w.id == id) && !placeIds.contains(id)) placeIds.add(id);
  }

  final result = AiSectionImport(
    characterIds: charIds,
    locationIds: placeIds,
    scenes: scenes.map(_stripPrefix).where((e) => e.isNotEmpty).toList(),
    plots: plots.map(_stripPrefix).where((e) => e.isNotEmpty).toList(),
    details: details.map(_stripPrefix).where((e) => e.isNotEmpty).toList(),
    foreshadows: foreshadows.map(_stripPrefix).where((e) => e.isNotEmpty).toList(),
    unmatched: unmatched,
  );
  if (result.isEmpty && unmatched.isEmpty) {
    throw const FormatException('没识别到可导入的内容：请用 JSON，或带【人物】【地点】【场景描写】【情节】【注意细节】【伏笔】标题的文本');
  }
  return result;
}

/// 把一章的小节正文按列表顺序拼成完整章节正文。
/// 空正文的小节跳过；小节之间空一行；没有正文时返回空串。
String joinSectionBodies(List<AiSection> sections) {
  final parts = <String>[];
  for (final sec in sections) {
    final body = sec.body.trim();
    if (body.isNotEmpty) parts.add(body);
  }
  return parts.join('\n\n');
}
