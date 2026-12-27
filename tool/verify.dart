// 纯 Dart 自检：不依赖 flutter_tester，直接 `dart run tool/verify.dart`
// 覆盖字数口径、ZIP 打包/还原、模型序列化与统计逻辑。
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:inkwell/core/wordcount.dart';
import 'package:inkwell/core/zip.dart';
import 'package:inkwell/models/models.dart';

int _pass = 0;
int _fail = 0;

void check(String name, Object? actual, Object? expected) {
  final ok = actual == expected;
  if (ok) {
    _pass++;
    print('  ok   $name');
  } else {
    _fail++;
    print('  FAIL $name → 实际 $actual，期望 $expected');
  }
}

void checkTrue(String name, bool cond, [String? extra]) {
  if (cond) {
    _pass++;
    print('  ok   $name');
  } else {
    _fail++;
    print('  FAIL $name${extra == null ? '' : ' ($extra)'}');
  }
}

void main() {
  print('== 字数统计 ==');
  check('中文逐字', TextCounter.count('你好世界'), 4);
  check('全角空格不计', TextCounter.count('　全角空格不算　'), 6);
  check('英文按词', TextCounter.count('hello world'), 2);
  check("缩写算一词", TextCounter.count("it's a test"), 3);
  check('字母数字混合算一词', TextCounter.count('abc123'), 1);
  check('含标点', TextCounter.count('你好，world！'), 5);
  check('不含标点', TextCounter.count('你好，world！', countPunctuation: false), 3);
  check('纯空白为 0', TextCounter.count('   \n\t  '), 0);
  check('单个标点为 1', TextCounter.count('。'), 1);
  check('段落数', TextCounter.paragraphs('一段\n\n二段\n'), 2);
  check('行数', TextCounter.lines('a\nb\nc'), 3);
  check('千分位', groupDigits(1234567), '1,234,567');
  check('万字缩写', shortNumber(12345), '1.2 万');
  check('大字数千位', shortNumber(1234567), '123 万');

  print('== ZIP ==');
  final rand = Random(7);
  final entries = <String, List<int>>{
    'library.json': utf8.encode('{"books":[]}'),
    'books/风格测试/chapters/a.txt': utf8.encode('第一章　风起\n　　他抬头看了看天。'),
    'bin/random.bin': List.generate(4096, (_) => rand.nextInt(256)),
    'empty.txt': <int>[],
  };
  final packed = ZipUtil.pack(entries);
  checkTrue('zip 非空', packed.isNotEmpty, '${packed.length} 字节');
  final restored = ZipUtil.unpack(packed);
  check('条目数一致', restored.length, entries.length);
  for (final k in entries.keys) {
    final a = restored[k];
    final b = entries[k]!;
    checkTrue('往返一致：$k', a != null && a.length == b.length && _sameBytes(a, b),
        a == null ? '缺失' : '${a.length} vs ${b.length}');
  }
  final bigText = List.generate(2000, (i) => '第$i段：这是一段用来测试压缩的重复文本。').join('\n');
  final packedBig = ZipUtil.pack({'big.txt': utf8.encode(bigText)});
  checkTrue('重复文本被压缩', packedBig.length < bigText.length, '${packedBig.length} < ${bigText.length}');
  check('大文本还原一致', utf8.decode(ZipUtil.unpack(packedBig)['big.txt']!), bigText);
  check('CRC32 标准向量', ZipUtil.crc32(utf8.encode('123456789')), 0xCBF43926);
  var threw = false;
  try {
    ZipUtil.unpack(Uint8List.fromList([1, 2, 3, 4]));
  } catch (_) {
    threw = true;
  }
  checkTrue('非法数据抛异常', threw);

  print('== 模型 ==');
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
  check('书名往返', back.title, '测试书');
  check('章数', back.chapterCount, 1);
  check('字数汇总', back.words, 1234);
  check('最近章节', back.lastChapter?.id, 'c1');

  final broken = Book.fromJson({'id': 'x'});
  check('缺字段不崩', broken.title, '未命名');
  check('缺 volumes 为空', broken.volumes.isEmpty, true);
  check('extras 容错', BookExtras.fromJson({}).characters.isEmpty, true);
  check('stats 默认目标', StatsData.fromJson({}).dailyGoal, 3000);

  final stats = StatsData();
  final today = DateTime.now();
  stats.addWords(today, 500);
  stats.addWords(today, -200);
  check('增量累加', stats.wordsOn(today), 300);
  stats.addWords(today, -9999);
  check('扣成负数夹到 0', stats.wordsOn(today), 0);

  final s2 = StatsData();
  s2.addWords(today, 100);
  s2.addWords(today.subtract(const Duration(days: 1)), 100);
  s2.addWords(today.subtract(const Duration(days: 2)), 100);
  check('连续 3 天', s2.streak, 3);
  final s3 = StatsData();
  s3.addWords(today, 100);
  s3.addWords(today.subtract(const Duration(days: 2)), 100);
  check('断档只算 1 天', s3.streak, 1);

  final prefs = EditorPrefs.fromJson({'fontSize': 22, 'autoIndent': false});
  check('偏好覆盖', prefs.fontSize, 22.0);
  check('自动缩进关闭', prefs.autoIndent, false);
  check('默认底色', prefs.theme, 'paper');

  print('\n结果：$_pass 通过，$_fail 失败');
  if (_fail > 0) throw StateError('自检未通过');
}

bool _sameBytes(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
