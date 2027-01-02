import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/core/theme.dart';
import 'package:inkwell/core/chapter_binding.dart';
import 'package:inkwell/core/wordcount.dart';
import 'package:inkwell/core/ai_bridge.dart';
import 'package:inkwell/core/ai_card_gen.dart';
import 'package:inkwell/core/ai_revision.dart';
import 'package:inkwell/data/lan_sync.dart';
import 'package:inkwell/ui/card_folder_page.dart';
import 'package:inkwell/core/ai_tools_bridge.dart';
import 'package:inkwell/core/ai_client.dart';
import 'package:inkwell/core/genre_packs.dart';
import 'package:inkwell/core/quality_check.dart';
import 'package:inkwell/core/section_import.dart';
import 'package:inkwell/core/workflow.dart';
import 'package:inkwell/core/zip.dart';
import 'package:inkwell/data/repository.dart';
import 'package:inkwell/data/sync_service.dart';
import 'package:inkwell/models/models.dart';

void main() {
  SyncMeta meta({int books = 1, int words = 1000}) => SyncMeta(
        deviceId: 'dev',
        deviceName: 'test',
        at: DateTime.now(),
        books: books,
        words: words,
      );

  group('字数统计', () {
    test('纯中文逐字计', () {
      expect(TextCounter.count('你好世界'), 4);
      // 全角空格不计入，汉字 6 个
      expect(TextCounter.count('　全角空格不算　'), 6);
      // 反向用例：全角空格若被算成字，结果会变成 8
      expect(TextCounter.count('　全角空格不算　'), isNot(8));
    });

    test('英文按词计', () {
      expect(TextCounter.count('hello world'), 2);
      expect(TextCounter.count("it's a test"), 3);
      // 反向用例：字母数字混合仍算一个词
      expect(TextCounter.count('abc123'), 1);
    });

    test('标点可开关', () {
      const s = '你好，world！';
      expect(TextCounter.count(s), 5);
      expect(TextCounter.count(s, countPunctuation: false), 3);
      // 反向用例：关掉标点后不应把中文也算掉
      expect(TextCounter.count('你好世界', countPunctuation: false), 4);
    });

    test('空文本与纯空白', () {
      expect(TextCounter.count(''), 0);
      expect(TextCounter.count('   \n\t  '), 0);
      // 反向用例：只有一个标点也应算 1
      expect(TextCounter.count('。'), 1);
    });

    test('段落与行数', () {
      expect(TextCounter.paragraphs('一段\n\n二段\n'), 2);
      expect(TextCounter.paragraphs('   '), 0);
      expect(TextCounter.lines('a\nb\nc'), 3);
    });

    test('数字格式化', () {
      expect(groupDigits(1234567), '1,234,567');
      expect(shortNumber(9999), '9999');
      expect(shortNumber(12345), '1.2 万');
      expect(shortNumber(1234567), '123 万');
    });
  });

  group('ZIP 打包与还原', () {
    test('往返一致（含中文名与二进制）', () {
      final rand = Random(7);
      final entries = <String, List<int>>{
        'library.json': utf8.encode('{"books":[]}'),
        'books/风格测试/chapters/a.txt': utf8.encode('第一章　风起\n　　他抬头看了看天。'),
        'bin/random.bin': List.generate(4096, (_) => rand.nextInt(256)),
        'empty.txt': <int>[],
      };
      final packed = ZipUtil.pack(entries);
      expect(packed.length, greaterThan(0));

      final restored = ZipUtil.unpack(packed);
      expect(restored.keys.toSet(), entries.keys.toSet());
      for (final k in entries.keys) {
        expect(restored[k], equals(entries[k]), reason: '内容应逐字节一致：$k');
      }
    });

    test('大文本可压缩且不丢内容', () {
      final text = List.generate(2000, (i) => '第$i段：这是一段用来测试压缩的重复文本。').join('\n');
      final packed = ZipUtil.pack({'big.txt': utf8.encode(text)});
      // 高度重复的文本应明显小于原文
      expect(packed.length, lessThan(text.length));
      final back = ZipUtil.unpack(packed)['big.txt']!;
      expect(utf8.decode(back), text);
    });

    test('CRC32 与已知向量一致', () {
      // "123456789" 的标准 CRC-32 = 0xCBF43926
      expect(ZipUtil.crc32(utf8.encode('123456789')), 0xCBF43926);
    });

    test('非法数据应抛异常而不是返回空 map', () {
      expect(() => ZipUtil.unpack(Uint8List.fromList([1, 2, 3, 4])), throwsFormatException);
    });
  });

  group('数据模型序列化', () {
    test('Book 往返', () {
      final book = Book(
        id: 'b1',
        title: '测试书',
        genre: '仙侠',
        synopsis: '一句话简介',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章', words: 1234, status: 'done'),
          ]),
        ],
      );
      final back = Book.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, dynamic>);
      expect(back.title, '测试书');
      expect(back.volumes.length, 1);
      expect(back.volumes.first.chapters.first.words, 1234);
      expect(back.words, 1234);
      expect(back.chapterCount, 1);
    });

    test('损坏/缺字段时不应崩溃', () {
      final book = Book.fromJson({'id': 'x'});
      expect(book.title, '未命名');
      expect(book.volumes, isEmpty);
      final extras = BookExtras.fromJson({});
      expect(extras.characters, isEmpty);
      final stats = StatsData.fromJson({});
      expect(stats.dailyGoal, 3000);
    });

    test('统计增量与连续天数', () {
      final s = StatsData();
      final today = DateTime.now();
      s.addWords(today, 500);
      s.addWords(today, -200);
      expect(s.wordsOn(today), 300);
      // 反向用例：扣成负数应夹到 0
      s.addWords(today, -9999);
      expect(s.wordsOn(today), 0);

      final s2 = StatsData();
      s2.addWords(today, 100);
      s2.addWords(today.subtract(const Duration(days: 1)), 100);
      s2.addWords(today.subtract(const Duration(days: 2)), 100);
      expect(s2.streak, 3);
      // 反向用例：中间断一天，连续天数只到今天
      final s3 = StatsData();
      s3.addWords(today, 100);
      s3.addWords(today.subtract(const Duration(days: 2)), 100);
      expect(s3.streak, 1);
    });

    test('偏好默认值可被覆盖', () {
      final p = EditorPrefs.fromJson({'fontSize': 22, 'autoIndent': false});
      expect(p.fontSize, 22);
      expect(p.autoIndent, false);
      expect(p.theme, 'paper');
    });

    test('打开章节跳到文末：默认开启，可关闭并往返', () {
      expect(EditorPrefs.fromJson({}).jumpToLastPosition, true);
      expect(EditorPrefs.fromJson({'jumpToLastPosition': false}).jumpToLastPosition, false);
      final json = jsonDecode(jsonEncode(
        EditorPrefs(jumpToLastPosition: false).toJson(),
      )) as Map<String, dynamic>;
      expect(json['jumpToLastPosition'], false);
      expect(EditorPrefs.fromJson(json).jumpToLastPosition, false);
    });

    test('AI 协作请求包含设定/细纲/前情/伏笔与 JSON 要求，且不含书名行', () {
      final book = Book(
        id: 'b1',
        title: '测试书名',
        synopsis: '简介一句',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章 开端'),
            ChapterMeta(id: 'c2', title: '第二章 接续'),
          ]),
        ],
      );
      final extras = BookExtras(
        characters: [
          CharacterCard(
            id: 'p1',
            name: '程野',
            chapterBinding: '1-2',
            background: '技师',
            stages: [CharacterStage(chapterBinding: '2', feature: '冷静', background: '被追')],
          ),
          CharacterCard(id: 'p2', name: '路人甲', chapterBinding: '9'),
        ],
        world: [
          WorldEntry(id: 'w1', category: '地点', title: '地库', content: '阴冷', chapterBinding: '1-2'),
          WorldEntry(id: 'w2', category: '地点', title: '远方', content: '无关', chapterBinding: '8'),
        ],
        outline: [
          OutlineItem(id: 'o1', title: '第一卷', content: '', category: 'book'),
          OutlineItem(id: 'o2', title: '第二章节点', content: '本章被抓', category: 'book', parentId: 'o1', chapterId: 'c2'),
        ],
        aiPrompts: {
          'c2': AiPromptData(sections: [
            AiSection(
              id: 's1',
              title: '小节1',
              characterIds: ['p1'],
              locationIds: ['w1'],
              scenes: ['夜里地库'],
              plots: ['被围攻'],
              details: ['只有一人信任他'],
              foreshadows: ['旧钥匙上的刻痕先不给解释'],
              body: '程野把旧钥匙攥在手心，没让人看见刻痕。',
            ),
          ]),
        },
        tracks: {
          'c1': ChapterTrack(summary: '买了房车', hook: '物业通告'),
        },
        foreshadows: [
          ForeshadowTrack(id: 'F1', title: '妹妹学校封楼', plantedChapterId: 'c1'),
          ForeshadowTrack(id: 'F2', title: '已收伏笔', status: 'resolved'),
        ],
      );
      final prompt = buildAiChapterPrompt(book, extras, 'c2');
      expect(prompt.contains('第2章 第二章 接续'), true);
      expect(prompt.contains('第二章节点'), true);
      expect(prompt.contains('程野'), true);
      expect(prompt.contains('人物1性格：冷静'), true);
      expect(prompt.contains('人物1背景：被追'), true);
      expect(prompt.contains('路人甲'), false);
      expect(prompt.contains('地库'), true);
      expect(prompt.contains('远方'), false);
      expect(prompt.contains('小节1'), true);
      expect(prompt.contains('场景描写1：夜里地库'), true);
      expect(prompt.contains('注意细节1：只有一人信任他'), true);
      expect(prompt.contains('伏笔1：旧钥匙上的刻痕先不给解释'), true);
      expect(prompt.contains('按顺序拼接成完整章节'), true);
      expect(prompt.contains('本节正文：\n程野把旧钥匙攥在手心，没让人看见刻痕。'), true);
      expect(prompt.contains('前情'), true);
      expect(prompt.contains('买了房车'), true);
      expect(prompt.contains('妹妹学校封楼'), true);
      expect(prompt.contains('已收伏笔'), false);
      expect(prompt.contains('chapter_body'), true);
      expect(prompt.contains('不要自己新编伏笔'), true);
      expect(prompt.contains('书名：测试书名'), false);
    });

    test('AI 返回 JSON 解析：兼容围栏、状态归一与缺正文报错', () {
      const raw = '```json\n'
          '{"chapter_body":"正文一段\\n第二段","summary":"概要","next_hook":"钩子",'
          '"events":["e1"],"character_states":[{"name":"程野","location":"地库","state":"受伤","goal":"出城"}],'
          '"foreshadows":[{"title":"封楼","status":"已埋","note":"n1"},{"title":"旧账","status":"已回收"}]}\n'
          '```';
      final r = parseAiReply(raw);
      expect(r.chapterBody, '正文一段\n第二段');
      expect(r.summary, '概要');
      expect(r.nextHook, '钩子');
      expect(r.events, ['e1']);
      expect(r.characters.single.name, '程野');
      expect(r.characters.single.location, '地库');
      expect(r.foreshadows.length, 2);
      expect(r.foreshadows[0].status, 'planted');
      expect(r.foreshadows[1].status, 'resolved');
      expect(() => parseAiReply('{"summary":"没有正文"}'), throwsFormatException);
      expect(() => parseAiReply('不是 json'), throwsFormatException);
    });

    test('AI 直接返回小说正文：宽松解析能写入，坏 JSON 不当正文', () {
      final text = '第一章 风雪夜\n程野推开地库的铁门，冷风灌进来。' * 3;
      final r = parseAiReplyLoose(text);
      expect(r.chapterBody, text);
      expect(r.summary, '');
      expect(r.characters, isEmpty);
      expect(r.foreshadows, isEmpty);
      expect(() => parseAiReplyLoose('   '), throwsFormatException);
      // 缺正文的 JSON 不兜底，仍报错
      expect(() => parseAiReplyLoose('{"summary":"没有正文"}'), throwsFormatException);
      // 最小 JSON 照常走标准解析
      expect(parseAiReplyLoose('{"chapter_body":"短正文"}').chapterBody, '短正文');
    });

    test('规则自检能抓出 AI 腔、工程词、复读、截断与字数问题', () {
      const bad = '空气仿佛凝固了。程野盯着那扇铁门看了很久。\n\n'
          '本章的细纲写得很清楚。程野盯着那扇铁门看了很久。\n\n'
          '他站在原地没有动';
      final issues = checkChapterBody(bad, targetWords: 2200);
      final labels = issues.map((e) => e.label).toSet();
      expect(labels.contains('字数'), true);
      expect(labels.contains('AI 腔'), true);
      expect(labels.contains('工程词泄漏'), true);
      expect(labels.contains('复读'), true);
      expect(labels.contains('疑似截断'), true);
      expect(issues.firstWhere((e) => e.label == 'AI 腔').detail.contains('空气仿佛凝固'), true);

      const good = '地库的灯灭了，程野拍了拍车门的铁皮，摸出一根烟叼着。\n\n'
          '“走不走？”赵涛在车外跺脚。\n\n'
          '程野没答，把焊枪收进工具箱，又低头看了一眼油表。';
      expect(checkChapterBody(good, targetWords: 60), isEmpty);
      expect(wordBand(2200).low, 1870);
      expect(wordBand(2200).high, 2530);
    });

    test('AI 协作请求补上文风约束、承接钩子、上一章原文与人物最近状态', () {
      final book = Book(
        id: 'b2',
        title: '测试',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章 开端'),
            ChapterMeta(id: 'c2', title: '第二章 接续'),
          ]),
        ],
      );
      final extras = BookExtras(
        tracks: {
          'c1': ChapterTrack(
            summary: '买下车',
            hook: '铁门外传来挠门声',
            events: const ['买油'],
            characters: [
              TrackedCharacter(name: '程野', location: '地库', state: '受伤', goal: '出城'),
            ],
          ),
        },
      );
      final prompt = buildAiChapterPrompt(
        book,
        extras,
        'c2',
        targetWords: 2000,
        previousBody: '车灯亮起，铁门外传来挠门声。',
      );
      expect(prompt.contains('约 2000 字'), true);
      expect(prompt.contains('上一章章末钩子「铁门外传来挠门声」'), true);
      expect(prompt.contains('【文风与硬约束】'), true);
      expect(prompt.contains('去 AI 味'), true);
      expect(prompt.contains('【上一章结尾原文'), true);
      expect(prompt.contains('车灯亮起'), true);
      expect(prompt.contains('【人物最近状态'), true);
      expect(prompt.contains('程野（位置：地库，状态：受伤，眼下目标：出城）'), true);
      expect(prompt.contains('关键事件：买油'), true);
      expect(prompt.contains('目标字数：约 2200 字'), false);
    });

    test('扩展追踪模型往返：角色/时间线/审稿/文风/细纲要素/偏好', () {
      final extras = BookExtras(
        outline: [
          OutlineItem(
            id: 'o1',
            title: '第一章',
            category: 'book',
            chapterId: 'ch1',
            coreEvent: '买下车',
            emotion: '紧',
            goal: '改车',
            openingHook: '冷水',
            payoff: '亮灯',
            endingHook: '删削',
            beats: '1. 买车',
          ),
        ],
        tracks: {
          'ch1': ChapterTrack(
            summary: 's',
            hook: 'h',
            events: ['e1'],
            characters: [
              TrackedCharacter(
                name: '程野',
                location: '地库',
                state: '冷静',
                goal: '改车',
                abilities: ['焊接'],
                resources: ['柴油'],
                knowledge: ['极寒倒计时'],
                openThreads: ['妹妹'],
              ),
            ],
            nextCommitments: ['第2章要焊完'],
            continuityRisks: ['柴油 40 升对账'],
            storyTime: '极寒前7天',
          ),
        },
        foreshadows: [
          ForeshadowTrack(id: 'F1', title: '封楼', importance: '高', plannedChapter: 12, note: 'n'),
        ],
        timeline: [
          TimelineEvent(
            id: 'T1',
            chapterId: 'ch1',
            storyTime: '极寒前7天',
            authorTruth: '灾变是筛选',
            readerKnown: '感觉学校不对',
          ),
        ],
        reviews: {
          'ch1': ReviewRecord(
            overall: '还行',
            issues: [ReviewIssue(level: '高', type: 'OOC', detail: '情绪不对')],
            changeSummary: '删了套话',
            updatedAt: '2026-12-16T10:00:00',
          ),
        },
        styleNote: '第三人称限知；短句',
      );
      final back = BookExtras.fromJson(
        jsonDecode(jsonEncode(extras.toJson())) as Map<String, dynamic>,
      );
      final tc = back.tracks['ch1']!.characters.single;
      expect(tc.abilities, ['焊接']);
      expect(tc.resources, ['柴油']);
      expect(tc.knowledge, ['极寒倒计时']);
      expect(tc.openThreads, ['妹妹']);
      expect(back.tracks['ch1']!.nextCommitments, ['第2章要焊完']);
      expect(back.tracks['ch1']!.continuityRisks, ['柴油 40 升对账']);
      expect(back.tracks['ch1']!.storyTime, '极寒前7天');
      expect(back.foreshadows.single.importance, '高');
      expect(back.foreshadows.single.plannedChapter, 12);
      expect(back.timeline.single.authorTruth, '灾变是筛选');
      expect(back.reviews['ch1']!.issues.single.detail, '情绪不对');
      expect(back.styleNote, '第三人称限知；短句');
      final o = back.outline.single;
      expect(o.coreEvent, '买下车');
      expect(o.endingHook, '删削');
      expect(o.beats, '1. 买车');
      expect(EditorPrefs.fromJson({}).aiBaseUrl, '');
      final prefs = EditorPrefs.fromJson(
        jsonDecode(jsonEncode(EditorPrefs(
          aiBaseUrl: 'http://127.0.0.1:11434/v1',
          aiApiKey: 'k',
          aiModel: 'qwen2.5',
        ).toJson())) as Map<String, dynamic>,
      );
      expect(prefs.aiModel, 'qwen2.5');
    });

    test('AI 返回扩展 JSON：角色四类清单、时间线、承诺与风险都能解析', () {
      const raw = '{"chapter_body":"正文。","summary":"s","next_hook":"h","story_time":"第三天",'
          '"events":["e"],"character_states":[{"name":"程野","state":"伤","abilities":["焊接"],"resources":"柴油、药","knowledge":["门后有人"],"open_threads":"妹妹"}],'
          '"timeline":[{"story_time":"第三天","author_truth":"试炼场","reader_known":"只听见挠门"}],'
          '"next_commitments":["要修门"],"continuity_risks":["门锁已坏"],'
          '"foreshadows":[{"title":"挠门声","status":"planted","importance":"高","planned_chapter":"第12章","note":"n"}]}';
      final r = parseAiReply(raw);
      final c = r.characters.single;
      expect(c.abilities, ['焊接']);
      expect(c.resources, ['柴油', '药']);
      expect(c.knowledge, ['门后有人']);
      expect(c.openThreads, ['妹妹']);
      expect(r.storyTime, '第三天');
      expect(r.timeline.single.authorTruth, '试炼场');
      expect(r.timeline.single.readerKnown, '只听见挠门');
      expect(r.nextCommitments, ['要修门']);
      expect(r.continuityRisks, ['门锁已坏']);
      expect(r.foreshadows.single.importance, '高');
      expect(r.foreshadows.single.plannedChapter, 12);
    });

    test('提示词带入细纲要素、流派要点、作者文风、时间线、承诺与风险', () {
      final book = Book(
        id: 'b3',
        title: '冰原',
        channel: '男频',
        genre: '末世',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章'),
            ChapterMeta(id: 'c2', title: '第二章'),
          ]),
        ],
      );
      final extras = BookExtras(
        styleNote: '第三人称限知；短句冷硬',
        outline: [
          OutlineItem(
            id: 'o2',
            title: '第二章',
            chapterId: 'c2',
            category: 'book',
            coreEvent: '夜战油站',
            emotion: '紧→爽',
            goal: '夺回柴油',
            openingHook: '铁门落锁',
            payoff: '喷口反杀',
            endingHook: '雾墙逼近',
            beats: '1. 谈崩\n2. 翻脸',
          ),
        ],
        tracks: {
          'c1': ChapterTrack(
            summary: '买车',
            hook: '恶邻砸门',
            events: ['买油'],
            characters: [TrackedCharacter(name: '程野', state: '守夜')],
            nextCommitments: ['第二章要夺油'],
            continuityRisks: ['柴油只够两小时'],
          ),
        },
        foreshadows: [
          ForeshadowTrack(id: 'F1', title: '封楼', importance: '高', plannedChapter: 12, note: '学校封楼'),
        ],
        timeline: [
          TimelineEvent(id: 'T1', chapterId: 'c1', authorTruth: '极寒是筛选', readerKnown: '天气反常'),
        ],
      );
      final p = buildAiChapterPrompt(book, extras, 'c2');
      expect(p.contains('核心事件：夜战油站'), true);
      expect(p.contains('目标情绪：紧→爽'), true);
      expect(p.contains('情节走向：\n1. 谈崩\n2. 翻脸'), true);
      expect(p.contains('【流派要点：末世/灾变】'), true);
      expect(p.contains('作者习惯 / 本书文风：第三人称限知；短句冷硬'), true);
      expect(p.contains('【上一章留下的承诺（本章要推进或兑现）】'), true);
      expect(p.contains('第二章要夺油'), true);
      expect(p.contains('【连续性风险'), true);
      expect(p.contains('柴油只够两小时'), true);
      expect(p.contains('【时间线（作者真相 / 读者已知）】'), true);
      expect(p.contains('极寒是筛选'), true);
      expect(p.contains('重要度：高，计划第12章回收'), true);
      expect(p.contains('细纲缺项'), false);

      final p2 = buildAiChapterPrompt(
        book,
        BookExtras(outline: [
          OutlineItem(id: 'o3', title: '第二章', chapterId: 'c2', category: 'book', coreEvent: '只有核心事件'),
        ]),
        'c2',
      );
      expect(p2.contains('细纲缺项：目标情绪'), true);
    });

    test('细纲要素质检与流派匹配', () {
      expect(missingOutlineFields(OutlineItem(id: 'x', title: 't')).length, 7);
      final full = OutlineItem(
        id: 'x',
        title: 't',
        coreEvent: 'a',
        emotion: 'b',
        goal: 'c',
        openingHook: 'd',
        payoff: 'e',
        endingHook: 'f',
        beats: 'g',
      );
      expect(missingOutlineFields(full), isEmpty);
      expect(resolveGenrePack(Book(id: 'b', title: 'x', genre: '末世'))?.name, '末世/灾变');
      expect(resolveGenrePack(Book(id: 'b', title: 'x', genre: '未知分类')), isNull);
    });

    test('审稿通道：提示词含正文与自检，解析校验改写正文', () {
      final book = Book(
        id: 'b1',
        title: '书',
        genre: '玄幻',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')]),
        ],
      );
      final extras = BookExtras(
        characters: [CharacterCard(id: 'p1', name: '程野', personality: '冷')],
        tracks: {'c1': ChapterTrack(continuityRisks: ['甲'], nextCommitments: ['乙'])},
      );
      const body = '程野站在地库。空气仿佛凝固了。';
      final prompt = buildReviewPrompt(book, extras, 'c1', body, targetWords: 2000);
      expect(prompt.contains('程野站在地库'), true);
      expect(prompt.contains('AI 腔'), true);
      expect(prompt.contains('revised_body'), true);
      expect(prompt.contains('约 2000 字'), true);
      expect(prompt.contains('连续性风险'), true);

      final r = parseReviewReply(
        '{"overall":"还行","issues":[{"level":"高","type":"文笔","detail":"套话多"}],"revised_body":"改写后的正文。","change_summary":"删套话"}',
      );
      expect(r.overall, '还行');
      expect(r.issues.single.type, '文笔');
      expect(r.revisedBody, '改写后的正文。');
      expect(() => parseReviewReply('{"overall":"缺正文"}'), throwsFormatException);
    });

    test('细纲生成通道：提示词含章节/前情/人物，解析校验核心事件', () {
      final book = Book(
        id: 'b1',
        title: '书',
        genre: '末世',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章'),
            ChapterMeta(id: 'c2', title: '第二章'),
          ]),
        ],
      );
      final extras = BookExtras(
        characters: [CharacterCard(id: 'p1', name: '程野', chapterBinding: '2')],
        world: [WorldEntry(id: 'w1', category: '地点', title: '地库', content: '阴冷', chapterBinding: '2')],
        tracks: {'c1': ChapterTrack(summary: '买了车', hook: '砸门', nextCommitments: ['去油站'])},
        foreshadows: [ForeshadowTrack(id: 'F1', title: '封楼')],
      );
      final prompt = buildOutlineGenPrompt(book, extras, 'c2');
      expect(prompt.contains('第2章 第二章'), true);
      expect(prompt.contains('上一章：第一章'), true);
      expect(prompt.contains('程野'), true);
      expect(prompt.contains('地库'), true);
      expect(prompt.contains('去油站'), true);
      expect(prompt.contains('封楼'), true);
      expect(prompt.contains('core_event'), true);

      final d = parseOutlineReply(
        '{"core_event":"夜战油站","emotion":"紧→爽","goal":"夺油","opening_hook":"铁门锁了","payoff":"反杀","ending_hook":"雾墙来","beats":["谈崩","翻脸"],"notes":"注意柴油对账"}',
      );
      expect(d.coreEvent, '夜战油站');
      expect(d.beats, '1. 谈崩\n2. 翻脸');
      expect(d.notes, '注意柴油对账');
      expect(() => parseOutlineReply('{"emotion":"紧"}'), throwsFormatException);
    });

    test('AI 接口地址规范化', () {
      expect(chatCompletionsUrl('https://api.example.com/v1/'), 'https://api.example.com/v1/chat/completions');
      expect(chatCompletionsUrl('http://127.0.0.1:11434/v1'), 'http://127.0.0.1:11434/v1/chat/completions');
      expect(chatCompletionsUrl('https://x.com/v1/chat/completions'), 'https://x.com/v1/chat/completions');
      expect(chatCompletionsUrl(''), '');
    });

    test('AI 助写按章节→小节保存，支持多条场景/情节/细节/伏笔', () {
      final raw = BookExtras(
        aiPrompts: {
          'ch1': AiPromptData(
            sections: [
              AiSection(
                id: 's1',
                title: '小节1',
                characterIds: const ['c1', 'c2'],
                locationIds: const ['p1'],
                scenes: const ['寝室四个人在打游戏', '坟场阴森森'],
                plots: const ['为一段视频争吵', '去坟场抓怪物'],
                details: const ['只有江云信任胖子', '王浩全程害怕'],
                foreshadows: const ['视频拍摄者傅悦的失踪', '江云手心的黑点'],
                body: '第一节小说正文：江云把手机扣在桌上。',
              ),
              AiSection(id: 's2', title: '小节2'),
            ],
          ),
        },
      ).toJson();
      final back = BookExtras.fromJson(
        jsonDecode(jsonEncode(raw)) as Map<String, dynamic>,
      );
      final list = back.aiPrompts['ch1']!.sections;
      expect(list.length, 2);
      final d = list.first;
      expect(d.title, '小节1');
      expect(d.characterIds, ['c1', 'c2']);
      expect(d.locationIds, ['p1']);
      expect(d.scenes, ['寝室四个人在打游戏', '坟场阴森森']);
      expect(d.plots, ['为一段视频争吵', '去坟场抓怪物']);
      expect(d.details, ['只有江云信任胖子', '王浩全程害怕']);
      expect(d.foreshadows, ['视频拍摄者傅悦的失踪', '江云手心的黑点']);
      expect(d.body, '第一节小说正文：江云把手机扣在桌上。');
      expect(list[1].title, '小节2');
      expect(list[1].foreshadows, isEmpty);
      // 旧数据没有 foreshadows 字段也能读
      expect(AiSection.fromJson({'id': 'old', 'title': '旧小节'}).foreshadows, isEmpty);
    });

    test('章节绑定支持连续、散装、全章与未创建章节', () {
      expect(chapterMatchesBinding('1-2,5', 1), true);
      expect(chapterMatchesBinding('1-2,5', 2), true);
      expect(chapterMatchesBinding('1-2,5', 5), true);
      expect(chapterMatchesBinding('1-2,5', 3), false);
      expect(chapterMatchesBinding('1-2，5', 5), true);
      expect(chapterMatchesBinding('全章', 999), true);
      expect(chapterMatchesBinding('', 1), false);
      expect(validateChapterBinding('1-2,5'), null);
      expect(validateChapterBinding('abc'), isNotNull);
      expect(validateChapterBinding('3-1'), null);
    });

    test('人物分章状态可保存并读回（含绑定与四字段）', () {
      final raw = CharacterCard(
        id: 'c1',
        name: '江云',
        stages: [
          CharacterStage(
            chapterBinding: '1-2,5',
            feature: '表面冷静内心疯狂',
            specialty: '生物研究',
            background: '去过坟场后',
            relations: '与王浩是室友',
          ),
        ],
      ).toJson();
      final back = CharacterCard.fromJson(
        jsonDecode(jsonEncode(raw)) as Map<String, dynamic>,
      );
      final st = back.stages.single;
      expect(st.chapterBinding, '1-2,5');
      expect(st.feature, '表面冷静内心疯狂');
      expect(st.specialty, '生物研究');
      expect(st.background, '去过坟场后');
      expect(st.relations, '与王浩是室友');
    });

    test('新建人物的人物定位默认空白，不再默认配角', () {
      final fresh = CharacterCard(id: 'p', name: '新人物');
      expect(fresh.role, '');

      // 旧数据缺 role 字段时也应空白，不能冒出"配角"
      final back = CharacterCard.fromJson({'id': 'p', 'name': '旧数据'});
      expect(back.role, '');
    });

    test('夜间按钮切换到的 id 必须能在调色板里解析', () {
      final next = nextThemeId(EditorPalette.paper.id);
      expect(next, EditorPalette.night.id);
      expect(EditorPalette.byId(next).brightness, Brightness.dark);
      expect(nextThemeId(next), EditorPalette.paper.id);
    });

    test('历史版本保留份数默认 30，可设到 9999', () {
      expect(EditorPrefs.fromJson({}).historyMaxVersions, 30);
      final json = jsonDecode(
        jsonEncode(EditorPrefs(historyMaxVersions: 9999).toJson()),
      ) as Map<String, dynamic>;
      expect(json['historyMaxVersions'], 9999);
      expect(EditorPrefs.fromJson(json).historyMaxVersions, 9999);
    });

    test('章节分组大小默认 50 且可往返', () {
      expect(EditorPrefs.fromJson({}).chapterGroupSize, 50);
      final json = jsonDecode(
        jsonEncode(EditorPrefs(chapterGroupSize: 20).toJson()),
      ) as Map<String, dynamic>;
      expect(json['chapterGroupSize'], 20);
      expect(EditorPrefs.fromJson(json).chapterGroupSize, 20);
    });

    test('快捷名称兼容旧字符串，并保留新备注', () {
      final old = EditorPrefs.fromJson({'quickNames': ['江云', '陈青']});
      expect(old.quickNames.map((e) => e.name), ['江云', '陈青']);
      expect(old.quickNames.first.note, '');

      final fresh = EditorPrefs(
        quickNames: const [QuickName(name: '沙海市', note: '地点')],
      );
      final json = jsonDecode(jsonEncode(fresh.toJson())) as Map<String, dynamic>;
      expect(json['quickNames'], [
        {'name': '沙海市', 'note': '地点'},
      ]);
      final back = EditorPrefs.fromJson(json);
      expect(back.quickNames.single.name, '沙海市');
      expect(back.quickNames.single.note, '地点');
    });
  });

  group('同步（演示实现）', () {
    final cfg = SyncConfig(
      url: 'https://dav.example.com/dav/',
      user: 'u',
      token: 'p',
    );

    test('配置不全直接失败，不会假装成功', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final r = await svc.push(SyncConfig(), meta: meta());
      expect(r.ok, isFalse);
      expect(r.stage, SyncStage.failed);
      expect(r.message, contains('地址'));
    });

    test('协议不合法要拦住', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final bad = await svc.probe(SyncConfig(
        url: 'ftp://x/y',
        user: 'u',
        token: 'p',
      ));
      expect(bad.ok, isFalse);
      expect(bad.error, contains('http'));
      // 反向用例：合法的 https 配置应通过
      final ok = await svc.probe(cfg);
      expect(ok.ok, isTrue);
    });

    test('缺账号或密码也要拦住（不能等到 401 才发现）', () {
      expect(validateSyncConfig(SyncConfig(url: 'https://a/b')), contains('账号'));
      expect(
        validateSyncConfig(SyncConfig(url: 'https://a/b', user: 'u')),
        contains('密码'),
      );
      expect(validateSyncConfig(cfg), isNull);
    });

    test('完整走完阶段，并明确标注为演示', () async {
      final svc = StubSyncService(stepDelay: Duration.zero);
      final stages = <SyncStage>[];
      final r = await svc.push(cfg, meta: meta(), onProgress: (p) => stages.add(p.stage));
      expect(r.ok, isTrue);
      expect(stages, contains(SyncStage.packing));
      expect(stages.last, SyncStage.done);
      // 关键：演示实现必须自曝身份，不能伪装成真的上传了
      expect(r.message, contains('未上传'));
    });

    test('中途取消返回 cancelled', () async {
      final svc = StubSyncService(stepDelay: const Duration(milliseconds: 80));
      final future = svc.push(cfg, meta: meta());
      await Future<void>.delayed(const Duration(milliseconds: 30));
      svc.cancel();
      final r = await future;
      expect(r.ok, isFalse);
      expect(r.stage, SyncStage.cancelled);
    });
  });

  group('同步决策', () {
    final t0 = DateTime.parse('2026-01-01T10:00:00');

    test('远端没有快照时上传', () {
      expect(
        planSync(localAt: t0, lastPushAt: null, remoteAt: null, remoteExists: false, hasLocalBooks: true),
        SyncPlan.upload,
      );
    });

    test('本机没有书时下载', () {
      expect(
        planSync(localAt: null, lastPushAt: null, remoteAt: t0, remoteExists: true, hasLocalBooks: false),
        SyncPlan.download,
      );
    });

    test('只有本机动过就上传', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(minutes: 5)),
          lastPushAt: t0,
          remoteAt: t0,
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.upload,
      );
    });

    test('只有远端动过就下载', () {
      expect(
        planSync(
          localAt: t0,
          lastPushAt: t0,
          remoteAt: t0.add(const Duration(minutes: 5)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.download,
      );
    });

    test('两边都动过要报冲突，绝不静默覆盖', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(minutes: 5)),
          lastPushAt: t0,
          remoteAt: t0.add(const Duration(minutes: 6)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.conflict,
      );
    });

    test('刚上传完的几秒误差不算远端有新改动', () {
      expect(
        planSync(
          localAt: t0.add(const Duration(seconds: 1)),
          lastPushAt: t0,
          remoteAt: t0.subtract(const Duration(seconds: 1)),
          remoteExists: true,
          hasLocalBooks: true,
        ),
        SyncPlan.upToDate,
      );
    });

    test('都没有改动时无事可做', () {
      expect(
        planSync(localAt: t0, lastPushAt: t0, remoteAt: t0, remoteExists: true, hasLocalBooks: true),
        SyncPlan.upToDate,
      );
    });
  });

  group('同步记录', () {
    test('历史记录只保留上限条数', () {
      final h = SyncHistory(maxRecords: 3);
      for (var i = 0; i < 10; i++) {
        h.add(SyncRecord(
          at: DateTime.now(),
          direction: 'push',
          ok: true,
          message: '第 $i 次',
        ));
      }
      expect(h.records.length, 3);
      // 最新的在最前
      expect(h.records.first.message, '第 9 次');
    });

    test('同步记录可序列化往返', () {
      final h = SyncHistory()
        ..add(SyncRecord(
          at: DateTime.parse('2026-01-02T03:04:05'),
          direction: 'pull',
          ok: false,
          message: '云端没有备份',
        ));
      final back = SyncHistory.fromJson(jsonDecode(jsonEncode(h.toJson())) as Map<String, dynamic>);
      expect(back.records.single.directionLabel, '下载');
      expect(back.records.single.ok, isFalse);
      expect(back.records.single.at.year, 2026);
    });
  });

  group('草稿恢复', () {
    test('预览会压平换行并截断', () {
      final d = DraftInfo(
        bookId: 'b',
        chapterId: 'c',
        savedAt: DateTime.now(),
        body: '　　第一段。\n\n　　第二段。${'字' * 80}',
      );
      expect(d.preview.contains('\n'), isFalse);
      expect(d.preview.length, lessThanOrEqualTo(41));
      expect(d.length, greaterThan(80));
    });

    test('空白草稿预览为空串，不抛异常', () {
      final d = DraftInfo(
        bookId: 'b',
        chapterId: 'c',
        savedAt: DateTime.now(),
        body: '   \n  \t ',
      );
      expect(d.preview, '');
    });
  });

  group('资料生成通道', () {
    Book bookSample() => Book(
          id: 'b1',
          title: '寒潮',
          genre: '末世',
          tags: ['极寒'],
          synopsis: '主角靠房车在极寒里求生',
          volumes: [
            Volume(id: 'v1', title: '第一卷', chapters: [
              ChapterMeta(id: 'c1', title: '倒计时'),
              ChapterMeta(id: 'c2', title: '焊铁皮'),
              ChapterMeta(id: 'c3', title: '停电'),
            ]),
          ],
        );

    test('请求带入作品、已有资料与生成范围', () {
      final book = bookSample();
      final extras = BookExtras(
        characters: [CharacterCard(id: 'p1', name: '程野', role: '主角')],
        world: [WorldEntry(id: 'w1', category: '地点', title: '地库')],
        outline: [OutlineItem(id: 'o1', title: '第一章细纲', chapterId: 'c1')],
      );
      final prompt = buildBookSetupPrompt(book, extras,
          requirement: '多加一个反派', fromChapter: 2, chapterCount: 5);
      expect(prompt.contains('程野（主角）'), true);
      expect(prompt.contains('地点·地库'), true);
      expect(prompt.contains('已有细纲：第1章'), true);
      expect(prompt.contains('第2章 到 第6章'), true);
      expect(prompt.contains('多加一个反派'), true);
      expect(prompt.contains('"characters"'), true);
      expect(prompt.contains('"outlines"'), true);
      // 超出当前 3 章的范围（第 4-6 章）提示 AI 给标题、由系统自动建章
      expect(prompt.contains('第4章 到 第6章 是本书还没有的章节'), true);
      // 没章节时也要分章细纲，并说明会自动建章
      final emptyBook = Book(id: 'b0', title: '空书');
      final p2 = buildBookSetupPrompt(emptyBook, BookExtras());
      expect(p2.contains('本书还没有章节'), true);
      expect(p2.contains('自动创建章节'), true);
      expect(p2.contains('第1章 到 第10章'), true);
      // 资料生成请求带文风与硬约束（可在资料生成页配置）
      extras.promptConfig.styleRules = '- 只用短句';
      expect(buildBookSetupPrompt(book, extras).contains('【文风与硬约束】'), true);
      expect(buildBookSetupPrompt(book, extras).contains('- 只用短句'), true);
    });

    test('解析人物/设定/细纲，兼容中文字段与各种写法', () {
      const raw = '```json\n'
          '{"characters":[{"name":"贺斌","role":"反派","性格":"刻薄","chapter_binding":"全章"},'
          '{"姓名":"赵涛","特长":"力气大","绑定章节":"1-2，5"}],'
          '"world":[{"category":"势力","title":"互助组","content":"物业牵头","chapter_binding":"全书"}],'
          '"outlines":[{"chapter":2,"title":"","core_event":"焊恒温舱","opening_hook":"焊花","payoff":"邻居闭嘴","ending_hook":"停电","beats":["买材料","连夜焊"],"notes":"注意油量"},'
          '{"chapter":"第 3 章","核心事件":"寒潮提前"}]}\n```';
      final d = parseBookSetupReply(raw);
      expect(d.characters.length, 2);
      expect(d.characters[0].name, '贺斌');
      expect(d.characters[0].role, '反派');
      expect(d.characters[0].personality, '刻薄');
      expect(d.characters[0].chapterBinding, '全章');
      expect(d.characters[1].name, '赵涛');
      // AI 没给 role 时保持空白，不能偷偷塞"配角"
      expect(d.characters[1].role, '');
      expect(d.characters[1].specialty, '力气大');
      // 中文逗号被规范成半角
      expect(d.characters[1].chapterBinding, '1-2,5');
      expect(d.world.single.title, '互助组');
      expect(d.world.single.chapterBinding, '全章');
      expect(d.outlines.length, 2);
      expect(d.outlines[0].chapterNo, 2);
      expect(d.outlines[0].coreEvent, '焊恒温舱');
      expect(d.outlines[0].beats, '1. 买材料\n2. 连夜焊');
      expect(d.outlines[1].chapterNo, 3);
      expect(d.outlines[1].coreEvent, '寒潮提前');
      expect(() => parseBookSetupReply('{"characters":[]}'), throwsFormatException);
      expect(() => parseBookSetupReply('不是 json'), throwsFormatException);
    });

    test('合并进书：重名跳过、已有细纲补要素、不覆盖原文，越界章号跳过', () {
      final book = bookSample();
      final existingOutline =
          OutlineItem(id: 'o1', title: '第一章细纲', chapterId: 'c1', coreEvent: '原核心事件', emotion: '');
      final extras = BookExtras(
        characters: [CharacterCard(id: 'p1', name: '程野')],
        world: [WorldEntry(id: 'w1', title: '地库')],
        outline: [existingOutline],
      );
      final draft = BookSetupDraft(
        characters: [
          CharacterCard(id: 'x1', name: '程野'),
          CharacterCard(id: 'x2', name: '赵涛'),
        ],
        world: [
          WorldEntry(id: 'x3', title: '地库'),
          WorldEntry(id: 'x4', title: '互助组'),
        ],
        outlines: const [
          OutlineNodeDraft(chapterNo: 1, coreEvent: '新核心事件', payoff: '新爽点'),
          OutlineNodeDraft(chapterNo: 7, coreEvent: '越界'),
          OutlineNodeDraft(chapterNo: 2, coreEvent: '焊铁皮'),
        ],
      );
      final preview = previewBookSetup(book, extras, draft);
      expect(preview.charactersAdded, 1);
      expect(preview.charactersSkipped, 1);
      expect(preview.worldAdded, 1);
      expect(preview.worldSkipped, 1);
      expect(preview.outlinesUpdated, 1);
      expect(preview.outlinesCreated, 1);
      expect(preview.outlinesSkipped, 1);
      expect(preview.totalChanged, 4);
      // 预览不改数据
      expect(extras.characters.length, 1);
      expect(existingOutline.coreEvent, '原核心事件');

      final stats = applyBookSetup(book, extras, draft);
      expect(stats.charactersAdded, 1);
      expect(extras.characters.map((e) => e.name).toList(), ['程野', '赵涛']);
      expect(extras.world.map((e) => e.title).toList(), ['地库', '互助组']);
      // 已有细纲：非空字段覆盖，空字段保留原值
      expect(existingOutline.coreEvent, '新核心事件');
      expect(existingOutline.emotion, '');
      expect(existingOutline.payoff, '新爽点');
      // 新节点挂到第 2 章
      final created = extras.outline.firstWhere((o) => o.chapterId == 'c2');
      expect(created.coreEvent, '焊铁皮');
      expect(created.title, '第2章 焊铁皮 细纲');
      expect(created.category, 'book');
      // 越界章号没有建节点
      expect(extras.outline.length, 2);
      // 再合并同一份：人物/设定全跳过，细纲全部算更新，不会重复建节点
      final again = applyBookSetup(book, extras, draft);
      expect(again.charactersAdded, 0);
      expect(again.worldAdded, 0);
      expect(again.outlinesCreated, 0);
      expect(again.outlinesUpdated, 2);
      expect(extras.outline.length, 2);
    });
  });

  group('拆文分析通道', () {
    test('提示词带入原文、类型与重点；空原文返回空', () {
      final p = buildDeconstructPrompt('第一章 风雪夜\n程野推开地库铁门。', kind: '短篇', focus: '看开篇钩子');
      expect(p.contains('短篇'), true);
      expect(p.contains('第一章 风雪夜'), true);
      expect(p.contains('看开篇钩子'), true);
      expect(p.contains('"structure"'), true);
      expect(buildDeconstructPrompt('   '), '');
    });

    test('解析拆文 JSON：结构/人物格式化，空内容报错', () {
      const raw = '{"title":"极寒求生","one_line":"一辆房车撑过极寒",'
          '"selling_points":["囤货爽感","邻里冲突"],"opening":"开篇直接进爆发",'
          '"structure":[{"part":"第1章","summary":"重生买报废车","hook":"进入废土改装台"},{"part":"第2章","summary":"焊恒温舱","hook":"地库停电"}],'
          '"characters":[{"name":"程野","role":"主角","function":"求生执行者","arc":"独狼到带人"}],'
          '"highlights":["第一桶油","邻居服气"],'
          '"techniques":"章末卡在动作上；每段不超过两句",'
          '"lessons":["前 300 字必须出事","别替读者解释情绪"]}';
      final r = parseDeconstructReply(raw, kind: '长篇', sourceTitle: '寒潮');
      expect(r.title, '极寒求生');
      expect(r.oneLine, '一辆房车撑过极寒');
      expect(r.sellingPoints, ['囤货爽感', '邻里冲突']);
      expect(r.structure.length, 2);
      expect(r.structure[0], '第1章：重生买报废车：钩子：进入废土改装台');
      expect(r.characters.single.contains('程野（主角） - 求生执行者 - 弧光：独狼到带人'), true);
      expect(r.techniques, ['章末卡在动作上', '每段不超过两句']);
      expect(r.lessons.length, 2);
      expect(r.kind, '长篇');
      expect(r.sourceTitle, '寒潮');
      expect(r.createdAt.isNotEmpty, true);
      expect(() => parseDeconstructReply('{"title":"空壳"}'), throwsFormatException);
      expect(() => parseDeconstructReply('not json'), throwsFormatException);
    });

    test('拆文报告随 BookExtras 持久化往返', () {
      final extras = BookExtras(deconstructions: [
        DeconstructReport(
          id: 'd1',
          title: '样章拆解',
          kind: '短篇',
          oneLine: '一句',
          sellingPoints: ['a'],
          structure: ['s1'],
          techniques: ['t1'],
          lessons: ['l1'],
          createdAt: '2026-01-01T00:00:00',
        ),
      ]);
      final back = BookExtras.fromJson(
          jsonDecode(jsonEncode(extras.toJson())) as Map<String, dynamic>);
      expect(back.deconstructions.length, 1);
      expect(back.deconstructions.single.title, '样章拆解');
      expect(back.deconstructions.single.kind, '短篇');
      expect(back.deconstructions.single.techniques, ['t1']);
      expect(BookExtras().deconstructions, isEmpty);
    });
  });

  group('AI 直连与解析容错', () {
    test('JSON 修复：正文里未转义的换行与尾逗号能自动救回', () {
      const raw = '{"chapter_body":"第一段。\n第二段。","summary":"概要",}';
      final r = parseAiReply(raw);
      expect(r.chapterBody, '第一段。\n第二段。');
      expect(r.summary, '概要');
      // 仍然坏掉的 JSON 给出中文提示
      expect(() => parseAiReply('{"chapter_body": }'), throwsFormatException);
      // BOM / 零宽字符不挡路
      expect(parseAiReply('\uFEFF{"chapter_body":"正文"}').chapterBody, '正文');
    });

    test('流式响应行解析与取消令牌', () {
      expect(parseSseDataLine('data: {"choices":[{"delta":{"content":"你"}}]}'), '你');
      expect(parseSseDataLine('data: {"choices":[{"message":{"content":"整段"}}]}'), '整段');
      expect(parseSseDataLine('data: [DONE]'), '');
      expect(parseSseDataLine(': ping'), '');
      expect(parseSseDataLine('data: not-json'), '');
      final token = AiCancelToken();
      token.cancel();
      expect(token.cancelled, true);
    });

    test('直连 AI 流式：逐片回调拼接，兼容非流式 JSON', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        try {
          if (req.uri.path.startsWith('/nostream')) {
            req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
            req.response.write('{"choices":[{"message":{"content":"整段返回"}}]}');
          } else if (body.contains('"stream":true')) {
            req.response.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
            req.response.write('data: {"choices":[{"delta":{"content":"你"}}]}\n\n');
            req.response.write('data: {"choices":[{"delta":{"content":"好"}}]}\n\n');
            req.response.write('data: [DONE]\n\n');
          } else {
            req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
            req.response.write('{"choices":[{"message":{"content":"整段返回"}}]}');
          }
          await req.response.close();
        } catch (_) {}
      });
      try {
        final parts = <String>[];
        final out = await AiClient.chatStream(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          apiKey: '',
          model: 'test-model',
          prompt: 'hi',
          onDelta: parts.add,
        );
        expect(out, '你好');
        expect(parts, ['你', '好']);

        // 非流式 JSON 兜底
        final parts2 = <String>[];
        final out2 = await AiClient.chatStream(
          baseUrl: 'http://127.0.0.1:${server.port}/nostream/v1',
          apiKey: '',
          model: 'test-model',
          prompt: 'hi',
          onDelta: parts2.add,
        );
        expect(out2, '整段返回');
        expect(parts2, ['整段返回']);

        // 普通 chat 也走通
        final direct = await AiClient.chat(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          apiKey: '',
          model: 'test-model',
          prompt: 'hi',
        );
        expect(direct, '整段返回');
      } finally {
        await server.close(force: true);
      }
    });
  });

  group('自动建章与开书流程', () {
    test('细纲超出已有章节时按标题自动建章并挂细纲（预览不落库、跳号跳过）', () {
      final book = Book(
        id: 'b2',
        title: '新书',
        volumes: [
          Volume(id: 'v1', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章 开端'),
          ]),
        ],
      );
      final extras = BookExtras();
      final draft = BookSetupDraft(outlines: const [
        OutlineNodeDraft(chapterNo: 1, coreEvent: '补第一章'),
        OutlineNodeDraft(chapterNo: 2, title: '风雪夜归人', coreEvent: '第二章核心'),
        OutlineNodeDraft(chapterNo: 3, title: '', coreEvent: '第三章核心'),
        OutlineNodeDraft(chapterNo: 5, title: '跳号', coreEvent: '不该建'),
      ]);
      final preview = previewBookSetup(book, extras, draft, willCreateChapters: true);
      expect(preview.chaptersCreated, 2);
      expect(preview.outlinesCreated, 3);
      expect(preview.outlinesUpdated, 0);
      expect(preview.outlinesSkipped, 1);
      expect(preview.totalChanged, 5);
      expect(book.chapterCount, 1); // 预览不建章
      expect(extras.outline, isEmpty);

      var seq = 0;
      final stats = applyBookSetup(book, extras, draft, createChapter: (no, title) {
        final name = title.isEmpty ? '第$no章' : title;
        final ch = ChapterMeta(id: 'new_${seq++}', title: name);
        book.volumes.last.chapters.add(ch);
        return ch;
      });
      expect(stats.chaptersCreated, 2);
      expect(stats.outlinesCreated, 3);
      expect(stats.outlinesUpdated, 0);
      expect(stats.outlinesSkipped, 1);
      expect(stats.describe().contains('章节：新建 2 章'), true);
      expect(book.chapterCount, 3);
      expect(book.volumes.last.chapters[1].title, '风雪夜归人');
      expect(book.volumes.last.chapters[2].title, '第3章');
      final o2 = extras.outline.firstWhere((o) => o.chapterId == 'new_0');
      expect(o2.title, '风雪夜归人 细纲');
      expect(o2.coreEvent, '第二章核心');
      final o3 = extras.outline.firstWhere((o) => o.chapterId == 'new_1');
      expect(o3.title, '第3章 细纲');
      final o1 = extras.outline.firstWhere((o) => o.chapterId == 'c1');
      expect(o1.coreEvent, '补第一章');
      expect(extras.outline.length, 3);

      // 不传 createChapter 的旧路径：超出章号仍跳过，不建错位节点
      final book2 = Book(
        id: 'b3',
        title: '旧路径',
        volumes: [Volume(id: 'v', title: '第一卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')])],
      );
      final ex2 = BookExtras();
      final st2 = applyBookSetup(book2, ex2, const BookSetupDraft(outlines: [
        OutlineNodeDraft(chapterNo: 3, coreEvent: '越界'),
      ]));
      expect(st2.outlinesSkipped, 1);
      expect(st2.chaptersCreated, 0);
      expect(ex2.outline, isEmpty);
    });

    test('开书流程：五步状态随资料/正文/审稿推进，下一步指向未完成项', () {
      final book = Book(
        id: 'b',
        title: '测试',
        synopsis: '',
        volumes: [
          Volume(id: 'v', title: '第一卷', chapters: [
            ChapterMeta(id: 'c1', title: '第一章', words: 0),
            ChapterMeta(id: 'c2', title: '第二章', words: 0),
          ]),
        ],
      );
      final extras = BookExtras();
      var steps = buildWorkflowSteps(book, extras);
      expect(steps.length, 5);
      expect(workflowDoneCount(steps), 0);
      expect(workflowNextStep(steps)!.key, 'info');
      expect(steps[2].status.contains('0/2'), true);
      expect(steps[3].status.contains('已写 0/2'), true);

      book.synopsis = '一个简介';
      extras.characters.add(CharacterCard(id: 'p', name: '主角'));
      extras.world.add(WorldEntry(id: 'w', title: '主城'));
      steps = buildWorkflowSteps(book, extras);
      expect(workflowDoneCount(steps), 2);
      expect(workflowNextStep(steps)!.key, 'outline');

      extras.outline.add(OutlineItem(id: 'o1', title: '细纲', chapterId: 'c1'));
      extras.outline.add(OutlineItem(id: 'o2', title: '细纲', chapterId: 'c2'));
      book.volumes[0].chapters[0].words = 2000;
      steps = buildWorkflowSteps(book, extras);
      expect(steps[2].done, true);
      expect(workflowNextStep(steps)!.key, 'draft');
      expect(steps[3].status.contains('已写 1/2'), true);

      book.volumes[0].chapters[1].words = 1800;
      steps = buildWorkflowSteps(book, extras);
      expect(steps[3].done, true);
      expect(workflowNextStep(steps)!.key, 'review');

      extras.reviews['c1'] = ReviewRecord(overall: 'ok');
      steps = buildWorkflowSteps(book, extras);
      expect(steps[4].done, false);
      extras.reviews['c2'] = ReviewRecord(overall: 'ok');
      steps = buildWorkflowSteps(book, extras);
      expect(workflowDoneCount(steps), 5);
      expect(workflowNextStep(steps), isNull);
    });
  });

  group('提示词配置（不再写死）', () {
    Book mkBook() => Book(
          id: 'pb',
          title: '测试',
          channel: '男频',
          genre: '玄幻',
          volumes: [
            Volume(id: 'v', title: '第一卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')]),
          ],
        );

    test('默认配置与持久化：旧数据缺 promptConfig 也能读', () {
      final extras = BookExtras();
      expect(extras.promptConfig.chapterWords, 2200);
      expect(extras.promptConfig.chapterRequirement, kDefaultChapterRequirement);
      expect(extras.promptConfig.styleRules.contains('开篇 300 字内'), true);
      expect(extras.promptConfig.genreEnabled, true);

      final old = BookExtras.fromJson({'characters': [], 'styleNote': ''});
      expect(old.promptConfig.chapterWords, 2200);
      expect(old.promptConfig.genreEnabled, true);
      expect(old.promptConfig.chapterRequirement, kDefaultChapterRequirement);

      extras.promptConfig
        ..chapterWords = 3000
        ..chapterRequirement = '只写雪夜追逐'
        ..styleRules = '- 自定义规则'
        ..genreEnabled = false
        ..genreName = '自定流派'
        ..genreGuidance = '- 自定要点';
      final j = jsonDecode(jsonEncode(extras.toJson())) as Map<String, dynamic>;
      final r = BookExtras.fromJson(j).promptConfig;
      expect(r.chapterWords, 3000);
      expect(r.chapterRequirement, '只写雪夜追逐');
      expect(r.styleRules, '- 自定义规则');
      expect(r.genreEnabled, false);
      expect(r.genreName, '自定流派');
      expect(r.genreGuidance, '- 自定要点');
    });

    test('章节/审稿请求按配置输出字数、本章要求、文风与流派；关掉流派不注入', () {
      final book = mkBook();
      final extras = BookExtras();
      var p = buildAiChapterPrompt(book, extras, 'c1');
      expect(p.contains('约 2200 字'), true);
      expect(p.contains(kDefaultChapterRequirement), true);
      expect(p.contains('【流派要点：玄幻/仙侠】'), true);
      expect(p.contains('开篇 300 字内接上章钩子'), true);

      extras.promptConfig
        ..chapterWords = 3000
        ..chapterRequirement = '重点写雪夜追逐，章末停手电熄灭。'
        ..styleRules = '- 只用短句\n- 禁用比喻';
      p = buildAiChapterPrompt(book, extras, 'c1');
      expect(p.contains('约 3000 字'), true);
      expect(p.contains('建议 2550~3450 字'), true);
      expect(p.contains('重点写雪夜追逐'), true);
      expect(p.contains('- 只用短句\n- 禁用比喻'), true);
      expect(p.contains('开篇 300 字内接上章钩子'), false);
      expect(p.contains('【流派要点：玄幻/仙侠】'), true);

      extras.promptConfig.genreEnabled = false;
      p = buildAiChapterPrompt(book, extras, 'c1');
      expect(p.contains('【流派要点'), false);

      extras.promptConfig
        ..genreEnabled = true
        ..genreName = '我的流派'
        ..genreGuidance = '- 自己写的流派要点';
      p = buildAiChapterPrompt(book, extras, 'c1');
      expect(p.contains('【流派要点：我的流派】'), true);
      expect(p.contains('- 自己写的流派要点'), true);
      expect(p.contains('玄幻/仙侠'), false);

      // 审稿请求也读同一份配置
      final rp = buildReviewPrompt(book, extras, 'c1', '正文内容');
      expect(rp.contains('约 3000 字'), true);
      expect(rp.contains('流派要点（我的流派）'), true);
      // 细纲/资料生成里的流派也受开关影响
      expect(buildOutlineGenPrompt(book, extras, 'c1').contains('我的流派'), true);
      expect(buildBookSetupPrompt(book, extras).contains('【流派要点：我的流派】'), true);
    });

    test('splitPromptSections 按【】标题切段，可配置段能对上', () {
      final book = mkBook();
      final extras = BookExtras();
      final p = buildAiChapterPrompt(book, extras, 'c1');
      final secs = splitPromptSections(p);
      expect(secs.first.header, '');
      final headers = secs.map((e) => e.header).toList();
      expect(headers.contains('【作品信息】'), true);
      expect(headers.any((h) => h.startsWith('【本章】')), true);
      expect(headers.contains('【文风与硬约束】'), true);
      expect(headers.any((h) => h.startsWith('【流派要点')), true);
      final ch = secs.firstWhere((s) => s.header.startsWith('【本章】'));
      expect(ch.body.contains('目标字数'), true);
      final style = secs.firstWhere((s) => s.header == '【文风与硬约束】');
      expect(style.body.contains('开篇 300 字内'), true);
      // 默认关闭流派时不再出现该段
      extras.promptConfig.genreEnabled = false;
      final p2 = buildAiChapterPrompt(book, extras, 'c1');
      expect(splitPromptSections(p2).any((s) => s.header.startsWith('【流派要点')), false);
      // 未选频道/分类时提示未选，而不是悄悄写男频/玄幻
      final blank = Book(
        id: 'bb',
        title: '新书',
        channel: '',
        genre: '',
        volumes: [Volume(id: 'v', title: '第一卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')])],
      );
      final pb = buildAiChapterPrompt(blank, BookExtras(), 'c1');
      expect(pb.contains('频道/分类：未选 / 未选'), true);
    });
  });

  group('小节剪贴板导入', () {
    BookExtras sample() => BookExtras(
          characters: [
            CharacterCard(id: 'c1', name: '江云'),
            CharacterCard(id: 'c2', name: '王浩'),
          ],
          world: [WorldEntry(id: 'w1', title: '406寝室')],
        );

    test('JSON 按名字匹配人物/地点，未匹配的名字列出来', () {
      const raw = '```json\n'
          '{"characters":["江云","路人"],"locations":[{"title":"406寝室"}],'
          '"scenes":["寝室打游戏"],"plots":["为视频争吵"],'
          '"details":["只有江云信任胖子"],"foreshadows":["拍摄者失踪"]}\n```';
      final r = parseAiSectionImport(raw, sample());
      expect(r.characterIds, ['c1']);
      expect(r.locationIds, ['w1']);
      expect(r.scenes, ['寝室打游戏']);
      expect(r.plots, ['为视频争吵']);
      expect(r.details, ['只有江云信任胖子']);
      expect(r.foreshadows, ['拍摄者失踪']);
      expect(r.unmatched, ['人物：路人']);
    });

    test('带【】标题的纯文本也能导入，自动剥掉 场景描写1： 这类前缀', () {
      const raw = '【人物】江云、王浩\n'
          '【地点】406寝室\n'
          '【场景描写】场景描写1：四个大学生在寝室里打游戏\n'
          '【情节】情节1：为一段视频争吵\n'
          '【注意细节】注意细节1：只有江云信任胖子\n'
          '【伏笔】伏笔1：视频拍摄者失踪';
      final r = parseAiSectionImport(raw, sample());
      expect(r.characterIds, ['c1', 'c2']);
      expect(r.locationIds, ['w1']);
      expect(r.scenes, ['四个大学生在寝室里打游戏']);
      expect(r.plots, ['为一段视频争吵']);
      expect(r.details, ['只有江云信任胖子']);
      expect(r.foreshadows, ['视频拍摄者失踪']);
      expect(r.unmatched, isEmpty);
    });

    test('空内容或没有可识别标题时报错', () {
      expect(() => parseAiSectionImport('   ', sample()), throwsFormatException);
      expect(() => parseAiSectionImport('随便一段没有标题的文字', sample()), throwsFormatException);
    });
  });


  group('小节拼成整章', () {
    test('joinSectionBodies 按小节顺序拼接、跳过空节、节间空一行', () {
      expect(joinSectionBodies([]), '');
      expect(
        joinSectionBodies([
          AiSection(id: '1', title: '小节1', body: '第一段。'),
          AiSection(id: '2', title: '小节2', body: ''),
          AiSection(id: '3', title: '小节3', body: '  第二段。  '),
        ]),
        '第一段。\n\n第二段。',
      );
      // 顺序按列表（即用户在小节页看到的小节1→2→3）
      expect(
        joinSectionBodies([
          AiSection(id: 'a', title: 'A', body: '甲'),
          AiSection(id: 'b', title: 'B', body: '乙'),
        ]),
        '甲\n\n乙',
      );
    });
  });


  group('未创建章节引用', () {
    test('ch:N 能被识别、取章号、展示成未创建', () {
      expect(isFutureChapterRef('ch:5'), true);
      expect(futureChapterNo('ch:5'), 5);
      expect(isFutureChapterRef('c123'), false);
      expect(futureChapterNo('c123'), 0);
      final book = Book(
        id: 'b',
        title: '书',
        volumes: [
          Volume(id: 'v', title: '卷', chapters: [
            ChapterMeta(id: 'c1', title: '开端'),
            ChapterMeta(id: 'c2', title: '发展'),
          ]),
        ],
      );
      expect(chapterRefLabel(book, 'ch:7'), '第7章（未创建）');
      expect(chapterRefLabel(book, 'c2'), '第2章 发展');
      expect(chapterRefLabel(book, ''), '未关联章节');
    });

    test('伏笔/时间线/大纲存 ch:N 后 JSON 往返不丢', () {
      final f = ForeshadowTrack(
        id: 'f1', title: '钥匙', plantedChapterId: 'ch:3', resolvedChapterId: 'ch:9',
      );
      final t = TimelineEvent(id: 't1', chapterId: 'ch:5', storyTime: '第5天');
      final o = OutlineItem(id: 'o1', title: '细纲', chapterId: 'ch:4');
      final f2 = ForeshadowTrack.fromJson(jsonDecode(jsonEncode(f.toJson())) as Map<String, dynamic>);
      final t2 = TimelineEvent.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>);
      final o2 = OutlineItem.fromJson(jsonDecode(jsonEncode(o.toJson())) as Map<String, dynamic>);
      expect(f2.plantedChapterId, 'ch:3');
      expect(f2.resolvedChapterId, 'ch:9');
      expect(t2.chapterId, 'ch:5');
      expect(o2.chapterId, 'ch:4');
    });
  });


  group('分组字段与 AI 生成卡片', () {
    test('人物/设定 group 与分组名单可持久化，旧数据兼容', () {
      final extras = BookExtras(
        characters: [CharacterCard(id: 'c1', name: '江云', group: '主角团')],
        world: [WorldEntry(id: 'w1', title: '406寝室', group: '地点组')],
        characterGroups: ['主角团'],
        worldGroups: ['地点组'],
      );
      final back = BookExtras.fromJson(jsonDecode(jsonEncode(extras.toJson())) as Map<String, dynamic>);
      expect(back.characters.single.group, '主角团');
      expect(back.world.single.group, '地点组');
      expect(back.characterGroups, ['主角团']);
      expect(back.worldGroups, ['地点组']);
      // 旧数据缺字段
      final old = BookExtras.fromJson({
        'characters': [{'id': 'c', 'name': '旧人物'}],
        'world': [{'id': 'w', 'title': '旧设定'}],
      });
      expect(old.characters.single.group, '');
      expect(old.world.single.group, '');
      expect(old.characterGroups, isEmpty);
      expect(old.worldGroups, isEmpty);
    });

    test('AI 生成请求带作品/已有名单/描述；解析兼容数组与对象包裹', () {
      final book = Book(id: 'b', title: '寒潮', channel: '男频', genre: '末世',
        tags: ['极寒'], synopsis: '房车求生',
        volumes: [Volume(id: 'v', title: '卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')])]);
      final extras = BookExtras(characters: [CharacterCard(id: 'c1', name: '程野')]);
      final p = buildAiCardPrompt(book, AiCardKind.character, '写一个反派',
        count: 3, existingNames: extras.characters.map((c) => c.name).toList());
      expect(p.contains('书名：寒潮'), true);
      expect(p.contains('程野'), true);
      expect(p.contains('写一个反派'), true);
      expect(p.contains('生成 3 条'), true);
      expect(p.contains('"name"'), true);
      expect(p.contains('"gender"'), true);
      expect(p.contains('"specialty"'), true);
      // 默认只生成一条（不带 count 参数）
      final p1 = buildAiCardPrompt(book, AiCardKind.character, '写一个反派');
      expect(p1.contains('生成 1 条'), true);

      final arr = parseAiCardReply('```json\n[{"name":"贺斌","description":"刻薄反派"},{"name":"赵涛"}]');
      expect(arr.length, 2);
      expect(arr[0].name, '贺斌');
      expect(arr[0].description, '刻薄反派');
      expect(arr[1].name, '赵涛');
      final wrapped = parseAiCardReply('{"world":[{"名称":"悬空城","描述":"三座城"}]}');
      expect(wrapped.single.name, '悬空城');
      expect(wrapped.single.description, '三座城');
      expect(() => parseAiCardReply('随便文字'), throwsFormatException);
      expect(() => parseAiCardReply('[{"description":"没名字"}]'), throwsFormatException);
    });
  });


  group('人物分章状态与AI结构化', () {
    test('CharacterStage 性别/年龄/外貌可持久化并兼容旧数据', () {
      final st = CharacterStage(
        chapterBinding: '全章',
        gender: '男',
        age: '20岁',
        appearance: '短发',
        feature: '沉默',
        specialty: '机械',
        background: '孤儿',
        relations: '与主角有旧怨',
      );
      final card = CharacterCard(id: 'c1', name: '贺斌', stages: [st]);
      final back = CharacterCard.fromJson(
          jsonDecode(jsonEncode(card.toJson())) as Map<String, dynamic>);
      expect(back.stages.single.gender, '男');
      expect(back.stages.single.age, '20岁');
      expect(back.stages.single.appearance, '短发');
      expect(back.stages.single.specialty, '机械');
      // 旧数据缺字段不报错
      final old = CharacterStage.fromJson({'chapterBinding': '1-3', 'feature': '开朗'});
      expect(old.gender, '');
      expect(old.age, '');
      expect(old.appearance, '');
    });

    test('AI生成人物请求要求结构化字段，解析带出性别/特长/背景/关系', () {
      final book = Book(id: 'b', title: '寒潮', channel: '男频', genre: '末世',
        volumes: [Volume(id: 'v', title: '卷', chapters: [ChapterMeta(id: 'c1', title: '第一章')])]);
      final p = buildAiCardPrompt(book, AiCardKind.character, '写一个反派');
      expect(p.contains('"gender"'), true);
      expect(p.contains('"age"'), true);
      expect(p.contains('"appearance"'), true);
      expect(p.contains('"specialty"'), true);
      expect(p.contains('"background"'), true);
      expect(p.contains('"relations"'), true);

      const raw = '[{"name":"贺斌","role":"反派","gender":"男","age":"35岁",'
          '"appearance":"寸头","personality":"刻薄","specialty":"机械",'
          '"background":"孤儿","relations":"与主角争房"}]';
      final d = parseAiCardReply(raw).single;
      expect(d.name, '贺斌');
      expect(d.role, '反派');
      expect(d.gender, '男');
      expect(d.age, '35岁');
      expect(d.appearance, '寸头');
      expect(d.personality, '刻薄');
      expect(d.specialty, '机械');
      expect(d.background, '孤儿');
      expect(d.relations, '与主角争房');
      // AI 没给 role 时保持空白，入库也不该补成"配角"
      final noRole = parseAiCardReply('[{"name":"无名"}]').single;
      expect(noRole.role, '');
      // 设定仍可用 description
      final w = parseAiCardReply('[{"name":"悬空城","description":"三座城"}]').single;
      expect(w.description, '三座城');
    });
  });


  group('局域网同步与复制信息', () {
    test('URL 规范化：裸 IP 补 http，已有协议不重复加', () {
      expect(normalizeLanUrl('192.168.1.5:8765'), 'http://192.168.1.5:8765');
      expect(normalizeLanUrl(' http://192.168.1.5:8765 '), 'http://192.168.1.5:8765');
      expect(normalizeLanUrl('https://example.com'), 'https://example.com');
      expect(normalizeLanUrl('  '), '');
    });

    test('SyncConfig 局域网模式可持久化，configured 只需 url', () {
      final c = SyncConfig(lanMode: true, url: 'http://192.168.1.5:8765');
      expect(c.configured, true);
      final back = SyncConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.lanMode, true);
      expect(back.url, 'http://192.168.1.5:8765');
      // WebDAV 模式仍要账号
      final w = SyncConfig(url: 'http://x');
      expect(w.configured, false);
    });

    test('人物与设定信息格式化含全部分章字段', () {
      final card = CharacterCard(
        id: 'c1', name: '程野', role: '主角', gender: '男', group: '主角团',
        chapterBinding: '全章',
        stages: [
          CharacterStage(chapterBinding: '1-3', age: '20岁', appearance: '短发',
              feature: '沉稳', specialty: '机械', background: '孤儿', relations: '信任队友'),
        ],
      );
      final text = formatCharacterInfo(card);
      expect(text.contains('【人物】程野'), true);
      expect(text.contains('性别：男'), true);
      expect(text.contains('年龄：20岁'), true);
      expect(text.contains('外貌：短发'), true);
      expect(text.contains('特长：机械'), true);
      expect(text.contains('关系：信任队友'), true);

      final w = WorldEntry(id: 'w1', title: '406寝室', category: '地点',
          content: '四个大学生住的地方', group: '场景');
      final wt = formatWorldInfo(w);
      expect(wt.contains('【设定】406寝室'), true);
      expect(wt.contains('分类：地点'), true);
      expect(wt.contains('内容：四个大学生住的地方'), true);
    });
  });

  group('标注式修订（改 / 删 / 增，逐条审核）', () {
    const body = '他推开门。\n屋里很安静。\n桌上放着一封信。';

    test('提示词带作者自定义要求，且不要求整章改写', () {
      final p = buildRevisionPrompt(
        body: body,
        instruction: '把对话写得更克制，删掉重复描写',
        chapterTitle: '第一章',
      );
      expect(p.contains('把对话写得更克制，删掉重复描写'), true);
      expect(p.contains(body), true);
      expect(p.contains('"改"'), true);
      expect(p.contains('"删"'), true);
      expect(p.contains('"增"'), true);
      expect(p.contains('不要输出整章改写稿'), true);
    });

    test('解析兼容代码围栏、中文字段、三类 op 与英文别名', () {
      const raw = '```json\n{"changes":['
          '{"操作":"改","原文":"屋里很安静","新文":"屋里静得能听见钟摆"},'
          '{"op":"delete","original":"桌上放着一封信"},'
          '{"op":"增","anchor":"他推开门","text":"风跟了进来","position":"before"}'
          ']}\n```';
      final items = parseRevisionReply(raw);
      expect(items.length, 3);
      expect(items[0].op, RevisionOp.replace);
      expect(items[0].replacement, '屋里静得能听见钟摆');
      expect(items[1].op, RevisionOp.delete);
      expect(items[2].op, RevisionOp.insert);
      expect(items[2].position, 'before');
      expect(items[2].replacement, '风跟了进来');
    });

    test('只应用勾选的标注，未勾选的原文保持不动', () {
      final items = parseRevisionReply(
        '{"changes":['
        '{"op":"改","original":"屋里很安静","replacement":"屋里静得能听见钟摆"},'
        '{"op":"删","original":"桌上放着一封信。"}'
        ']}',
      );
      final r = applyRevisions(body, [items[0]]);
      expect(r.body, '他推开门。\n屋里静得能听见钟摆。\n桌上放着一封信。');
      expect(r.warnings, isEmpty);
    });

    test('改 / 删 / 增同时应用时按位置从后往前，不串位', () {
      final items = parseRevisionReply(
        '{"changes":['
        '{"op":"改","original":"他推开门","replacement":"他轻轻推开门"},'
        '{"op":"删","original":"桌上放着一封信。"},'
        '{"op":"增","anchor":"屋里很安静。","replacement":"风跟了进来。"}'
        ']}',
      );
      final r = applyRevisions(body, items);
      expect(r.body, '他轻轻推开门。\n屋里很安静。风跟了进来。\n');
      expect(r.warnings, isEmpty);
    });

    test('反向用例：原文找不到或出现多次时跳过并给警告，绝不瞎改', () {
      final dup = '他推开门。\n他推开门。\n屋里很安静。';
      final r = applyRevisions(dup, [
        RevisionItem(op: RevisionOp.replace, original: '他推开门', replacement: '他推门'),
        RevisionItem(op: RevisionOp.delete, original: '不存在的句子'),
      ]);
      expect(r.body, dup);
      expect(r.warnings.length, 2);
      expect(r.warnings.any((w) => w.contains('出现多次')), true);
      expect(r.warnings.any((w) => w.contains('找不到')), true);
    });

    test('反向用例：范围重叠的标注只应用一条，不撕裂正文', () {
      final r = applyRevisions(body, [
        RevisionItem(op: RevisionOp.replace, original: '屋里很安静', replacement: '屋里很静'),
        RevisionItem(op: RevisionOp.delete, original: '屋里很安静。\n桌上'),
      ]);
      expect(r.body.contains('屋里很静'), true);
      expect(r.warnings.any((w) => w.contains('重叠')), true);
    });
  });

  group('平板界面放大系数', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('手机竖屏 / 横屏都不放大', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(uiScaleFor(const Size(393, 852)), 1.0);
      expect(uiScaleFor(const Size(852, 393)), 1.0);
    });

    test('平板按短边放大并封顶 1.5 倍', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(uiScaleFor(const Size(960, 600)), closeTo(600 / 460, 0.0001));
      expect(uiScaleFor(const Size(600, 960)), closeTo(600 / 460, 0.0001));
      expect(uiScaleFor(const Size(1280, 800)), 1.5);
      expect(uiScaleFor(const Size(2560, 1600)), 1.5);
    });

    test('桌面端不放大，保持原布局', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(uiScaleFor(const Size(1920, 1080)), 1.0);
    });
  });
}
