import 'package:flutter/material.dart';

import '../app.dart';
import '../core/genre_packs.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'book_info_dialog.dart';
import 'common.dart';

/// 提示词配置弹窗（共用）：资料生成页 / 章节协作页都能调。
/// 保存后由 [onSaved] 回调刷新页面（重新拼请求）。
class PromptConfigDialogs {
  static Future<void> editBookInfo(
    BuildContext context,
    String bookId, {
    required VoidCallback onSaved,
  }) async {
    final state = AppScope.read(context);
    final book = state.bookById(bookId);
    if (book == null) return;
    final res = await Navigator.of(context).push<BookInfoResult>(
      MaterialPageRoute(builder: (_) => BookInfoPage(book: book)),
    );
    if (res == null || !context.mounted) return;
    await state.updateBook(
      book,
      title: res.title,
      channel: res.channel,
      genre: res.genre,
      synopsis: res.synopsis,
      tags: res.tags,
      targetWords: res.targetWords,
      coverPath: res.coverPath,
    );
    if (context.mounted) toast(context, '已保存作品信息');
    onSaved();
  }

  static Future<void> _saveConfig(
    BuildContext context,
    String bookId,
    void Function(PromptConfig c) change,
    String message, {
    required VoidCallback onSaved,
  }) async {
    final state = AppScope.read(context);
    final extras = await state.extras(bookId);
    change(extras.promptConfig);
    await state.saveExtras(bookId);
    if (context.mounted) toast(context, message);
    onSaved();
  }

  static Future<void> editChapterRule(
    BuildContext context,
    String bookId, {
    required VoidCallback onSaved,
  }) async {
    final state = AppScope.read(context);
    final extras = await state.extras(bookId);
    final cfg = extras.promptConfig;
    final words = TextEditingController(text: '${cfg.chapterWords}');
    final req = TextEditingController(text: cfg.chapterRequirement);
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('本章要求'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '对应提示词里的【本章】段：单章目标字数和写作要求；改完写章、审稿的字数检查都会按它来。',
                    style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: words,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '单章目标字数', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: req,
                    minLines: 3,
                    maxLines: null,
                    decoration: const InputDecoration(
                      labelText: '本章写作要求（接在目标字数后面）',
                      isDense: true,
                      alignLabelWithHint: true,
                    ),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setDlg(() => req.text = kDefaultChapterRequirement),
                      child: const Text('恢复默认要求', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final w = int.tryParse(words.text.trim());
                if (w == null || w < 100 || w > 50000) {
                  toast(ctx, '单章目标字数请填 100~50000 之间的数字');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final w = int.tryParse(words.text.trim()) ?? 2200;
    await _saveConfig(context, bookId, (c) {
      c.chapterWords = w;
      c.chapterRequirement = req.text.trim();
    }, '已保存本章要求', onSaved: onSaved);
  }

  static Future<void> editStyleRules(
    BuildContext context,
    String bookId, {
    required VoidCallback onSaved,
  }) async {
    final state = AppScope.read(context);
    final extras = await state.extras(bookId);
    final ctrl = TextEditingController(text: extras.promptConfig.styleRules);
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('文风与硬约束'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '对应提示词里的【文风与硬约束】段，每行一条，可增删改。\n（右上角「文风 / 作者习惯」里的本书专属习惯会另起一条追加在后面。）',
                    style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ctrl,
                    minLines: 8,
                    maxLines: null,
                    decoration: const InputDecoration(
                      hintText: '每行一条约束…',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 12.5, height: 1.6),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setDlg(() => ctrl.text = kDefaultStyleRules),
                      child: const Text('恢复默认规则', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await _saveConfig(context, bookId, (c) => c.styleRules = ctrl.text.trim(),
        '已保存文风与硬约束', onSaved: onSaved);
  }

  static Future<void> editGenrePack(
    BuildContext context,
    String bookId, {
    required VoidCallback onSaved,
  }) async {
    final state = AppScope.read(context);
    final book = state.bookById(bookId);
    final extras = await state.extras(bookId);
    if (book == null || !context.mounted) return;
    final cfg = extras.promptConfig;
    final auto = resolveGenrePack(book);
    var enabled = cfg.genreEnabled;
    final nameCtrl = TextEditingController(
        text: cfg.genreName.trim().isNotEmpty ? cfg.genreName : (auto?.name ?? ''));
    final guideCtrl = TextEditingController(
        text: cfg.genreGuidance.trim().isNotEmpty ? cfg.genreGuidance : (auto?.guidance ?? ''));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('流派要点'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '对应提示词里的【流派要点】段。写章、审稿、细纲、资料生成都会按这里来；可自动匹配、手改或关闭。',
                    style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('注入流派要点', style: TextStyle(fontSize: 13)),
                    value: enabled,
                    activeThumbColor: AppColors.accent,
                    onChanged: (v) => setDlg(() => enabled = v),
                  ),
                  Text('按当前分类/标签自动匹配：${auto?.name ?? '无（没有命中内置流派包）'}',
                      style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '流派名称',
                      hintText: '如：玄幻/仙侠（留空则用自动匹配）',
                      isDense: true,
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: guideCtrl,
                    minLines: 6,
                    maxLines: null,
                    decoration: const InputDecoration(
                      labelText: '流派要点（每行一条；留空则自动匹配）',
                      hintText: '- 力量体系与境界要清楚……',
                      border: OutlineInputBorder(),
                      isDense: true,
                      alignLabelWithHint: true,
                    ),
                    style: const TextStyle(fontSize: 12.5, height: 1.6),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setDlg(() {
                        nameCtrl.text = auto?.name ?? '';
                        guideCtrl.text = auto?.guidance ?? '';
                        enabled = true;
                      }),
                      child: const Text('重置为自动匹配', style: TextStyle(fontSize: 11.5)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await _saveConfig(context, bookId, (c) {
      c.genreEnabled = enabled;
      c.genreName = nameCtrl.text.trim();
      c.genreGuidance = guideCtrl.text.trim();
    }, '已保存流派要点', onSaved: onSaved);
  }
}
