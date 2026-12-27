/// 应用版本与构建号。版本由 tool/bump_version.py 每次发版自增（1.1.1 → 1.1.2 …）。
/// 构建号来自 --dart-define=INKWELL_BUILD，两个参数都在打包命令里自动注入。
const String appVersion = String.fromEnvironment('INKWELL_VERSION', defaultValue: '1.1.1');
const String appBuild = String.fromEnvironment('INKWELL_BUILD', defaultValue: '');

String get appVersionLabel => appBuild.isEmpty ? appVersion : '$appVersion ($appBuild)';
