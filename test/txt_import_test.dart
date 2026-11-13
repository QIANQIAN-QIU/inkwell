import 'package:flutter_test/flutter_test.dart';
import 'package:inkwell/core/txt_import.dart';

void main() {
  group('TXT 分章', () {
    test('标准「第X章」按行切分', () {
      const raw = '''
第一章 雪夜
　　雪下了一夜。

第二章 进城
　　城门口排着长队。

第3章 摊牌
　　他把刀放在桌上。
''';
      final list = splitChapters(raw);
      expect(list.length, 3);
      expect(list[0].title, '第一章 雪夜');
      expect(list[0].body, '　　雪下了一夜。');
      expect(list[1].title, '第二章 进城');
      expect(list[2].title, '第3章 摊牌');
    });

    test('没有标题时整篇当一章，不丢内容', () {
      const raw = '　　（本章无标题）\n　　只写了一段。';
      final list = splitChapters(raw);
      expect(list.length, 1);
      expect(list.single.title, '导入内容');
      expect(list.single.body, contains('只写了一段'));
    });

    test('正文里提到「第三章」不算标题', () {
      const raw = '''
第一章 开始
　　他说，第三章还没写完。
''';
      final list = splitChapters(raw);
      expect(list.length, 1);
    });

    test('楔子、番外、尾声都能认出来', () {
      const raw = '''
楔子
　　很久以前。

第一章 归来
　　他回来了。

番外 旧事
　　那年他十岁。

尾声
　　故事结束了。
''';
      final list = splitChapters(raw);
      expect(list.map((e) => e.title).toList(),
          ['楔子', '第一章 归来', '番外 旧事', '尾声']);
    });

    test('标题前的大段文字保留为「开篇」', () {
      final raw = '${'书名简介。' * 30}\n\n第一章 起\n　　正文。';
      final list = splitChapters(raw);
      expect(list.first.title, '开篇');
      expect(list.length, 2);
    });

    test('CRLF 与 BOM 不影响识别', () {
      const raw = '\uFEFF第一章 甲\r\n　　内容一。\r\n第二章 乙\r\n　　内容二。\r\n';
      final list = splitChapters(raw);
      expect(list.length, 2);
      expect(list[0].body, '　　内容一。');
    });

    test('空文本返回空列表，不生成幽灵章节', () {
      expect(splitChapters('   \n\n  '), isEmpty);
    });

    test('摘要会点出空章，避免导完才发现', () {
      const raw = '第一章 有内容\n　　正文。\n第二章 空的\n';
      final text = describeSplit(splitChapters(raw));
      expect(text, contains('2 章'));
      expect(text, contains('1 章没有正文'));
    });
  });
}
