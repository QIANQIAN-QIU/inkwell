import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 本地文件仓库。
///
/// 所有读写都经过 [root]，且 [root] 严格限制在软件自身目录内：
/// - Windows：可执行文件所在目录下的 `inkwell_data/`（绿色便携，卸载/搬走软件即带走数据）；
/// - Android / iOS：应用私有数据目录（其他应用与文件管理器无法随便翻到）。
///
/// 其他设计要点：
/// - 一本书一个目录，章节正文单独成文件，保存时只写当前章节，几百万字也不卡；
/// - 所有写入走「临时文件 + rename」，避免断电/崩溃留下半截 JSON；
/// - JSON 损坏时保留 `.corrupt` 副本并回退默认值，不静默丢稿。
class Store {
  Store._();

  static late Directory root;
  static bool _ready = false;

  static Future<void> init() async {
    if (_ready) return;
    if (Platform.isWindows) {
      // 数据只能落在软件目录里，不再写到「文档」或 AppData。
      final exeDir = File(Platform.resolvedExecutable).parent;
      root = Directory(_join(exeDir.path, 'inkwell_data'));
      try {
        await root.create(recursive: true);
      } catch (_) {
        // 极端情况下 data 子目录建不了（例如权限受限），仍留在软件目录根部。
        root = exeDir;
        try {
          await root.create(recursive: true);
        } catch (e) {
          throw StateError(
            '无法在软件目录 "${exeDir.path}" 下写入数据（$e）。'
            '请将软件解压到可写目录，或以管理员身份运行。',
          );
        }
      }
      await _migrateWindowsLegacy();
    } else {
      // 安卓 / iOS：应用私有目录，等同于 Android 上的「软件目录」。
      final docs = await getApplicationDocumentsDirectory();
      root = Directory(_join(docs.path, 'inkwell'));
      if (!await root.exists()) await root.create(recursive: true);
    }
    _ready = true;
  }

  /// 把旧版写在「文档/inkwell」里的数据一次性搬进软件目录，
  /// 已经是新布局（有 library.json）时直接跳过，绝不覆盖现有书稿。
  static Future<void> _migrateWindowsLegacy() async {
    Directory docs;
    try {
      docs = await getApplicationDocumentsDirectory();
    } catch (_) {
      return;
    }
    final legacy = Directory(_join(docs.path, 'inkwell'));
    if (root.path == legacy.path || !await legacy.exists()) return;
    if (await file('library.json').exists()) return;
    await _copyTree(legacy, root);
  }

  static Future<void> _copyTree(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final entity in from.list()) {
      final name = entity.path.split(Platform.pathSeparator).last;
      final dest = Directory(_join(to.path, name));
      if (entity is Directory) {
        if (await dest.exists()) continue;
        await _copyTree(entity, dest);
      } else if (entity is File) {
        if (await dest.exists()) continue;
        await entity.copy(dest.path);
      }
    }
  }

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  static File file(String relative) => File(_join(root.path, relative));

  static Directory dir(String relative) => Directory(_join(root.path, relative));

  static Future<void> ensureDir(String relative) async {
    final d = dir(relative);
    if (!await d.exists()) await d.create(recursive: true);
  }

  static Future<String?> readText(String relative) async {
    final f = file(relative);
    if (!await f.exists()) return null;
    try {
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// 原子写：先写 tmp，再替换。
  static Future<void> writeText(String relative, String content) async {
    final target = file(relative);
    final parent = target.parent;
    if (!await parent.exists()) await parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    if (await target.exists()) {
      try {
        await target.delete();
      } catch (_) {}
    }
    await tmp.rename(target.path);
  }

  /// 二进制原子写。同步下载的 zip 解出来的内容不能走 utf8，
  /// 否则封面之类的二进制会被替换成问号。
  static Future<void> writeBytes(String relative, List<int> content) async {
    final target = file(relative);
    final parent = target.parent;
    if (!await parent.exists()) await parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(content, flush: true);
    if (await target.exists()) {
      try {
        await target.delete();
      } catch (_) {}
    }
    await tmp.rename(target.path);
  }

  static Future<Map<String, dynamic>?> readJson(String relative) async {
    final raw = await readText(relative);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final v = jsonDecode(raw);
      return v is Map ? v.cast<String, dynamic>() : null;
    } catch (_) {
      // 保留坏文件，便于事后人工捞回
      try {
        await file(relative).copy('${file(relative).path}.corrupt');
      } catch (_) {}
      return null;
    }
  }

  static Future<void> writeJson(String relative, Map<String, dynamic> data) =>
      writeText(relative, const JsonEncoder.withIndent('  ').convert(data));

  static Future<void> deleteRelative(String relative) async {
    final f = file(relative);
    if (await f.exists()) await f.delete();
  }

  static Future<void> deleteDir(String relative) async {
    final d = dir(relative);
    if (await d.exists()) await d.delete(recursive: true);
  }

  // ---------- 章节目录 ----------

  static String chapterPath(String bookId, String chapterId) =>
      'books/$bookId/chapters/$chapterId.txt';

  static Future<String> readChapter(String bookId, String chapterId) async =>
      await readText(chapterPath(bookId, chapterId)) ?? '';

  static Future<void> writeChapter(String bookId, String chapterId, String body) =>
      writeText(chapterPath(bookId, chapterId), body);

  static Future<void> deleteBookDir(String bookId) => deleteDir('books/$bookId');

  // ---------- 备份目录 ----------

  static Future<Directory> backupDir() async {
    await ensureDir('backups');
    return dir('backups');
  }

  static Future<int> totalSizeBytes() async {
    var total = 0;
    try {
      await for (final e in root.list(recursive: true, followLinks: false)) {
        if (e is File) {
          total += await e.length();
        }
      }
    } catch (_) {}
    return total;
  }

  /// 相对 root 的全部文件（用于打包）。
  static Future<List<File>> allFiles() async {
    final out = <File>[];
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is File && !e.path.endsWith('.tmp')) out.add(e);
    }
    return out;
  }

  static String rel(File f) => f.path.substring(root.path.length + 1).replaceAll('\\', '/');
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String nowStamp() {
  final d = DateTime.now();
  String p(int v, [int w = 2]) => v.toString().padLeft(w, '0');
  return '${d.year}${p(d.month)}${p(d.day)}-${p(d.hour)}${p(d.minute)}${p(d.second)}';
}
