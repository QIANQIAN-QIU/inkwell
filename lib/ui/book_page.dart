import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/book_export.dart';
import '../core/wordcount.dart';
import '../data/store.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_collab_tab.dart';
import 'ai_export_tab.dart';
import 'ai_revision_page.dart';
import 'ai_tools_pages.dart';
import 'book_info_dialog.dart';
import 'book_tabs.dart';
import 'common.dart';
import 'editor_page.dart';
import 'import_page.dart';
import 'search_page.dart';

class BookPage extends StatefulWidget {
  const BookPage({super.key, required this.bookId, this.initialTab = 0});

  final String bookId;

  /// 0 目录 / 1 大纲 / 2 人物 / 3 设定 / 4 随笔 / 5 标注修订 / 6 AI 助写 / 7 AI 协作
  final int initialTab;

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs =
      TabController(length: 8, vsync: this, initialIndex: widget.initialTab.clamp(0, 7));

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final book = state.bookById(widget.bookId);
    if (book == null) {
      return const Scaffold(body: Center(child: Text('作品不存在')));
    }

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(book.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'AI 协作',
            icon: const Icon(Icons.auto_awesome_outlined, size: 20),
            onPressed: () => _tabs.animateTo(7),
          ),
          IconButton(
            tooltip: '在本书内搜索',
            icon: const Icon(Icons.search, size: 20),
            onPressed: () => openSearch(context, bookId: book.id),
          ),
          IconButton(
            tooltip: '导出',
            icon: const Icon(Icons.ios_share, size: 20),
            onPressed: () => _export(context, state, book),
          ),
          IconButton(
            tooltip: '作品信息',
            icon: const Icon(Icons.more_horiz, size: 22),
            onPressed: () => _bookMenu(context, state, book),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: AppColors.accent,
          unselectedLabelColor: AppColors.inkSoft,
          indicatorColor: AppColors.accent,
          indicatorSize: TabBarIndicatorSize.label,
          labelStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(fontSize: 13.5),
          tabs: const [
            Tab(text: '目录'),
            Tab(text: '大纲'),
            Tab(text: '人物'),
            Tab(text: '设定'),
            Tab(text: '随笔'),
            Tab(text: '标注修订'),
            Tab(text: 'AI助写'),
            Tab(text: 'AI协作'),
          ],
        ),
      ),
      body: Column(
        children: [
          _BookHeader(book: book),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _CatalogTab(book: book),
                OutlineTab(book: book),
                CharactersTab(book: book),
                WorldTab(book: book),
                NotesTab(book: book),
                AiRevisionTab(book: book),
                AiExportTab(book: book),
                AiCollabTab(book: book),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context, AppState state, Book book) async {
    var withSynopsis = book.synopsis.isNotEmpty;
    var withVolumes = book.volumes.length > 1;
    var blankBetween = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('导出全书'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('共 ${book.volumes.length} 卷 / ${book.chapterCount} 章 · ${groupDigits(book.words)} 字',
                    style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含作品简介', style: TextStyle(fontSize: 13)),
                  value: withSynopsis,
                  activeThumbColor: AppColors.accent,
                  onChanged: (v) => setLocal(() => withSynopsis = v),
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('包含卷名', style: TextStyle(fontSize: 13)),
                  value: withVolumes,
                  activeThumbColor: AppColors.accent,
                  onChanged: (v) => setLocal(() => withVolumes = v),
                ),
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('章节之间空一行', style: TextStyle(fontSize: 13)),
                  value: blankBetween,
                  activeThumbColor: AppColors.accent,
                  onChanged: (v) => setLocal(() => blankBetween = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('导出')),
          ],
        ),
      ),
    );
    if (ok != true) return;

    final uri = await exportBookTxt(
      state,
      book,
      withSynopsis: withSynopsis,
      withVolumes: withVolumes,
      blankBetween: blankBetween,
    );
    if (!context.mounted || uri == null) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出完成'),
        content: SelectableText('文件已生成：\n$uri'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好')),
        ],
      ),
    );
  }



  void _bookMenu(BuildContext context, AppState state, Book book) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('编辑作品信息'),
              onTap: () async {
                Navigator.pop(ctx);
                await _editBookInfo(context, state, book);
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_box_outlined),
              title: const Text('新建卷'),
              onTap: () async {
                Navigator.pop(ctx);
                final name = await promptText(context, title: '新卷名称', hint: '第${cnNum(book.volumes.length + 1)}卷');
                if (name != null && name.trim().isNotEmpty) {
                  state.addVolume(book.id, name.trim());
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('导入 TXT'),
              subtitle: const Text('按章节标题自动拆分，导进指定卷'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => ImportPage(book: book)),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('打开数据目录'),
              subtitle: Text(Store.root.path, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11)),
              onTap: () {
                Navigator.pop(ctx);
                if (Platform.isWindows) {
                  Process.run('explorer', [Store.root.path]);
                } else {
                  toast(context, '数据目录：${Store.root.path}');
                }
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('删除作品', style: TextStyle(color: AppColors.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await confirm(context,
                    title: '删除《${book.title}》？', message: '此操作不可撤销。', confirm: '删除', danger: true);
                if (ok) {
                  await state.deleteBook(book.id);
                  if (context.mounted) Navigator.pop(context);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editBookInfo(BuildContext context, AppState state, Book book) async {
    final r = await Navigator.of(context).push<BookInfoResult>(
      MaterialPageRoute(builder: (_) => BookInfoPage(book: book)),
    );
    if (r == null) return;
    await state.updateBook(
      book,
      title: r.title,
      channel: r.channel,
      genre: r.genre,
      synopsis: r.synopsis,
      tags: r.tags,
      targetWords: r.targetWords,
      coverPath: r.coverPath,
    );
  }


}

class _BookHeader extends StatelessWidget {
  const _BookHeader({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 16),
      color: AppColors.paper,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BookCover(title: book.title, seed: book.coverSeed, width: 64, radius: 6, imagePath: book.coverPath),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TagDot(label: '${book.volumes.length} 卷'),
                    const SizedBox(width: 6),
                    Text('${book.chapterCount} 章 · ${shortNumber(book.words)} 字',
                        style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                  ],
                ),
                if (book.tags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Wrap(
                      spacing: 4,
                      children: book.tags
                          .map((t) => Text('#$t',
                              style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)))
                          .toList(),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  book.synopsis.isEmpty ? '还没有简介' : book.synopsis,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: book.synopsis.isEmpty ? AppColors.inkSoft.withValues(alpha: 0.6) : AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.text_fields, size: 13, color: AppColors.inkSoft),
                    const SizedBox(width: 4),
                    Text('${groupDigits(book.words)} 字',
                        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    const SizedBox(width: 12),
                    Text('更新于 ${_ago(book.updatedAt)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                  ],
                ),
                if (book.targetWords > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: book.targetProgress,
                            minHeight: 4,
                            backgroundColor: AppColors.line,
                            valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '目标 ${groupDigits(book.targetWords)} · ${(book.targetProgress * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: () => _continue(context),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accentSoft,
              foregroundColor: AppColors.accent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            icon: const Icon(Icons.play_arrow_rounded, size: 17),
            label: const Text('继续', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  void _continue(BuildContext context) {
    final ch = book.lastChapter;
    final volume = book.volumes.where((v) => v.chapters.isNotEmpty).toList();
    final target = ch ?? (volume.isNotEmpty ? volume.first.chapters.first : null);
    if (target == null) {
      toast(context, '还没有章节，先在下方新建一章');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => EditorPage(bookId: book.id, chapterId: target.id)),
    );
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    if (d.inDays < 30) return '${d.inDays} 天前';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}

class _CatalogTab extends StatefulWidget {
  const _CatalogTab({required this.book});

  final Book book;

  @override
  State<_CatalogTab> createState() => _CatalogTabState();
}

class _CatalogTabState extends State<_CatalogTab> {
  final Map<String, bool> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final book = state.bookById(widget.book.id) ?? widget.book;

    if (book.volumes.isEmpty) {
      // 不能在 build 期间改状态（会触发 notifyListeners 重入），推到帧后补一个默认卷
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (book.volumes.isEmpty) state.addVolume(book.id, '第一卷');
      });
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (book.volumes.every((v) => v.chapters.isEmpty)) {
      return EmptyState(
        icon: Icons.edit_document,
        title: '开始第一章',
        description: '可以自己新建章节直接写；也可以让 AI 按简介生成人物、设定和分章细纲，并自动创建章节。',
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              onPressed: () => _newChapter(context, state, book, book.volumes.first.id),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新建章节'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => AiBookSetupPage(bookId: book.id)),
                );
                if (!context.mounted) return;
                if (saved == true) toast(context, '已写入生成的资料和章节');
              },
              icon: const Icon(Icons.auto_awesome_outlined, size: 17),
              label: const Text('用 AI 开书（自动建章 + 细纲）'),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 90),
      itemCount: book.volumes.length,
      itemBuilder: (context, vi) {
        final v = book.volumes[vi];
        final collapsed = _collapsed[v.id] == true;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _collapsed[v.id] = !collapsed),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
                child: Row(
                  children: [
                    Icon(collapsed ? Icons.chevron_right : Icons.expand_more,
                        size: 18, color: AppColors.inkSoft),
                    const SizedBox(width: 4),
                    Text(v.title,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
                    const SizedBox(width: 8),
                    Text('${v.chapters.length} 章 · ${shortNumber(v.words)} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                    const Spacer(),
                    IconButton(
                      tooltip: '在本卷新建章节',
                      onPressed: () => _newChapter(context, state, book, v.id),
                      icon: const Icon(Icons.add, size: 18),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      tooltip: '卷操作',
                      onPressed: () => _volumeMenu(context, state, book, v),
                      icon: const Icon(Icons.more_vert, size: 17),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
            ),
            if (!collapsed)
              ...v.chapters.asMap().entries.map((e) => _chapterTile(context, state, book, v, e.value, e.key)),
          ],
        );
      },
    );
  }

  Future<void> _volumeMenu(
      BuildContext context, AppState state, Book book, Volume volume) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: Text(volume.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text('${volume.chapters.length} 章 · ${shortNumber(volume.words)} 字',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: AppColors.accentSoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.drive_file_rename_outline,
                      size: 19, color: AppColors.accent),
                ),
                title: const Text('重命名卷', style: TextStyle(fontSize: 14)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final n = await promptText(context, title: '卷名', initial: volume.title);
                  if (n != null && n.trim().isNotEmpty) {
                    await state.renameVolume(book.id, volume.id, n.trim());
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.delete_outline, size: 19, color: AppColors.danger),
                ),
                title: const Text('删除卷',
                    style: TextStyle(fontSize: 14, color: AppColors.danger)),
                subtitle: const Text('该卷下所有章节都会被删除',
                    style: TextStyle(fontSize: 10.5)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final ok = await confirm(context,
                      title: '删除「${volume.title}」？',
                      message: '该卷下所有章节都会被删除。',
                      danger: true);
                  if (ok) await state.deleteVolume(book.id, volume.id);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chapterTile(BuildContext context, AppState state, Book book, Volume volume, ChapterMeta ch, int index) {
    return InkWell(
      onTap: () async {
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => EditorPage(bookId: book.id, chapterId: ch.id)));
        if (mounted) setState(() {});
      },
      onLongPress: () => _chapterMenu(context, state, book, volume, ch, index),
      child: Container(
        padding: const EdgeInsets.fromLTRB(44, 11, 18, 11),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFEFE9DC), width: 0.6)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 26,
              child: Text('${index + 1}', style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            ),
            Expanded(
              child: Text(
                ch.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: ch.status == 'done' ? AppColors.inkSoft : AppColors.ink,
                  fontWeight: ch.starred ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            if (ch.starred) const Icon(Icons.star, size: 12, color: AppColors.accent),
            const SizedBox(width: 6),
            Text(
              ch.words == 0 ? '空' : shortNumber(ch.words),
              style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
            ),
            const SizedBox(width: 8),
            Icon(
              ch.status == 'done' ? Icons.check_circle : Icons.edit_outlined,
              size: 13,
              color: ch.status == 'done' ? AppColors.ok : const Color(0xFFC9C0B0),
            ),
          ],
        ),
      ),
    );
  }

  void _chapterMenu(BuildContext context, AppState state, Book book, Volume volume, ChapterMeta ch, int index) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(ch.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${ch.words} 字'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('重命名'),
              onTap: () async {
                Navigator.pop(ctx);
                final n = await promptText(context, title: '章节名', initial: ch.title);
                if (n != null && n.trim().isNotEmpty) {
                  await state.renameChapter(book, ch.id, n.trim());
                }
              },
            ),
            ListTile(
              leading: Icon(ch.status == 'done' ? Icons.edit_outlined : Icons.check_circle_outline),
              title: Text(ch.status == 'done' ? '标记为未完成' : '标记为已完成'),
              onTap: () async {
                Navigator.pop(ctx);
                ch.status = ch.status == 'done' ? 'draft' : 'done';
                await state.updateBook(book);
              },
            ),
            ListTile(
              leading: const Icon(Icons.star_border),
              title: const Text('重点章节标记'),
              onTap: () async {
                Navigator.pop(ctx);
                ch.starred = !ch.starred;
                await state.updateBook(book);
              },
            ),
            ListTile(
              leading: const Icon(Icons.swap_vert),
              title: const Text('拖动排序'),
              onTap: () {
                Navigator.pop(ctx);
                _reorderSheet(context, state, book, volume);
              },
            ),
            ListTile(
              leading: const Icon(Icons.arrow_upward),
              title: const Text('上移'),
              onTap: () async {
                Navigator.pop(ctx);
                await state.moveChapter(book, ch.id, -1);
              },
            ),
            ListTile(
              leading: const Icon(Icons.arrow_downward),
              title: const Text('下移'),
              onTap: () async {
                Navigator.pop(ctx);
                await state.moveChapter(book, ch.id, 1);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('删除章节', style: TextStyle(color: AppColors.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await confirm(context,
                    title: '删除「${ch.title}」？', message: '正文会一并删除。', confirm: '删除', danger: true);
                if (ok) await state.deleteChapter(book, ch.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _reorderSheet(
      BuildContext context, AppState state, Book book, Volume volume) async {
    final ids = volume.chapters.map((e) => e.id).toList();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 480,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
                child: Row(
                  children: [
                    const Icon(Icons.swap_vert, size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    Text('调整《${volume.title}》章节顺序',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('完成')),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: StatefulBuilder(
                  builder: (ctx, setLocal) => ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                    itemCount: ids.length,
                    onReorder: (oldIndex, newIndex) async {
                      setLocal(() {
                        if (newIndex > oldIndex) newIndex -= 1;
                        final id = ids.removeAt(oldIndex);
                        ids.insert(newIndex, id);
                      });
                      await state.reorderChapters(book, volume.id, oldIndex, newIndex);
                    },
                    itemBuilder: (ctx, i) {
                      final ch = volume.chapters.firstWhere((e) => e.id == ids[i]);
                      return Container(
                        key: ValueKey(ids[i]),
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: AppColors.line, width: 0.7),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.drag_indicator, size: 17, color: AppColors.inkSoft),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(ch.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13)),
                            ),
                            Text('${ch.words} 字',
                                style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _newChapter(BuildContext context, AppState state, Book book, String volumeId) async {
    final vol = book.volumes.firstWhere((v) => v.id == volumeId);
    final suggested = '第${cnNum(vol.chapters.length + 1)}章';
    final name = await promptText(context, title: '新建章节', initial: suggested, hint: suggested);
    if (name == null) return;
    final ch = state.addChapter(book.id, volumeId, title: name.trim().isEmpty ? suggested : name.trim());
    if (!context.mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => EditorPage(bookId: book.id, chapterId: ch.id)));
    if (mounted) setState(() {});
  }
}
