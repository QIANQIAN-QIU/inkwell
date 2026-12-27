import 'dart:io';

/// 写作界面里可选的四个内置字体。key 存进偏好，显示名用于界面。
const kBuiltInFonts = <(String label, String key)>[
  ('阿里普惠体（内置）', 'PuHuiTi'),
  ('宋体', 'SongTi'),
  ('黑体', 'HeiTi'),
  ('楷体', 'KaiTi'),
];

/// 把偏好里的字体 key 解析成真正的系统 fontFamily。
/// Windows 上有对应的中文字体；安卓上没有这三套字体，退回系统衬线/无衬线，
/// 至少三个选项的观感确实不同，而不是三个假的「下载」按钮。
String resolveFontFamily(String key) {
  switch (key) {
    case 'SongTi':
      return Platform.isWindows ? 'SimSun' : 'serif';
    case 'HeiTi':
      return Platform.isWindows ? 'SimHei' : 'sans-serif';
    case 'KaiTi':
      return Platform.isWindows ? 'KaiTi' : 'serif';
    default:
      return key.isEmpty ? 'PuHuiTi' : key;
  }
}

String builtInFontLabel(String key) {
  for (final f in kBuiltInFonts) {
    if (f.$2 == key) return f.$1;
  }
  return '';
}
