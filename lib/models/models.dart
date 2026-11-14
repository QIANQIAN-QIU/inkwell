import 'dart:math' as math;

/// ---------------- 书稿结构 ----------------

class ChapterMeta {
  String id;
  String title;
  int words;
  /// draft | done
  String status;
  DateTime updatedAt;
  bool starred;

  ChapterMeta({
    required this.id,
    required this.title,
    this.words = 0,
    this.status = 'draft',
    DateTime? updatedAt,
    this.starred = false,
  }) : updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'words': words,
        'status': status,
        'updatedAt': updatedAt.toIso8601String(),
        'starred': starred,
      };

  factory ChapterMeta.fromJson(Map<String, dynamic> j) => ChapterMeta(
        id: j['id'] as String,
        title: (j['title'] ?? '未命名') as String,
        words: (j['words'] as num?)?.toInt() ?? 0,
        status: (j['status'] ?? 'draft') as String,
        updatedAt: DateTime.tryParse((j['updatedAt'] ?? '') as String) ?? DateTime.now(),
        starred: j['starred'] == true,
      );

  ChapterMeta copyWith({String? title, int? words, String? status, DateTime? updatedAt, bool? starred}) =>
      ChapterMeta(
        id: id,
        title: title ?? this.title,
        words: words ?? this.words,
        status: status ?? this.status,
        updatedAt: updatedAt ?? this.updatedAt,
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
  /// 标志：口头禅、习惯动作、随身物件
  String mark;
  String notes;

  CharacterCard({
    required this.id,
    required this.name,
    this.role = '配角',
    this.gender = '',
    this.age = '',
    this.appearance = '',
    this.personality = '',
    this.background = '',
    this.relations = '',
    this.specialty = '',
    this.mark = '',
    this.notes = '',
  });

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
        'mark': mark,
        'notes': notes,
      };

  factory CharacterCard.fromJson(Map<String, dynamic> j) => CharacterCard(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        role: (j['role'] ?? '配角') as String,
        gender: (j['gender'] ?? '') as String,
        age: (j['age'] ?? '') as String,
        appearance: (j['appearance'] ?? '') as String,
        personality: (j['personality'] ?? '') as String,
        background: (j['background'] ?? '') as String,
        relations: (j['relations'] ?? '') as String,
        specialty: (j['specialty'] ?? '') as String,
        mark: (j['mark'] ?? '') as String,
        notes: (j['notes'] ?? '') as String,
      );
}

class WorldEntry {
  String id;
  String category; // 地点 / 势力 / 物品 / 功法 / 设定
  String title;
  String content;

  WorldEntry({required this.id, this.category = '设定', required this.title, this.content = ''});

  Map<String, dynamic> toJson() => {'id': id, 'category': category, 'title': title, 'content': content};

  factory WorldEntry.fromJson(Map<String, dynamic> j) => WorldEntry(
        id: j['id'] as String,
        category: (j['category'] ?? '设定') as String,
        title: (j['title'] ?? '') as String,
        content: (j['content'] ?? '') as String,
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

  OutlineItem({
    required this.id,
    required this.title,
    this.content = '',
    this.category = 'plot',
    this.parentId,
    this.chapterId,
    this.done = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'category': category,
        'parentId': parentId,
        'chapterId': chapterId,
        'done': done,
      };

  factory OutlineItem.fromJson(Map<String, dynamic> j) => OutlineItem(
        id: j['id'] as String,
        title: (j['title'] ?? '') as String,
        content: (j['content'] ?? '') as String,
        category: (j['category'] ?? 'plot') as String,
        parentId: j['parentId'] as String?,
        chapterId: j['chapterId'] as String?,
        done: j['done'] == true,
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

class BookExtras {
  List<CharacterCard> characters;
  List<WorldEntry> world;
  List<OutlineItem> outline;
  List<InspirationNote> notes;

  /// 旧版本只有一个纯文本字段，保留它做一次性迁移，不再写入。
  String inspiration;

  BookExtras({
    List<CharacterCard>? characters,
    List<WorldEntry>? world,
    List<OutlineItem>? outline,
    List<InspirationNote>? notes,
    this.inspiration = '',
  })  : characters = characters ?? [],
        world = world ?? [],
        outline = outline ?? [],
        notes = notes ?? [];

  Map<String, dynamic> toJson() => {
        'characters': characters.map((e) => e.toJson()).toList(),
        'world': world.map((e) => e.toJson()).toList(),
        'outline': outline.map((e) => e.toJson()).toList(),
        'notes': notes.map((e) => e.toJson()).toList(),
        'inspiration': inspiration,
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

class EditorPrefs {
  /// paper | white | green | dark
  String theme;
  double fontSize;
  double lineHeight;
  double paragraphSpacing;
  bool autoIndent;
  bool typewriter;
  bool focusLine;
  bool showStats;
  bool countPunctuation;
  String fontFamily;
  double contentWidth;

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

  /// 快捷名称（编辑器里一点就插入）
  List<String> quickNames;

  EditorPrefs({
    this.theme = 'paper',
    this.fontSize = 18,
    this.lineHeight = 1.9,
    this.paragraphSpacing = 0.6,
    this.autoIndent = true,
    this.typewriter = false,
    this.focusLine = false,
    this.showStats = true,
    this.countPunctuation = true,
    this.fontFamily = 'PuHuiTi',
    this.contentWidth = 760,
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
    List<String>? quickNames,
  })  : quickNames = quickNames ?? ['江云'],
        importedFonts = importedFonts ?? [];

  Map<String, dynamic> toJson() => {
        'theme': theme,
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'paragraphSpacing': paragraphSpacing,
        'autoIndent': autoIndent,
        'typewriter': typewriter,
        'focusLine': focusLine,
        'showStats': showStats,
        'countPunctuation': countPunctuation,
        'fontFamily': fontFamily,
        'contentWidth': contentWidth,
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
      };

  factory EditorPrefs.fromJson(Map<String, dynamic> j) => EditorPrefs(
        theme: (j['theme'] ?? 'paper') as String,
        fontSize: (j['fontSize'] as num?)?.toDouble() ?? 18,
        lineHeight: (j['lineHeight'] as num?)?.toDouble() ?? 1.9,
        paragraphSpacing: (j['paragraphSpacing'] as num?)?.toDouble() ?? 0.6,
        autoIndent: j['autoIndent'] != false,
        typewriter: j['typewriter'] == true,
        focusLine: j['focusLine'] == true,
        showStats: j['showStats'] != false,
        countPunctuation: j['countPunctuation'] != false,
        fontFamily: (j['fontFamily'] ?? 'PuHuiTi') as String,
        contentWidth: (j['contentWidth'] as num?)?.toDouble() ?? 760,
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
        quickNames: ((j['quickNames'] as List?) ?? const ['江云']).map((e) => '$e').toList(),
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
  });

  /// 地址、账号、密码是否齐全。只做格式判断，不联网。
  bool get configured =>
      url.trim().isNotEmpty && user.trim().isNotEmpty && token.trim().isNotEmpty;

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
      );
}
