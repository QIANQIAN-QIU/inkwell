import '../models/models.dart';

/// 章节绑定表达式：支持 "全章"、"1-2,5"、"1-3,6-8"，未创建的章节号也能写。
/// 空字符串表示未关联任何章节。

/// 当前书里某章是第几章（从 1 开始，按卷/章顺序编号）。找不到返回 0。
int chapterNumber(Book book, String chapterId) {
  var n = 0;
  for (final v in book.volumes) {
    for (final c in v.chapters) {
      n++;
      if (c.id == chapterId) return n;
    }
  }
  return 0;
}

String _norm(String raw) => raw
    .trim()
    .replaceAll('，', ',')
    .replaceAll('、', ',')
    .replaceAll('；', ',')
    .replaceAll(';', ',')
    .replaceAll(' ', '')
    .replaceAll('－', '-')
    .replaceAll('—', '-')
    .replaceAll('~', '-')
    .replaceAll('～', '-');

/// 判断第 [chapterNo] 章（从 1 开始）是否落在绑定范围内。
bool chapterMatchesBinding(String binding, int chapterNo) {
  final s = binding.trim();
  if (s.isEmpty || chapterNo <= 0) return false;
  if (s == '全章' || s == '全部' || s == '全书') return true;
  for (final part in _norm(s).split(',')) {
    if (part.isEmpty) continue;
    if (part.contains('-')) {
      final seg = part.split('-');
      if (seg.length != 2) continue;
      final a = int.tryParse(seg[0]);
      final b = int.tryParse(seg[1]);
      if (a == null || b == null) continue;
      final lo = a <= b ? a : b;
      final hi = a <= b ? b : a;
      if (chapterNo >= lo && chapterNo <= hi) return true;
    } else {
      final n = int.tryParse(part);
      if (n == chapterNo) return true;
    }
  }
  return false;
}

/// 校验用户输入的绑定是否合法，返回错误提示；合法返回 null。
String? validateChapterBinding(String binding) {
  final s = binding.trim();
  if (s.isEmpty) return null;
  if (s == '全章' || s == '全部' || s == '全书') return null;
  for (final part in _norm(s).split(',')) {
    if (part.isEmpty) continue;
    if (part.contains('-')) {
      final seg = part.split('-');
      if (seg.length != 2) return '「$part」格式不对，应该像 1-2';
      final a = int.tryParse(seg[0]);
      final b = int.tryParse(seg[1]);
      if (a == null || b == null || a <= 0 || b <= 0) return '「$part」要填正整数';
    } else {
      final n = int.tryParse(part);
      if (n == null || n <= 0) return '「$part」要填正整数';
    }
  }
  return null;
}

bool isUnboundBinding(String binding) => binding.trim().isEmpty;

/// 未创建章节的引用前缀：ch:N 表示"第 N 章（还没创建）"。
/// 章节关联字段（chapterId / plantedChapterId / resolvedChapterId）存真实章节 id；
/// 作者想先绑到还没建的章节时，就存 ch:N，建章后仍可手动改成真实章节。
const String futureChapterPrefix = 'ch:';

bool isFutureChapterRef(String ref) => ref.trim().startsWith(futureChapterPrefix);

/// 从引用里取章号：ch:N 返回 N，真实章节返回 0（调用方按 book 查）。
int futureChapterNo(String ref) {
  if (!isFutureChapterRef(ref)) return 0;
  return int.tryParse(ref.trim().substring(futureChapterPrefix.length)) ?? 0;
}

/// 章节引用对应的展示名。真实章节 id 显示"第N章 标题"，ch:N 显示"第N章（未创建）"。
String chapterRefLabel(Book book, String ref) {
  final t = ref.trim();
  if (isFutureChapterRef(t)) {
    final n = futureChapterNo(t);
    return n > 0 ? '第$n章（未创建）' : '未创建章节';
  }
  var n = 0;
  for (final v in book.volumes) {
    for (final c in v.chapters) {
      n++;
      if (c.id == t) return '第$n章 ${c.title}';
    }
  }
  return t.isEmpty ? '未关联章节' : '未知章节';
}
