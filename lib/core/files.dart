import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../data/store.dart';

/// 文件选择与落库。
///
/// Windows 走系统文件对话框，Android 走相册/文件选择器 ——
/// 界面上不再出现「请填写 D:\xxx\yyy.jpg」这种反人类输入框。
class FilePick {
  /// 选图片并复制进应用数据目录，返回持久化路径。
  static Future<String?> pickImage({String subdir = 'images'}) async {
    XFile? picked;
    if (Platform.isAndroid || Platform.isIOS) {
      picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
    } else {
      picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '图片',
            extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
          ),
        ],
      );
    }
    if (picked == null) return null;
    return _copyInto(picked, subdir);
  }

  /// 选字体文件（ttf/otf/ttc），复制进应用目录。
  static Future<({String path, String name})?> pickFont() async {
    final picked = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '字体', extensions: ['ttf', 'otf', 'ttc']),
      ],
    );
    if (picked == null) return null;
    final path = await _copyInto(picked, 'fonts');
    if (path == null) return null;
    return (path: path, name: picked.name);
  }

  static Future<String?> _copyInto(XFile picked, String subdir) async {
    await Store.ensureDir(subdir);
    final raw = picked.name.trim().isEmpty ? 'file' : picked.name.trim();
    final dot = raw.lastIndexOf('.');
    final ext = dot >= 0 ? raw.substring(dot).toLowerCase() : '';
    final stem = (dot > 0 ? raw.substring(0, dot) : raw)
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
    final dest = Store.file('$subdir/${DateTime.now().millisecondsSinceEpoch}_$stem$ext');
    // image_picker 给的是缓存路径，必须复制，否则重启后可能被清理
    await File(picked.path).copy(dest.path);
    return dest.path;
  }

  /// 把字体注册到 Flutter，返回可用于 TextStyle.fontFamily 的 family 名。
  static Future<String> registerFont(String path, String name) async {
    final file = File(path);
    final bytes = await file.readAsBytes();
    final family = 'UserFont_${name.hashCode.abs()}';
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
    return family;
  }
}
