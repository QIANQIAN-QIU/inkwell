import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import 'typing.dart';

/// 导出全书 TXT，位置由用户在系统保存对话框里自选。
/// 返回 null 表示用户取消。
Future<Uri?> exportBookTxt(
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

  final safeName = book.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  return FilePicker.saveFile(
    fileName: '$safeName.txt',
    bytes: utf8.encode(buf.toString()),
    mimeType: 'text/plain',
    dialogTitle: '选择导出位置',
  );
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
