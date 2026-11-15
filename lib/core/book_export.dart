import 'dart:io';

import '../data/store.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'typing.dart';

/// 导出全书 TXT。
///
/// 书架和作品页共用一份实现，避免两边导出格式慢慢长歪。
Future<File> exportBookTxt(
  AppState state,
  Book book, {
  bool withSynopsis = true,
  bool withVolumes = true,
  bool blankBetween = true,
}) async {
  final buf = StringBuffer();
  buf.writeln(book.title);
  if (withSynopsis && book.synopsis.isNotEmpty) buf.writeln('\n${book.synopsis}');
  for (final v in book.volumes) {
    if (blankBetween) buf.writeln();
    if (withVolumes) buf.writeln('\n${v.title}');
    for (final c in v.chapters) {
      final body = await state.loadBody(book.id, c.id);
      if (blankBetween) buf.writeln();
      buf.writeln(c.title);
      buf.writeln(_indentBody(body));
    }
  }

  await Store.ensureDir('exports');
  final safeName = book.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final file = Store.file('exports/$safeName.txt');
  await file.writeAsString(buf.toString(), flush: true);
  return file;
}

String _indentBody(String body) {
  return body
      .split('\n')
      .map((line) {
        final t = line.trimRight();
        if (t.trim().isEmpty) return '';
        return t.startsWith(kParagraphIndent) ? t : '$kParagraphIndent${t.trimLeft()}';
      })
      .join('\n');
}
