import 'dart:math' as math;

/// ---------------- 书稿结构 ----------------

class ChapterMeta {
  String id;
  String title;
  int words;
  /// draft | done
  String status;
  DateTime updatedAt;
  DateTime createdAt;
  bool starred;

  ChapterMeta({
    required this.id,
    required this.title,
    this.words = 0,
    this.status = 'draft',
    DateTime? updatedAt,
    DateTime? createdAt,
    this.starred = false,
  })  : updatedAt = updatedAt ?? DateTime.now(),
        createdAt = createdAt ?? updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'words': words,
        'status': status,
        'updatedAt': updatedAt.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'starred': starred,
      };

  factory ChapterMeta.fromJson(Map<String, dynamic> j) => ChapterMeta(
        id: j['id'] as String,
        title: (j['title'] ?? '未命名') as String,
        words: (j['words'] as num?)?.toInt() ?? 0,
        status: (j['status'] ?? 'draft') as String,
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '') as String) ?? DateTime.now(),
        createdAt: DateTime.tryParse((j['createdAt'] ?? '') as String) ??
            DateTime.tryParse((j['updatedAt'] ?? '') as String) ??
            DateTime.now(),
        starred: j['starred'] == true,
      );

  ChapterMeta copyWith({
    String? title,
    int? words,
    String? status,
    DateTime? updatedAt,
    DateTime? createdAt,
    bool? starred,
  }) =>
      ChapterMeta(
        id: id,
        title: title ?? this.title,
        words: words ?? this.words,
        status: status ?? this.status,
        updatedAt: updatedAt ?? this.updatedAt,
        createdAt: createdAt ?? this.createdAt,
        starred: starred ?? this.starred,
      );
}

class Volume {
  String id;
  String title;
  List<ChapterMeta> chapters;

  Volume({required this.id, required this.title, List<ChapterMeta>? chapters})
      : chapters = chapters ?? <ChapterMeta>[];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'chapters': chapters.map((e) => e.toJson()).toList(),
      };

  factory Volume.fromJson(Map<String, dynamic> j) => Volume(
        id: j['id'] as String,
        title: (j['title'] ?? '未命名卷') as String,
        chapters: ((j['chapters'] as List?) ?? const [])
            .map((e) => ChapterMeta.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );

  int get words => chapters.fold(0, (s, e) => s + e.words);
}

class Book {
  String id;
  String title;

  /// 频道：男频 / 女频 / 出版
  String channel;

  /// 分类：玄幻、都市、悬疑……（原版叫「书籍分类」）
  String genre;
  String synopsis;

  /// 标签，最多 5 个
  List<String> tags;

  /// 目标字数，0 表示没设
  int targetWords;

  /// 自定义封面图片路径，空则用生成的渐变封面
  String coverPath;

  int coverSeed;
  DateTime createdAt;
  DateTime updatedAt;
  List<Volume> volumes;

  Book({
    required this.id,
    required this.title,
    this.channel = '男频',
    this.genre = '玄幻',
    this.synopsis = '',
    List<String>? tags,
    this.targetWords = 0,
    this.coverPath = '',
    int? coverSeed,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<Volume>? volumes,
  })  : tags = tags ?? <String>[],
        coverSeed = coverSeed ?? math.Random().nextInt(360),
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        volumes = volumes ?? <Volume>[];

  int get words => volumes.fold(0, (s, v) => s + v.words);
  int get chapterCount => volumes.fold(0, (s, v) => s + v.chapters.length);

  ChapterMeta? get lastChapter {
    ChapterMeta? best;
    for (final v in volumes) {
      for (final c in v.chapters) {
        if (best == null || c.updatedAt.isAfter(best.updatedAt)) best = c;
      }
    }
    return best;
  }

  /// 目标字数进度 0..1，未设目标时为 0。
  double get targetProgress => targetWords <= 0 ? 0 : (words / targetWords).clamp(0.0, 1.0);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'channel': channel,
        'genre': genre,
        'synopsis': synopsis,
        'tags': tags,
        'targetWords': targetWords,
        'coverPath': coverPath,
        'coverSeed': coverSeed,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'volumes': volumes.map((e) => e.toJson()).toList(),
      };

  factory Book.fromJson(Map<String, dynamic> j) => Book(
        id: j['id'] as String,
        title: (j['title'] ?? '未命名') as String,
        channel: (j['channel'] ?? '男频') as String,
        genre: (j['genre'] ?? '玄幻') as String,
        synopsis: (j['synopsis'] ?? '') as String,
        tags: ((j['tags'] as List?) ?? const []).map((e) => '$e').toList(),
        targetWords: (j['targetWords'] as num?)?.toInt() ?? 0,
        coverPath: (j['coverPath'] ?? '') as String,
        coverSeed: (j['coverSeed'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse((j['createdAt'] ?? '') as String) ?? DateTime.now(),
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '') as String) ?? DateTime.now(),
        volumes: ((j['volumes'] as List?) ?? const [])
            .map((e) => Volume.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

/// ---------------- 写作工具：人物 / 世界观 / 大纲 ----------------

/// 一个角色在某段章节里的状态（性格 / 特长 / 背景 / 人物关系）。
class CharacterStage {
  String chapterBinding;
  String feature;
  String specialty;
  String background;
  String relations;

  /// 分章的性别 / 年龄 / 外貌（主角会随章节长大、换装，所以放进分章状态）
  String gender;
  String age;
  String appearance;

  /// 旧版本的章节 id；新数据用 chapterBinding
  String chapterId;

  CharacterStage({
    this.chapterBinding = '',
    this.feature = '',
    this.specialty = '',
    this.background = '',
    this.relations = '',
    this.gender = '',
    this.age = '',
    this.appearance = '',
    this.chapterId = '',
  });

  Map<String, dynamic> toJson() => {
        'chapterBinding': chapterBinding,
        'feature': feature,
        'specialty': specialty,
        'background': background,
        'relations': relations,
        'gender': gender,
        'age': age,
        'appearance': appearance,
        'chapterId': chapterId,
      };

  factory CharacterStage.fromJson(Map<String, dynamic> j) => CharacterStage(
        chapterBinding: (j['chapterBinding'] ?? '') as String,
        feature: (j['feature'] ?? '') as String,
        specialty: ((j['specialty'] ?? j['ability'] ?? '') as String),
        background: (j['background'] ?? '') as String,
        relations: (j['relations'] ?? '') as String,
        gender: (j['gender'] ?? '') as String,
        age: (j['age'] ?? '') as String,
        appearance: (j['appearance'] ?? '') as String,
        chapterId: (j['chapterId'] ?? '') as String,
      );
}

class CharacterCard {
  String id;
  String name;
  String role; // 主角 / 配角 / 反派 / 龙套
  String gender;
  String age;
  String appearance;
  String personality;
  String background;
  String relations;

  /// 特长 / 本事
  String specialty;

  /// 正文里标记姓名时的样式（ARGB）；null 表示用默认虚线下划线
  int? bgColor;
  int? textColor;
  bool underline;

  /// 分章状态：到某一章时这个角色的能力 / 特点 / 背景可能已经变化
  List<CharacterStage> stages;

  /// 绑定章节：空 = 未关联；"全章" 或 "1-2,5" 这样的范围
  String chapterBinding;

  /// 自定义分组（文件夹名）；空 = 未分组
  String group;

  CharacterCard({
    required this.id,
    required this.name,
    this.role = '',
    this.gender = '',
    this.age = '',
    this.appearance = '',
    this.personality = '',
    this.background = '',
    this.relations = '',
    this.specialty = '',
    this.bgColor,
    this.textColor,
    this.underline = false,
    List<CharacterStage>? stages,
    this.chapterBinding = '',
    this.group = '',
  }) : stages = stages ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role,
        'gender': gender,
        'age': age,
        'appearance': appearance,
        'personality': personality,
        'background': background,
        'relations': relations,
        'specialty': specialty,
        'bgColor': bgColor,
        'textColor': textColor,
        'underline': underline,
        'stages': stages.map((e) => e.toJson()).toList(),
        'chapterBinding': chapterBinding,
        'group': group,
      };

  factory CharacterCard.fromJson(Map<String, dynamic> j) => CharacterCard(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        role: (j['role'] ?? '') as String,
        gender: (j['gender'] ?? '') as String,
        age: (j['age'] ?? '') as String,
        appearance: (j['appearance'] ?? '') as String,
        personality: (j['personality'] ?? '') as String,
        background: (j['background'] ?? '') as String,
        relations: (j['relations'] ?? '') as String,
        specialty: (j['specialty'] ?? '') as String,
        bgColor: j['bgColor'] as int?,
        textColor: j['textColor'] as int?,
        underline: j['underline'] == true,
        stages: ((j['stages'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => CharacterStage.fromJson(e.cast<String, dynamic>()))
            .toList(),
        chapterBinding: (j['chapterBinding'] ?? '') as String,
        group: (j['group'] ?? '') as String,
      );
}

class WorldEntry {
  String id;
  String category; // 地点 / 势力 / 物品 / 功法 / 设定
  String title;
  String content;

  /// 正文里标记名称时的样式（ARGB）
  int? bgColor;
  int? textColor;
  bool underline;

  /// 绑定章节：空 = 未关联；"全章" 或 "1-2,5"
  String chapterBinding;

  /// 自定义分组（文件夹名）；空 = 未分组
  String group;

  WorldEntry({
    required this.id,
    this.category = '设定',
    required this.title,
    this.content = '',
    this.bgColor,
    this.textColor,
    this.underline = false,
    this.chapterBinding = '',
    this.group = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'category': category,
        'title': title,
        'content': content,
        'bgColor': bgColor,
        'textColor': textColor,
        'underline': underline,
        'chapterBinding': chapterBinding,
        'group': group,
      };

  factory WorldEntry.fromJson(Map<String, dynamic> j) => WorldEntry(
        id: j['id'] as String,
        category: (j['category'] ?? '设定') as String,
        title: (j['title'] ?? '') as String,
        content: (j['content'] ?? '') as String,
        bgColor: j['bgColor'] as int?,
        textColor: j['textColor'] as int?,
        underline: j['underline'] == true,
        chapterBinding: (j['chapterBinding'] ?? '') as String,
        group: (j['group'] ?? '') as String,
      );
}

class OutlineItem {
  String id;
  String title;
  String content;

  /// book / plot / character —— 原版的三类大纲
  String category;

  /// 父节点 id，空表示顶层
  String? parentId;

  /// 关联章节 id，可为空
  String? chapterId;
  bool done;

  /// 细纲要素：核心事件 / 目标情绪 / 主角目标与关键选择 / 章首钩子 /
  /// 爽点 / 章末钩子 / 情节走向。自由文本，缺项会在导入 AI 前提示。
  String coreEvent;
  String emotion;
  String goal;
  String openingHook;
  String payoff;
  String endingHook;
  String beats;

  OutlineItem({
    required this.id,
    required this.title,
    this.content = '',
    this.category = 'plot',
    this.parentId,
    this.chapterId,
    this.done = false,
    this.coreEvent = '',
    this.emotion = '',
    this.goal = '',
    this.openingHook = '',
    this.payoff = '',
    this.endingHook = '',
    this.beats = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'category': category,
        'parentId': parentId,
        'chapterId': chapterId,
        'done': done,
        'coreEvent': coreEvent,
        'emotion': emotion,
        'goal': goal,
        'openingHook': openingHook,
        'payoff': payoff,
        'endingHook': endingHook,
        'beats': beats,
      };

  factory OutlineItem.fromJson(Map<String, dynamic> j) => OutlineItem(
        id: j['id'] as String,
        title: (j['title'] ?? '') as String,
        content: (j['content'] ?? '') as String,
        category: (j['category'] ?? 'plot') as String,
        parentId: j['parentId'] as String?,
        chapterId: j['chapterId'] as String?,
        done: j['done'] == true,
        coreEvent: (j['coreEvent'] ?? '') as String,
        emotion: (j['emotion'] ?? '') as String,
        goal: (j['goal'] ?? '') as String,
        openingHook: (j['openingHook'] ?? '') as String,
        payoff: (j['payoff'] ?? '') as String,
        endingHook: (j['endingHook'] ?? '') as String,
        beats: (j['beats'] ?? '') as String,
      );
}

/// 灵感随笔。一本书可以有很多条，按标签归类，
/// 写作时从编辑器侧栏直接翻，不用退出正文。
class InspirationNote {
  String id;

  /// 名称，便于在列表里一眼认出这条灵感
  String title;
  String text;
  List<String> tags;
  bool pinned;
  DateTime createdAt;
  DateTime updatedAt;

  InspirationNote({
    required this.id,
    this.title = '',
    required this.text,
    List<String>? tags,
    this.pinned = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : tags = tags ?? <String>[],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'text': text,
        'tags': tags,
        'pinned': pinned,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory InspirationNote.fromJson(Map<String, dynamic> j) => InspirationNote(
        id: (j['id'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        text: (j['text'] ?? '') as String,
        tags: ((j['tags'] as List?) ?? const []).map((e) => '$e').toList(),
        pinned: j['pinned'] == true,
        createdAt: DateTime.tryParse((j['createdAt'] ?? '') as String) ?? DateTime.now(),
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '') as String) ?? DateTime.now(),
      );

  String get preview {
    final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 60 ? t : '${t.substring(0, 60)}…';
  }
}

/// 单章的 AI 助写配置：勾选的人物/地点 + 多条场景、情节、细节、伏笔。
/// AI 助写：一章下的一个小节（人物、地点与多条场景/情节/细节/伏笔）。
class AiSection {
  String id;
  String title;
  List<String> characterIds;
  List<String> locationIds;
  List<String> scenes;
  List<String> plots;
  List<String> details;

  /// 作者自己写的伏笔（多条，导出为 伏笔1、伏笔2……）
  List<String> foreshadows;

  /// AI 返回 / 作者写入的本节小说正文；同一章多个小节按顺序拼接成完整章节
  String body;

  AiSection({
    required this.id,
    required this.title,
    List<String>? characterIds,
    List<String>? locationIds,
    List<String>? scenes,
    List<String>? plots,
    List<String>? details,
    List<String>? foreshadows,
    this.body = '',
  })  : characterIds = characterIds ?? [],
        locationIds = locationIds ?? [],
        scenes = scenes ?? [],
        plots = plots ?? [],
        details = details ?? [],
        foreshadows = foreshadows ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'characterIds': characterIds,
        'locationIds': locationIds,
        'scenes': scenes,
        'plots': plots,
        'details': details,
        'foreshadows': foreshadows,
        'body': body,
      };

  factory AiSection.fromJson(Map<String, dynamic> j) => AiSection(
        id: (j['id'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        characterIds: ((j['characterIds'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        locationIds: ((j['locationIds'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        scenes: ((j['scenes'] as List?) ?? const []).map((e) => '$e').toList(),
        plots: ((j['plots'] as List?) ?? const []).map((e) => '$e').toList(),
        details: ((j['details'] as List?) ?? const []).map((e) => '$e').toList(),
        foreshadows: ((j['foreshadows'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        body: (j['body'] ?? '') as String,
      );
}

/// 单章的 AI 助写配置：默认自带一个小节，可添加多个。
class AiPromptData {
  List<AiSection> sections;

  AiPromptData({List<AiSection>? sections}) : sections = sections ?? [];

  Map<String, dynamic> toJson() => {
        'sections': sections.map((e) => e.toJson()).toList(),
      };

  factory AiPromptData.fromJson(Map<String, dynamic> j) {
    final raw = (j['sections'] as List?) ?? const [];
    if (raw.isNotEmpty) {
      return AiPromptData(
        sections: raw
            .whereType<Map>()
            .map((e) => AiSection.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );
    }
    // 旧版把人物/地点/场景直接存在章下：迁移成第一个小节
    final legacy = AiSection(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: '小节1',
      characterIds: ((j['characterIds'] as List?) ?? const []).map((e) => '$e').toList(),
      locationIds: ((j['locationIds'] as List?) ?? const []).map((e) => '$e').toList(),
      scenes: ((j['scenes'] as List?) ?? const []).map((e) => '$e').toList(),
      plots: ((j['plots'] as List?) ?? const []).map((e) => '$e').toList(),
      details: ((j['details'] as List?) ?? const []).map((e) => '$e').toList(),
      foreshadows: ((j['foreshadows'] as List?) ?? const []).map((e) => '$e').toList(),
    );
    return AiPromptData(sections: [legacy]);
  }
}

/// AI 协作导回：某章里一个角色的最新状态
class TrackedCharacter {
  String name;
  String location;
  String state;
  String goal;

  /// 能力 / 资源 / 已知信息 / 未结线索
  List<String> abilities;
  List<String> resources;
  List<String> knowledge;
  List<String> openThreads;

  TrackedCharacter({
    required this.name,
    this.location = '',
    this.state = '',
    this.goal = '',
    List<String>? abilities,
    List<String>? resources,
    List<String>? knowledge,
    List<String>? openThreads,
  })  : abilities = abilities ?? [],
        resources = resources ?? [],
        knowledge = knowledge ?? [],
        openThreads = openThreads ?? [];

  Map<String, dynamic> toJson() => {
        'name': name,
        'location': location,
        'state': state,
        'goal': goal,
        'abilities': abilities,
        'resources': resources,
        'knowledge': knowledge,
        'openThreads': openThreads,
      };

  factory TrackedCharacter.fromJson(Map<String, dynamic> j) => TrackedCharacter(
        name: (j['name'] ?? '') as String,
        location: (j['location'] ?? '') as String,
        state: (j['state'] ?? '') as String,
        goal: (j['goal'] ?? '') as String,
        abilities: _strList(j['abilities']),
        resources: _strList(j['resources']),
        knowledge: _strList(j['knowledge']),
        openThreads: _strList(j['openThreads'] ?? j['open_threads']),
      );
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

/// 某章的追踪记录（由 AI 返回 JSON 导入）
class ChapterTrack {
  String summary;
  String hook;
  List<String> events;
  List<TrackedCharacter> characters;

  /// 下一章必须兑现 / 推进的承诺
  List<String> nextCommitments;

  /// 本章留下的连续性风险 / 待核对点
  List<String> continuityRisks;

  /// 本章故事时间（如「极寒第3天 夜」）
  String storyTime;

  ChapterTrack({
    this.summary = '',
    this.hook = '',
    List<String>? events,
    List<TrackedCharacter>? characters,
    List<String>? nextCommitments,
    List<String>? continuityRisks,
    this.storyTime = '',
  })  : events = events ?? [],
        characters = characters ?? [],
        nextCommitments = nextCommitments ?? [],
        continuityRisks = continuityRisks ?? [];

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'hook': hook,
        'events': events,
        'characters': characters.map((e) => e.toJson()).toList(),
        'nextCommitments': nextCommitments,
        'continuityRisks': continuityRisks,
        'storyTime': storyTime,
      };

  factory ChapterTrack.fromJson(Map<String, dynamic> j) => ChapterTrack(
        summary: (j['summary'] ?? '') as String,
        hook: (j['hook'] ?? '') as String,
        events: _strList(j['events']),
        characters: ((j['characters'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => TrackedCharacter.fromJson(e.cast<String, dynamic>()))
            .toList(),
        nextCommitments: _strList(j['nextCommitments'] ?? j['next_commitments']),
        continuityRisks: _strList(j['continuityRisks'] ?? j['continuity_risks']),
        storyTime: (j['storyTime'] ?? j['story_time'] ?? '') as String,
      );
}

/// 全书伏笔条目
class ForeshadowTrack {
  String id;
  String title;
  String status; // planted | resolved
  String note;
  String plantedChapterId;
  String resolvedChapterId;

  /// 重要度：高 / 中 / 低
  String importance;

  /// 计划在第几章回收（可空）
  int? plannedChapter;

  ForeshadowTrack({
    required this.id,
    required this.title,
    this.status = 'planted',
    this.note = '',
    this.plantedChapterId = '',
    this.resolvedChapterId = '',
    this.importance = '中',
    this.plannedChapter,
  });

  bool get resolved => status == 'resolved';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'status': status,
        'note': note,
        'plantedChapterId': plantedChapterId,
        'resolvedChapterId': resolvedChapterId,
        'importance': importance,
        'plannedChapter': plannedChapter,
      };

  factory ForeshadowTrack.fromJson(Map<String, dynamic> j) => ForeshadowTrack(
        id: (j['id'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        status: (j['status'] ?? 'planted') as String,
        note: (j['note'] ?? '') as String,
        plantedChapterId: (j['plantedChapterId'] ?? '') as String,
        resolvedChapterId: (j['resolvedChapterId'] ?? '') as String,
        importance: (j['importance'] ?? '中') as String,
        plannedChapter: (j['plannedChapter'] as num?)?.toInt(),
      );
}

/// 双时间线条目：作者知道的真相 vs 读者当前已知。
class TimelineEvent {
  String id;
  String chapterId;
  String storyTime;
  String authorTruth;
  String readerKnown;

  TimelineEvent({
    required this.id,
    this.chapterId = '',
    this.storyTime = '',
    this.authorTruth = '',
    this.readerKnown = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'chapterId': chapterId,
        'storyTime': storyTime,
        'authorTruth': authorTruth,
        'readerKnown': readerKnown,
      };

  factory TimelineEvent.fromJson(Map<String, dynamic> j) => TimelineEvent(
        id: (j['id'] ?? '') as String,
        chapterId: (j['chapterId'] ?? '') as String,
        storyTime: (j['storyTime'] ?? '') as String,
        authorTruth: (j['authorTruth'] ?? j['author_truth'] ?? '') as String,
        readerKnown: (j['readerKnown'] ?? j['reader_known'] ?? '') as String,
      );
}

/// 审稿意见的一条问题。
class ReviewIssue {
  String level; // 高 / 中 / 低
  String type;
  String detail;

  ReviewIssue({this.level = '中', this.type = '', this.detail = ''});

  Map<String, dynamic> toJson() => {'level': level, 'type': type, 'detail': detail};

  factory ReviewIssue.fromJson(Map<String, dynamic> j) => ReviewIssue(
        level: (j['level'] ?? '中') as String,
        type: (j['type'] ?? '') as String,
        detail: (j['detail'] ?? '') as String,
      );
}

/// 某章最近一次审稿/去 AI 味改写的结果。
class ReviewRecord {
  String overall;
  List<ReviewIssue> issues;
  String changeSummary;
  String updatedAt;

  ReviewRecord({
    this.overall = '',
    List<ReviewIssue>? issues,
    this.changeSummary = '',
    this.updatedAt = '',
  }) : issues = issues ?? [];

  Map<String, dynamic> toJson() => {
        'overall': overall,
        'issues': issues.map((e) => e.toJson()).toList(),
        'changeSummary': changeSummary,
        'updatedAt': updatedAt,
      };

  factory ReviewRecord.fromJson(Map<String, dynamic> j) => ReviewRecord(
        overall: (j['overall'] ?? '') as String,
        issues: ((j['issues'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => ReviewIssue.fromJson(e.cast<String, dynamic>()))
            .toList(),
        changeSummary: (j['changeSummary'] ?? j['change_summary'] ?? '') as String,
        updatedAt: (j['updatedAt'] ?? '') as String,
      );
}

/// 拆文分析报告（由 AI 返回的拆文 JSON 导入，供本书/下本书借鉴）。
class DeconstructReport {
  String id;
  String title;
  String sourceTitle;
  String kind; // 长篇 / 短篇
  String oneLine;
  List<String> sellingPoints;
  String opening;
  List<String> structure;
  List<String> characters;
  List<String> highlights;
  List<String> techniques;
  List<String> lessons;
  String createdAt;

  DeconstructReport({
    required this.id,
    required this.title,
    this.sourceTitle = '',
    this.kind = '长篇',
    this.oneLine = '',
    List<String>? sellingPoints,
    this.opening = '',
    List<String>? structure,
    List<String>? characters,
    List<String>? highlights,
    List<String>? techniques,
    List<String>? lessons,
    this.createdAt = '',
  })  : sellingPoints = sellingPoints ?? [],
        structure = structure ?? [],
        characters = characters ?? [],
        highlights = highlights ?? [],
        techniques = techniques ?? [],
        lessons = lessons ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'sourceTitle': sourceTitle,
        'kind': kind,
        'oneLine': oneLine,
        'sellingPoints': sellingPoints,
        'opening': opening,
        'structure': structure,
        'characters': characters,
        'highlights': highlights,
        'techniques': techniques,
        'lessons': lessons,
        'createdAt': createdAt,
      };

  factory DeconstructReport.fromJson(Map<String, dynamic> j) => DeconstructReport(
        id: (j['id'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        sourceTitle: (j['sourceTitle'] ?? '') as String,
        kind: (j['kind'] ?? '长篇') as String,
        oneLine: (j['oneLine'] ?? '') as String,
        sellingPoints: _strList(j['sellingPoints']),
        opening: (j['opening'] ?? '') as String,
        structure: _strList(j['structure']),
        characters: _strList(j['characters']),
        highlights: _strList(j['highlights']),
        techniques: _strList(j['techniques']),
        lessons: _strList(j['lessons']),
        createdAt: (j['createdAt'] ?? '') as String,
      );
}

/// 默认的【本章】写作要求（可在提示词配置里改）
const String kDefaultChapterRequirement =
    '竖屏短段，1~2 句一段，动作/对话/反应分开起段；章末留强钩。';

/// 默认的【文风与硬约束】（可在提示词配置里改）
const String kDefaultStyleRules = '- 开篇 300 字内接上章钩子或直接进冲突；全章至少一个小转折或小爽点；章末停在动作或悬念上，不写总结收尾。\n'
    '- 竖屏短段：每段 1~2 句，对话与动作交替；少写大段说明和背景科普。\n'
    '- 去 AI 味：禁用“空气仿佛凝固 / 嘴角勾起一抹 / 瞳孔骤缩 / 微微一怔 / 不由自主 / 一丝不易察觉 / 声音不大却不容置疑”等套话；不写排比总结句，不替读者解释情绪。\n'
    '- 人物：每人的说话口风、动作和算计要贴各自性格与当下利益，不能所有人一个腔调。\n'
    '- 硬约束：正文里绝不出现“本章、细纲、大纲、前文、伏笔、读者、剧情、设定”等写作术语或作者旁白；不要括号注释。\n'
    '- 标点：中文全角标点，对话用中文双引号；不连用多个感叹号或问号。';

/// 提示词配置（每本书独立，都可改）：
/// 单章目标字数、本章写作要求、文风与硬约束、流派要点（启用 / 自动或手动）。
class PromptConfig {
  int chapterWords;

  /// 【本章】里「目标字数」后面那句写作要求
  String chapterRequirement;

  /// 【文风与硬约束】整段（不含标题；每行一条）
  String styleRules;

  /// 是否注入【流派要点】
  bool genreEnabled;

  /// 手动指定的流派名 / 要点；为空则按书的分类/标签自动匹配
  String genreName;
  String genreGuidance;

  PromptConfig({
    this.chapterWords = 2200,
    this.chapterRequirement = kDefaultChapterRequirement,
    this.styleRules = kDefaultStyleRules,
    this.genreEnabled = true,
    this.genreName = '',
    this.genreGuidance = '',
  });

  Map<String, dynamic> toJson() => {
        'chapterWords': chapterWords,
        'chapterRequirement': chapterRequirement,
        'styleRules': styleRules,
        'genreEnabled': genreEnabled,
        'genreName': genreName,
        'genreGuidance': genreGuidance,
      };

  factory PromptConfig.fromJson(Map<String, dynamic> j) {
    final w = (j['chapterWords'] as num?)?.toInt() ?? 2200;
    return PromptConfig(
      chapterWords: w <= 0 ? 2200 : w,
      chapterRequirement: j.containsKey('chapterRequirement')
          ? (j['chapterRequirement'] ?? '') as String
          : kDefaultChapterRequirement,
      styleRules: j.containsKey('styleRules')
          ? (j['styleRules'] ?? '') as String
          : kDefaultStyleRules,
      genreEnabled: j['genreEnabled'] != false,
      genreName: (j['genreName'] ?? '') as String,
      genreGuidance: (j['genreGuidance'] ?? '') as String,
    );
  }
}

class BookExtras {
  List<CharacterCard> characters;
  List<WorldEntry> world;
  List<OutlineItem> outline;
  List<InspirationNote> notes;

  /// AI 助写：按章节保存的勾选项与多条描写
  Map<String, AiPromptData> aiPrompts;

  /// AI 协作导回：逐章追踪记录与全书伏笔
  Map<String, ChapterTrack> tracks;
  List<ForeshadowTrack> foreshadows;

  /// 双时间线（作者真相 vs 读者已知）
  List<TimelineEvent> timeline;

  /// 每章最近一次审稿/改写记录
  Map<String, ReviewRecord> reviews;

  /// 拆文分析报告（AI 返回 JSON 导入）
  List<DeconstructReport> deconstructions;

  /// 提示词配置：单章字数、本章要求、文风与硬约束、流派要点
  PromptConfig promptConfig;

  /// 作者习惯 / 本书文风要求（视角、口吻、禁忌、口癖等，自由文本）
  String styleNote;

  /// 人物 / 设定的自定义分组名单（文件夹名）；条目自身用 group 字段归组
  List<String> characterGroups;
  List<String> worldGroups;

  /// 旧版本只有一个纯文本字段，保留它做一次性迁移，不再写入。
  String inspiration;

  BookExtras({
    List<CharacterCard>? characters,
    List<WorldEntry>? world,
    List<OutlineItem>? outline,
    List<InspirationNote>? notes,
    this.inspiration = '',
    Map<String, AiPromptData>? aiPrompts,
    Map<String, ChapterTrack>? tracks,
    List<ForeshadowTrack>? foreshadows,
    List<TimelineEvent>? timeline,
    Map<String, ReviewRecord>? reviews,
    List<DeconstructReport>? deconstructions,
    PromptConfig? promptConfig,
    this.styleNote = '',
    List<String>? characterGroups,
    List<String>? worldGroups,
  })  : aiPrompts = aiPrompts ?? {},
        tracks = tracks ?? {},
        foreshadows = foreshadows ?? [],
        timeline = timeline ?? [],
        reviews = reviews ?? {},
        deconstructions = deconstructions ?? [],
        promptConfig = promptConfig ?? PromptConfig(),
        characters = characters ?? [],
        world = world ?? [],
        outline = outline ?? [],
        notes = notes ?? [],
        characterGroups = characterGroups ?? [],
        worldGroups = worldGroups ?? [];

  Map<String, dynamic> toJson() => {
        'characters': characters.map((e) => e.toJson()).toList(),
        'world': world.map((e) => e.toJson()).toList(),
        'outline': outline.map((e) => e.toJson()).toList(),
        'notes': notes.map((e) => e.toJson()).toList(),
        'inspiration': inspiration,
        'aiPrompts': aiPrompts.map((k, v) => MapEntry(k, v.toJson())),
        'tracks': tracks.map((k, v) => MapEntry(k, v.toJson())),
        'foreshadows': foreshadows.map((e) => e.toJson()).toList(),
        'timeline': timeline.map((e) => e.toJson()).toList(),
        'reviews': reviews.map((k, v) => MapEntry(k, v.toJson())),
        'deconstructions': deconstructions.map((e) => e.toJson()).toList(),
        'promptConfig': promptConfig.toJson(),
        'styleNote': styleNote,
        'characterGroups': characterGroups,
        'worldGroups': worldGroups,
      };

  factory BookExtras.fromJson(Map<String, dynamic> j) => BookExtras(
        characters: ((j['characters'] as List?) ?? const [])
            .map((e) => CharacterCard.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        world: ((j['world'] as List?) ?? const [])
            .map((e) => WorldEntry.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        outline: ((j['outline'] as List?) ?? const [])
            .map((e) => OutlineItem.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        notes: _notesFrom(j),
        inspiration: (j['inspiration'] ?? '') as String,
        aiPrompts: ((j['aiPrompts'] as Map?) ?? const {})
            .map((k, v) => MapEntry(
                  '$k',
                  AiPromptData.fromJson((v as Map).cast<String, dynamic>()),
                )),
        tracks: ((j['tracks'] as Map?) ?? const {}).map((k, v) => MapEntry(
              '$k',
              ChapterTrack.fromJson((v as Map).cast<String, dynamic>()),
            )),
        foreshadows: ((j['foreshadows'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => ForeshadowTrack.fromJson(e.cast<String, dynamic>()))
            .toList(),
        timeline: ((j['timeline'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => TimelineEvent.fromJson(e.cast<String, dynamic>()))
            .toList(),
        reviews: ((j['reviews'] as Map?) ?? const {}).map((k, v) => MapEntry(
              '$k',
              ReviewRecord.fromJson((v as Map).cast<String, dynamic>()),
            )),
        deconstructions: ((j['deconstructions'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => DeconstructReport.fromJson(e.cast<String, dynamic>()))
            .toList(),
        promptConfig: j['promptConfig'] is Map
            ? PromptConfig.fromJson((j['promptConfig'] as Map).cast<String, dynamic>())
            : PromptConfig(),
        styleNote: (j['styleNote'] ?? '') as String,
        characterGroups: ((j['characterGroups'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        worldGroups: ((j['worldGroups'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
      );

  /// 旧数据只有 inspiration 字段：读的时候转成一条随笔，
  /// 但只在确实没有 notes 时转，避免每次加载都多出一条。
  static List<InspirationNote> _notesFrom(Map<String, dynamic> j) {
    final raw = (j['notes'] as List?) ?? const [];
    if (raw.isNotEmpty) {
      return raw
          .map((e) => InspirationNote.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    }
    final legacy = (j['inspiration'] ?? '') as String;
    if (legacy.trim().isEmpty) return [];
    return [
      InspirationNote(
        id: 'legacy-note',
        text: legacy,
        tags: const ['旧版随笔'],
      ),
    ];
  }
}

/// ---------------- 统计 ----------------

class StatsData {
  /// yyyy-MM-dd -> 当日新增字数
  Map<String, int> daily;
  int dailyGoal;
  /// yyyy-MM-dd -> 当日写作秒数
  Map<String, int> minutes;

  StatsData({Map<String, int>? daily, this.dailyGoal = 3000, Map<String, int>? minutes})
      : daily = daily ?? {},
        minutes = minutes ?? {};

  Map<String, dynamic> toJson() => {'daily': daily, 'dailyGoal': dailyGoal, 'minutes': minutes};

  factory StatsData.fromJson(Map<String, dynamic> j) => StatsData(
        daily: ((j['daily'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt())),
        dailyGoal: (j['dailyGoal'] as num?)?.toInt() ?? 3000,
        minutes: ((j['minutes'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt())),
      );

  int get totalWords => daily.values.fold(0, (a, b) => a + b);

  int wordsOn(DateTime d) => daily[dateKey(d)] ?? 0;

  /// 连续写作天数（今天没写则从昨天往前算）
  int get streak {
    var cursor = DateTime.now();
    if (wordsOn(cursor) == 0) cursor = cursor.subtract(const Duration(days: 1));
    var n = 0;
    while (wordsOn(cursor) > 0) {
      n++;
      cursor = cursor.subtract(const Duration(days: 1));
      if (n > 4000) break;
    }
    return n;
  }

  void addWords(DateTime day, int delta) {
    final k = dateKey(day);
    daily[k] = math.max(0, (daily[k] ?? 0) + delta);
  }

  void addSeconds(DateTime day, int seconds) {
    final k = dateKey(day);
    minutes[k] = (minutes[k] ?? 0) + seconds;
  }
}

String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// ---------------- 偏好设置 ----------------

/// 编辑器底部工具栏里的快捷名称。
///
/// 老版本偏好里这一项是纯字符串列表，读取时要能平滑升级。
class QuickName {
  final String name;
  final String note;

  const QuickName({required this.name, this.note = ''});

  Map<String, dynamic> toJson() => {'name': name, 'note': note};

  factory QuickName.fromJson(dynamic raw) {
    if (raw is QuickName) return raw;
    if (raw is String) return QuickName(name: raw);
    if (raw is Map) {
      return QuickName(
        name: '${raw['name'] ?? ''}',
        note: '${raw['note'] ?? ''}',
      );
    }
    return QuickName(name: '$raw');
  }
}

class EditorPrefs {
  /// paper | white | green | dark
  String theme;
  double fontSize;
  double lineHeight;
  double paragraphSpacing;
  bool autoIndent;

  /// 打开章节时跳到正文末尾（上次写作的地方）
  bool jumpToLastPosition;
  bool focusLine;
  bool showStats;
  bool countPunctuation;
  String fontFamily;
  double contentWidth;

  /// 关联章节选择器里每组显示多少章
  int chapterGroupSize;

  /// 每章历史版本最多保留多少份（1~9999）
  int historyMaxVersions;

  /// 段与段之间自动空一行
  bool blankLineBetweenParagraphs;

  /// 键入 “（ 《 时自动补另一半
  bool autoPairPunctuation;

  /// 中文与数字/英文之间自动加空格
  bool spaceBetweenCnEn;

  /// 编辑区背景网格线
  bool gridLines;

  /// 打字特效（光标处粒子）
  bool typingEffect;

  /// 正文里自动标记人物卡姓名
  bool autoMarkCards;

  /// 敏感词处理方式：highlight / mask / split
  String sensitiveMode;

  /// 用户导入的字体：name / path / family
  List<Map<String, String>> importedFonts;

  /// 插入分割线的样式，可自定义
  String dividerStyle;

  /// 对齐：left / center / right
  String textAlign;

  /// 编辑区背景图路径（空则用底色）
  String editorBgPath;

  /// 快捷名称（编辑器里一点就插入，带备注）
  List<QuickName> quickNames;

  /// 可选的 AI 接口（OpenAI 兼容）：留空则只用手动复制粘贴的离线协作
  String aiBaseUrl;
  String aiApiKey;
  String aiModel;

  EditorPrefs({
    this.theme = 'paper',
    this.fontSize = 18,
    this.lineHeight = 1.9,
    this.paragraphSpacing = 0.6,
    this.autoIndent = true,
    this.jumpToLastPosition = true,
    this.focusLine = false,
    this.showStats = true,
    this.countPunctuation = true,
    this.fontFamily = 'PuHuiTi',
    this.contentWidth = 760,
    this.chapterGroupSize = 50,
    this.historyMaxVersions = 30,
    this.blankLineBetweenParagraphs = false,
    this.autoPairPunctuation = false,
    this.spaceBetweenCnEn = false,
    this.gridLines = false,
    this.typingEffect = false,
    this.autoMarkCards = true,
    this.sensitiveMode = 'highlight',
    List<Map<String, String>>? importedFonts,
    this.dividerStyle = '＊　＊　＊',
    this.textAlign = 'left',
    this.editorBgPath = '',
    List<QuickName>? quickNames,
    this.aiBaseUrl = '',
    this.aiApiKey = '',
    this.aiModel = '',
  })  : quickNames = quickNames ?? const [QuickName(name: '江云')],
        importedFonts = importedFonts ?? [];

  Map<String, dynamic> toJson() => {
        'theme': theme,
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'paragraphSpacing': paragraphSpacing,
        'autoIndent': autoIndent,
        'jumpToLastPosition': jumpToLastPosition,
        'focusLine': focusLine,
        'showStats': showStats,
        'countPunctuation': countPunctuation,
        'fontFamily': fontFamily,
        'contentWidth': contentWidth,
        'chapterGroupSize': chapterGroupSize,
        'historyMaxVersions': historyMaxVersions,
        'blankLineBetweenParagraphs': blankLineBetweenParagraphs,
        'autoPairPunctuation': autoPairPunctuation,
        'spaceBetweenCnEn': spaceBetweenCnEn,
        'gridLines': gridLines,
        'typingEffect': typingEffect,
        'autoMarkCards': autoMarkCards,
        'sensitiveMode': sensitiveMode,
        'importedFonts': importedFonts,
        'dividerStyle': dividerStyle,
        'textAlign': textAlign,
        'editorBgPath': editorBgPath,
        'quickNames': quickNames,
        'aiBaseUrl': aiBaseUrl,
        'aiApiKey': aiApiKey,
        'aiModel': aiModel,
      };

  factory EditorPrefs.fromJson(Map<String, dynamic> j) => EditorPrefs(
        theme: (j['theme'] ?? 'paper') as String,
        fontSize: (j['fontSize'] as num?)?.toDouble() ?? 18,
        lineHeight: (j['lineHeight'] as num?)?.toDouble() ?? 1.9,
        paragraphSpacing: (j['paragraphSpacing'] as num?)?.toDouble() ?? 0.6,
        autoIndent: j['autoIndent'] != false,
        jumpToLastPosition: j['jumpToLastPosition'] != false,
        focusLine: j['focusLine'] == true,
        showStats: j['showStats'] != false,
        countPunctuation: j['countPunctuation'] != false,
        fontFamily: (j['fontFamily'] ?? 'PuHuiTi') as String,
        contentWidth: (j['contentWidth'] as num?)?.toDouble() ?? 760,
        chapterGroupSize: (j['chapterGroupSize'] as num?)?.toInt() ?? 50,
        historyMaxVersions: (j['historyMaxVersions'] as num?)?.toInt() ?? 30,
        blankLineBetweenParagraphs: j['blankLineBetweenParagraphs'] == true,
        autoPairPunctuation: j['autoPairPunctuation'] == true,
        spaceBetweenCnEn: j['spaceBetweenCnEn'] == true,
        gridLines: j['gridLines'] == true,
        typingEffect: j['typingEffect'] == true,
        autoMarkCards: j['autoMarkCards'] != false,
        sensitiveMode: (j['sensitiveMode'] ?? 'highlight') as String,
        importedFonts: ((j['importedFonts'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry('$k', '$v')))
            .toList(),
        dividerStyle: (j['dividerStyle'] ?? '＊　＊　＊') as String,
        textAlign: (j['textAlign'] ?? 'left') as String,
        editorBgPath: (j['editorBgPath'] ?? '') as String,
        quickNames: ((j['quickNames'] as List?) ?? const ['江云'])
            .map(QuickName.fromJson)
            .toList(),
        aiBaseUrl: (j['aiBaseUrl'] ?? '') as String,
        aiApiKey: (j['aiApiKey'] ?? '') as String,
        aiModel: (j['aiModel'] ?? '') as String,
      );
}

class SyncConfig {
  bool enabled;
  String url;
  String user;
  String token;
  /// ISO 时间：最近一次成功上传 / 下载
  String lastSyncAt;

  /// ISO 时间：本机最近一次成功上传。用于判断「本机在同步之后又改过」。
  String lastPushAt;

  /// 远端快照的生成时间与摘要（缓存自 meta，断网时也能展示）
  String remoteAt;
  int remoteWords;
  int remoteBooks;

  String lastResult;
  bool autoSync;
  String deviceId;

  /// true = 局域网直连模式（只需 url，不需要账号密码）
  bool lanMode;

  SyncConfig({
    this.enabled = false,
    this.url = '',
    this.user = '',
    this.token = '',
    this.lastSyncAt = '',
    this.lastPushAt = '',
    this.remoteAt = '',
    this.remoteWords = 0,
    this.remoteBooks = 0,
    this.lastResult = '',
    this.autoSync = true,
    this.deviceId = '',
    this.lanMode = false,
  });

  /// 地址、账号、密码是否齐全。只做格式判断，不联网。
  bool get configured => lanMode
      ? url.trim().isNotEmpty
      : (url.trim().isNotEmpty && user.trim().isNotEmpty && token.trim().isNotEmpty);

  String get host {
    final uri = Uri.tryParse(url.trim());
    return uri != null && uri.host.isNotEmpty ? uri.host : '未配置';
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'url': url,
        'user': user,
        'token': token,
        'lastSyncAt': lastSyncAt,
        'lastPushAt': lastPushAt,
        'remoteAt': remoteAt,
        'remoteWords': remoteWords,
        'remoteBooks': remoteBooks,
        'lastResult': lastResult,
        'autoSync': autoSync,
        'deviceId': deviceId,
        'lanMode': lanMode,
      };

  factory SyncConfig.fromJson(Map<String, dynamic> j) => SyncConfig(
        enabled: j['enabled'] == true,
        url: (j['url'] ?? '') as String,
        user: (j['user'] ?? '') as String,
        token: (j['token'] ?? '') as String,
        lastSyncAt: (j['lastSyncAt'] ?? '') as String,
        lastPushAt: (j['lastPushAt'] ?? '') as String,
        remoteAt: (j['remoteAt'] ?? '') as String,
        remoteWords: (j['remoteWords'] as num?)?.toInt() ?? 0,
        remoteBooks: (j['remoteBooks'] as num?)?.toInt() ?? 0,
        lastResult: (j['lastResult'] ?? '') as String,
        autoSync: j['autoSync'] != false,
        deviceId: (j['deviceId'] ?? '') as String,
        lanMode: j['lanMode'] == true,
      );
}
