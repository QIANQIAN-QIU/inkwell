import 'dart:io';

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// 页面大标题区。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.padding = const EdgeInsets.fromLTRB(22, 22, 22, 12),
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: AppColors.ink,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // 外层滚动、内层居中。用 LayoutBuilder 拿到可用高度，
    // 内容不足时把它撑满并垂直居中；真放不下（小屏 / 大字体）时照常滚动。
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxH = constraints.maxHeight;
        final body = ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 66,
                height: 66,
                decoration: const BoxDecoration(
                  color: AppColors.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 30, color: AppColors.accent),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (description != null) ...[
                const SizedBox(height: 8),
                Text(
                  description!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.inkSoft,
                    height: 1.6,
                  ),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 20), action!],
            ],
          ),
        );

        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: maxH.isFinite
              ? ConstrainedBox(
                  constraints: BoxConstraints(minHeight: (maxH - 48).clamp(0, double.infinity)),
                  child: Center(child: body),
                )
              : Center(child: body),
        );
      },
    );
  }
}

/// 用书名的第一个字 + 种子色生成封面，无需图片资源。
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.title,
    required this.seed,
    this.width = 116,
    this.radius = 8,
    this.showSpine = true,
    this.imagePath = '',
  });

  final String title;
  final int seed;
  final double width;
  final double radius;
  final bool showSpine;

  /// 自定义封面图片。空或文件不存在时回落到渐变封面。
  final String imagePath;

  @override
  Widget build(BuildContext context) {
    final hue = (seed % 360).abs().toDouble();
    final c1 = HSLColor.fromAHSL(1, hue, 0.28, 0.42).toColor();
    final c2 = HSLColor.fromAHSL(1, (hue + 26) % 360, 0.32, 0.26).toColor();
    final first = title.trim().isEmpty
        ? '书'
        : String.fromCharCode(title.trim().runes.first);

    if (imagePath.trim().isNotEmpty) {
      final file = File(imagePath.trim());
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Image.file(
            file,
            width: width,
            height: width * 1.38,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => SizedBox(width: width, height: width * 1.38),
          ),
        );
      }
    }

    return Container(
      width: width,
      height: width * 1.38,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c1, c2],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          if (showSpine)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: width * 0.07,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.horizontal(
                    left: Radius.circular(radius),
                  ),
                ),
              ),
            ),
          Positioned(
            left: width * 0.12,
            right: width * 0.12,
            top: width * 0.14,
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.28),
            ),
          ),
          Center(
            child: Text(
              first,
              style: TextStyle(
                fontSize: width * 0.34,
                color: Colors.white.withValues(alpha: 0.92),
                fontWeight: FontWeight.w300,
                height: 1,
              ),
            ),
          ),
          Positioned(
            left: width * 0.12,
            right: width * 0.12,
            bottom: width * 0.12,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: width * 0.085,
                color: Colors.white.withValues(alpha: 0.78),
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 统一的文本输入对话框。
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? hint,
  String initial = '',
  int maxLines = 1,
  String confirm = '确定',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: TextField(
          controller: controller,
          autofocus: true,
          maxLines: maxLines,
          minLines: maxLines > 1 ? 3 : 1,
          decoration: InputDecoration(hintText: hint ?? ''),
          onSubmitted: maxLines == 1 ? (v) => Navigator.pop(ctx, v) : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          child: Text(confirm),
        ),
      ],
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirm = '确定',
  bool danger = false,
  String? preview,
  String previewLabel = '查看正文预览',
}) async {
  final hasPreview = preview != null && preview.trim().isNotEmpty;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: (message == null && !hasPreview)
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (message != null) Text(message),
                    if (hasPreview) ...[
                      if (message != null) const SizedBox(height: 8),
                      Theme(
                        data: Theme.of(ctx).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(bottom: 4),
                          dense: true,
                          title: Text(
                            previewLabel,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.accent,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(maxHeight: 260),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.paper,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppColors.line, width: 0.7),
                              ),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  preview,
                                  style: const TextStyle(fontSize: 12.5, height: 1.7),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(
            foregroundColor: danger ? AppColors.danger : AppColors.accent,
          ),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return r ?? false;
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
}

/// 首页的「继续写作」条。
class ContinueBar extends StatelessWidget {
  const ContinueBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.line, width: 0.8),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.edit_note,
                  color: AppColors.accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              trailing ??
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.inkSoft,
                    size: 20,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class TagDot extends StatelessWidget {
  const TagDot({
    super.key,
    required this.label,
    this.color = AppColors.accentSoft,
    this.textColor = AppColors.accent,
  });

  final String label;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, color: textColor, height: 1.4),
      ),
    );
  }
}

/// 桌面上把内容收进一个最大宽度，避免一行字横扫 1920 像素。
/// 移动端宽度本来就小，等于不生效。
class PageWidth extends StatelessWidget {
  const PageWidth({super.key, required this.child, this.maxWidth = 1120});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (w <= maxWidth) return child;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: maxWidth, child: child),
        );
      },
    );
  }
}

/// 底部弹层里的一格：图标 + 文字。
class SheetItem {
  const SheetItem(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// 两列图标网格，对齐原版「更多 / 编辑书籍」弹层的排版。
class SheetGrid extends StatelessWidget {
  const SheetGrid({super.key, required this.items, this.cellHeight = 54});

  final List<SheetItem> items;
  final double cellHeight;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      if (i > 0) {
        rows.add(const Divider(height: 0.7, thickness: 0.7, color: AppColors.line));
      }
      rows.add(
        SizedBox(
          height: cellHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _cell(items[i])),
              Container(width: 0.7, color: AppColors.line),
              Expanded(
                child: i + 1 < items.length ? _cell(items[i + 1]) : const SizedBox(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _cell(SheetItem item) {
    return InkWell(
      onTap: item.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(item.icon, size: 19, color: AppColors.ink),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                item.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: AppColors.ink, height: 1.25),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
