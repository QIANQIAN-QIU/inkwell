/// 回车后的缩进处理。
///
/// 抽成纯函数是为了能写测试：之前这段逻辑只在「空行」上补缩进，
/// 正常分段永远不触发，肉眼很难第一时间发现。
({String text, int caret}) indentAfterEnter(
  String text,
  int caret, {
  required bool enabled,
  required bool blankLine,
}) {
  if (!enabled || caret <= 0 || caret > text.length) return (text: text, caret: caret);
  if (text[caret - 1] != '\n') return (text: text, caret: caret);
  final after = caret <= text.length ? text.substring(caret) : '';
  // 新行已经是缩进过的，就别再叠一层
  if (after.startsWith('　　')) return (text: text, caret: caret);
  final indent = blankLine ? '\n　　' : '　　';
  return (
    text: '${text.substring(0, caret)}$indent${text.substring(caret)}',
    caret: caret + indent.length,
  );
}
