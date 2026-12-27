import 'dart:convert';

import '../models/models.dart';
import 'ai_bridge.dart';

/// AI 生成人物 / 设定的请求类型。
enum AiCardKind { character, world }

/// 生成的草稿：只取名称和描述，其余由软件填默认值。
class AiCardDraft {
  final String name;
  final String description;

  /// 人物结构化字段（AI 生成人物时填；设定只用 description）
  final String role;
  final String gender;
  final String age;
  final String appearance;
  final String personality;
  final String specialty;
  final String background;
  final String relations;

  const AiCardDraft({
    required this.name,
    required this.description,
    this.role = '',
    this.gender = '',
    this.age = '',
    this.appearance = '',
    this.personality = '',
    this.specialty = '',
    this.background = '',
    this.relations = '',
  });
}

/// 拼「给 AI 的请求」：只要求返回 name + description 的 JSON 数组。
String buildAiCardPrompt(
  Book book,
  AiCardKind kind,
  String requirement, {
  int count = 1,
  List<String> existingNames = const [],
  List<String> contextItems = const [],
}) {
  final buf = StringBuffer();
  final isCharacter = kind == AiCardKind.character;
  buf.writeln('你是中文网文设定编辑。请根据作品信息和作者描述，生成${isCharacter ? '人物' : '设定条目'}，只返回一个 JSON 数组，不要解释、不要 Markdown 围栏。');
  buf.writeln();
  buf.writeln('【作品信息】');
  buf.writeln('书名：${book.title}');
  buf.writeln('频道/分类：${book.channel.trim().isEmpty ? '未选' : book.channel.trim()} / ${book.genre.trim().isEmpty ? '未选' : book.genre.trim()}');
  if (book.tags.isNotEmpty) buf.writeln('标签：${book.tags.join('、')}');
  if (book.synopsis.trim().isNotEmpty) buf.writeln('简介：${book.synopsis.trim()}');
  buf.writeln();
  buf.writeln('【已有${isCharacter ? '人物' : '设定'}（不要重复生成）】');
  final names = existingNames.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  buf.writeln(names.isEmpty ? '暂无' : names.join('、'));
  buf.writeln();
  if (contextItems.isNotEmpty) {
    buf.writeln('【前置条件：参考这些已有条目来生成，保持设定一致】');
    for (final item in contextItems) {
      if (item.trim().isNotEmpty) buf.writeln(item.trim());
    }
    buf.writeln();
  }
  buf.writeln('【作者描述】');
  buf.writeln(requirement.trim().isEmpty ? '无特别要求，按题材合理发挥，要有用、有辨识度。' : requirement.trim());
  buf.writeln();
  buf.writeln('【生成要求】');
  buf.writeln('- 生成 $count 条。');
  buf.writeln(isCharacter
      ? '- 人物返回这些字段：name（姓名）、role（人物定位：如主角、反派、导师、对手，按这个人物在故事里的实际作用写，不要一律写配角）、gender（性别）、age（年龄）、appearance（外貌，一两句）、personality（性格，一两句）、specialty（特长/本事，一两句）、background（背景/处境，一两句）、relations（与他人的关系，一两句）。名字要像真人，不要"人物A"这种占位；每个字段都写具体，别空着。'
      : '- 设定条目返回 name（名称）和 description（一段描述）：写清是什么、有什么规则/来历/限制；名称要具体，不要"某设定"这种占位。');
  buf.writeln('- 不要与上面已有的名称重复。');
  buf.writeln('- 描述 60~150 字，具体可用，不要空话套话。');
  buf.writeln();
  return buf.toString() + _schema(kind);
}

String _schema(AiCardKind kind) {
  final isCharacter = kind == AiCardKind.character;
  if (isCharacter) {
    return '只返回 JSON 数组，格式：\n'
        '[\n'
        '  {"name":"人物姓名","role":"人物定位（如主角/反派/导师/对手，按实际作用写）","gender":"男","age":"20岁","appearance":"外貌","personality":"性格","specialty":"特长","background":"背景","relations":"关系"}\n'
        ']\n'
        '字段名固定为上面这些，不要其它字段，不要包在对象里。';
  }
  return '只返回 JSON 数组，格式：\n'
      '[\n'
      '  {"name": "设定名称", "description": "一段具体描述"}\n'
      ']\n'
      '字段名固定为 name 和 description；不要其它字段，不要包在对象里。';
}

/// 解析 AI 返回：兼容顶层数组、{"characters":[...]} / {"world":[...]}、中文字段名。
List<AiCardDraft> parseAiCardReply(String raw) {
  var text = raw.trim();
  if (text.isEmpty) throw const FormatException('内容为空，请先粘贴 AI 返回的 JSON');
  if (text.startsWith('```')) {
    final nl = text.indexOf('\n');
    if (nl >= 0) text = text.substring(nl + 1).trim();
    if (text.endsWith('```')) text = text.substring(0, text.length - 3).trim();
  }
  dynamic decoded;
  final start = text.indexOf('[');
  final objStart = text.indexOf('{');
  try {
    if (start >= 0 && (objStart < 0 || start < objStart)) {
      final end = text.lastIndexOf(']');
      if (end <= start) throw const FormatException('bad');
      decoded = jsonDecode(text.substring(start, end + 1));
    } else {
      final j = decodeAiJsonObject(text);
      decoded = j['characters'] ?? j['world'] ?? j['items'] ?? j['list'] ??
          j['人物'] ?? j['设定'] ?? j['data'];
      if (decoded == null) throw const FormatException('bad');
    }
  } catch (_) {
    throw const FormatException('没看懂 AI 返回的内容：需要 name 和 description 的 JSON 数组');
  }
  if (decoded is! List) {
    throw const FormatException('最外层应该是数组，或包含 characters / world 数组的对象');
  }
  final out = <AiCardDraft>[];
  for (final e in decoded) {
    if (e is! Map) continue;
    final name = '${e['name'] ?? e['title'] ?? e['名称'] ?? ''}'.trim();
    final desc = '${e['description'] ?? e['desc'] ?? e['content'] ?? e['描述'] ?? ''}'.trim();
    if (name.isEmpty) continue;
    String f(String key, [String? alt]) =>
        '${e[key] ?? (alt != null ? e[alt] : '') ?? ''}'.trim();
    out.add(AiCardDraft(
      name: name,
      description: desc,
      role: f('role', '定位'),
      gender: f('gender', '性别'),
      age: f('age', '年龄'),
      appearance: f('appearance', '外貌'),
      personality: f('personality', '性格'),
      specialty: f('specialty', '特长'),
      background: f('background', '背景'),
      relations: f('relations', '关系'),
    ));
  }
  if (out.isEmpty) throw const FormatException('没解析出可用条目：每条至少要有 name 字段');
  return out;
}
