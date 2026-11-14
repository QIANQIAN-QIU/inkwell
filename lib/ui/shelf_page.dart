import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../core/book_export.dart';
import 'book_info_dialog.dart';
import 'book_page.dart';
import 'editor_page.dart';
import 'import_page.dart';
import 'materials_page.dart';
import 'search_page.dart';
import 'common.dart';
import 'settings_page.dart';
import 'trash_page.dart';

class ShelfPage extends StatefulWidget {
  const ShelfPage({super.key});

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends State<ShelfPage> {
  String _query = '';
  bool _searching = false;
  bool _listMode = true;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final books = state.books;
    final filtered = _query.isEmpty
        ? books
        : books
              .where(
                (b) => b.title.toLowerCase().contains(_query.toLowerCase()),
              )
              .toList();

    return Scaffold(
      backgroundColor: AppColors.paper,
      floatingActionButton: books.isEmpty
          ? null
          : FloatingActionButton.extended(
        onPressed: () => _createBook(context),
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        elevation: 2,
              icon: const Icon(Icons.add, size: 20),
              label: const Text('新建作品', style: TextStyle(fontSize: 13.5)),
            ),
      body: SafeArea(
        child: PageWidth(
          child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _header(context, state)),
            if (books.isNotEmpty)
              SliverToBoxAdapter(child: _continueCard(context, state, books)),
            if (books.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.auto_stories_outlined,
                  title: '书架还是空的',
                  description: '新建一部作品，从第一章开始。\n所有内容都存在本机，随时可备份到云端。',
                  action: FilledButton.icon(
                    onPressed: () => _createBook(context),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('新建作品'),
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 10),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      Text(
                        '全部作品',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${books.length}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const Spacer(),
                      if (_searching)
                        SizedBox(
                          width: 180,
                          height: 34,
                          child: TextField(
                            autofocus: true,
                            style: const TextStyle(fontSize: 13),
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: '搜索书名',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                            ),
                            onChanged: (v) => setState(() => _query = v),
                          ),
                        )
                      else
                        IconButton(
                          onPressed: () => setState(() => _searching = true),
                          icon: const Icon(Icons.search, size: 19),
                          tooltip: '搜索',
                          visualDensity: VisualDensity.compact,
                        ),
                      if (_searching)
                        IconButton(
                          onPressed: () => setState(() {
                            _searching = false;
                            _query = '';
                          }),
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
              ),
              if (_listMode)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 96),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _BookRow(
                        book: filtered[i],
                        onOpen: () => _openBook(context, filtered[i]),
                        onMenu: () => _bookMenuSheet(context, state, filtered[i]),
                      ),
                      childCount: filtered.length,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 96),
                  sliver: SliverLayoutBuilder(
                    builder: (context, constraints) {
                      final w = constraints.crossAxisExtent;
                      final count = (w / 170).floor().clamp(2, 8);
                      return SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: count,
                          mainAxisSpacing: 20,
                          crossAxisSpacing: 18,
                          childAspectRatio: 0.56,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => _BookTile(book: filtered[i]),
                          childCount: filtered.length,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, AppState state) {
    final totalWords = state.books.fold<int>(0, (s, b) => s + b.words);
    final compact = MediaQuery.sizeOf(context).width < 600;
    return PageHeader(
      title: '书架',
      subtitle: '${state.books.length} 部作品 · 累计 ${shortNumber(totalWords)} 字',
      padding: EdgeInsets.fromLTRB(compact ? 18 : 22, compact ? 16 : 22, compact ? 8 : 22, 12),
      actions: [
        IconButton(
          tooltip: '搜索正文',
          onPressed: () => openSearch(context),
          icon: const Icon(Icons.search, size: 21),
          visualDensity: VisualDensity.compact,
        ),
        if (!compact)
          IconButton(
            tooltip: _listMode ? '卡片模式' : '书架模式',
            onPressed: () => setState(() => _listMode = !_listMode),
            icon: Icon(_listMode ? Icons.grid_view : Icons.view_list_outlined, size: 20),
            visualDensity: VisualDensity.compact,
          ),
        if (!compact)
          IconButton(
            tooltip: '写作素材',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MaterialsPage()),
            ),
            icon: const Icon(Icons.local_library_outlined, size: 21),
            visualDensity: VisualDensity.compact,
          ),
        IconButton(
          tooltip: '回收站',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const TrashPage()),
          ),
          icon: const Icon(Icons.delete_outline, size: 21),
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          tooltip: '同步与备份',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SettingsPage()),
          ),
          icon: const Icon(Icons.cloud_download_outlined, size: 21),
          visualDensity: VisualDensity.compact,
        ),
        if (compact)
          IconButton(
            icon: const Icon(Icons.more_horiz, size: 21),
            tooltip: '更多',
            onPressed: () => _openMoreSheet(context, state),
          ),
      ],
    );
  }

  Future<void> _openMoreSheet(BuildContext context, AppState state) async {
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
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text('更多',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              _moreTile(
                ctx,
                icon: _listMode ? Icons.grid_view_rounded : Icons.view_list_rounded,
                title: _listMode ? '卡片模式' : '书架模式',
                subtitle: '切换书籍的展示方式',
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _listMode = !_listMode);
                },
              ),
              _moreTile(
                ctx,
                icon: Icons.local_library_outlined,
                title: '写作素材',
                subtitle: '诗词、成语、好词好句、人物与景物描写',
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const MaterialsPage()),
                  );
                },
              ),
              _moreTile(
                ctx,
                icon: Icons.upload_file_outlined,
                title: '导入书籍',
                subtitle: '从 TXT 导入，自动按章节拆分',
                onTap: () {
                  Navigator.pop(ctx);
                  _pickBookToImport(context, state);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moreTile(
    BuildContext ctx, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                color: AppColors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 19, color: AppColors.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
          ],
        ),
      ),
    );
  }

  Future<void> _pickBookToImport(BuildContext context, AppState state) async {
    if (state.books.isEmpty) {
      toast(context, '先建一本书');
      return;
    }
    final book = await showModalBottomSheet<Book>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('导入到哪本书', style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            ),
            ...state.books.map((b) => ListTile(
                  leading: const Icon(Icons.menu_book_outlined, size: 19),
                  title: Text(b.title),
                  onTap: () => Navigator.pop(ctx, b),
                )),
          ],
        ),
      ),
    );
    if (book == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ImportPage(book: book)),
    );
  }

  Widget _continueCard(BuildContext context, AppState state, List<Book> books) {
    final book = books.first;
    final ch = book.lastChapter;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
      child: ContinueBar(
        title: book.title,
        subtitle: ch == null
            ? '还没有章节，去写第一章'
            : '继续：${ch.title} · ${shortNumber(ch.words)} 字',
        onTap: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => BookPage(bookId: book.id)));
        },
      ),
    );
  }

  void _openBook(BuildContext context, Book book) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => BookPage(bookId: book.id)));
  }

  /// 对齐原版的「编辑书籍」菜单：先说怎么开始写，再说管理和危险操作。
  Future<void> _bookMenuSheet(BuildContext context, AppState state, Book book) async {
    final flat = state.flatChapters(book);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.paper,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text('编辑书籍',
                  style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.edit_outlined, size: 19),
              title: const Text('开始码字'),
              onTap: () {
                Navigator.pop(ctx);
                if (flat.isEmpty) {
                  _openBook(context, book);
                  return;
                }
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => EditorPage(bookId: book.id, chapterId: flat.first.id),
                ));
              },
            ),
            ListTile(
              leading: const Icon(Icons.format_list_bulleted, size: 19),
              title: const Text('章节列表'),
              onTap: () {
                Navigator.pop(ctx);
                _openBook(context, book);
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline, size: 19),
              title: const Text('书籍信息'),
              onTap: () async {
                Navigator.pop(ctx);
                await _editBookInfo(context, state, book);
              },
            ),
            ListTile(
              leading: const Icon(Icons.upload_outlined, size: 19),
              title: const Text('导出本书'),
              onTap: () async {
                Navigator.pop(ctx);
                final file = await exportBookTxt(state, book);
                if (context.mounted) toast(context, '已导出：${file.path}');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, size: 19, color: AppColors.danger),
              title: const Text('删除书籍', style: TextStyle(color: AppColors.danger)),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await confirm(context,
                    title: '删除《${book.title}》？',
                    message: '会移进回收站，30 天内可以恢复。',
                    confirm: '删除',
                    danger: true);
                if (ok) await state.deleteBook(book.id);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, size: 19),
              title: const Text('章节回收站'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrashPage()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.tag, size: 19),
              title: const Text('添加标签'),
              onTap: () async {
                Navigator.pop(ctx);
                await _editTags(context, state, book);
              },
            ),
            const SizedBox(height: 4),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Future<void> _editBookInfo(BuildContext context, AppState state, Book book) async {
    final r = await showBookInfoDialog(context, book: book);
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

  Future<void> _editTags(BuildContext context, AppState state, Book book) async {
    final ctrl = TextEditingController(text: book.tags.join('、'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加标签'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '用顿号分隔，最多 5 个',
            isDense: true,
          ),
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    final tags = ctrl.text
        .split(RegExp(r'[、,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(5)
        .toList();
    await state.updateBook(book, tags: tags);
  }

  Future<void> _createBook(BuildContext context) async {
    final state = AppScope.read(context);
    final result = await showBookInfoDialog(context);
    if (result == null) return;
    final book = state.createBook(
      title: result.title,
      channel: result.channel,
      genre: result.genre,
      synopsis: result.synopsis,
      tags: result.tags,
      targetWords: result.targetWords,
      coverPath: result.coverPath,
    );
    if (!context.mounted) return;
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => BookPage(bookId: book.id)));
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => BookPage(bookId: book.id))),
      onLongPress: () => _menu(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => Center(
                child: BookCover(
                  title: book.title,
                  seed: book.coverSeed,
                  width: c.maxWidth * 0.82,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            book.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${book.chapterCount} 章 · ${shortNumber(book.words)} 字',
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  void _menu(BuildContext context) {
    final state = AppScope.read(context);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                book.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text('${book.chapterCount} 章 · ${shortNumber(book.words)} 字'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('重命名'),
              onTap: () async {
                Navigator.pop(ctx);
                final name = await promptText(
                  context,
                  title: '作品名',
                  initial: book.title,
                );
                if (name != null && name.trim().isNotEmpty) {
                  await state.updateBook(book, title: name.trim());
                }
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: AppColors.danger,
              ),
              title: const Text(
                '删除作品',
                style: TextStyle(color: AppColors.danger),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await confirm(
                  context,
                  title: '删除《${book.title}》？',
                  message: '所有章节与设定都会被删除，无法撤销。建议先做一次备份。',
                  confirm: '删除',
                  danger: true,
                );
                if (ok) await state.deleteBook(book.id);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// 书架列表模式的一行：封面 + 书名 + 最近章节 + 更新时间 + 更多。
class _BookRow extends StatelessWidget {
  const _BookRow({required this.book, required this.onOpen, required this.onMenu});

  final Book book;
  final VoidCallback onOpen;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final last = book.lastChapter;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BookCover(
                title: book.title,
                seed: book.coverSeed,
                width: 62,
                radius: 5,
                imagePath: book.coverPath,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      last == null ? '还没有章节' : '${last.title} · ${last.words} 字',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${book.updatedAt.year}-${book.updatedAt.month.toString().padLeft(2, '0')}-'
                      '${book.updatedAt.day.toString().padLeft(2, '0')} '
                      '${book.updatedAt.hour.toString().padLeft(2, '0')}:'
                      '${book.updatedAt.minute.toString().padLeft(2, '0')} 更新',
                      style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                    ),
                    if (book.tags.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(book.tags.map((e) => '#$e').join(' '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, color: AppColors.accent)),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.more_horiz, size: 19),
                onPressed: onMenu,
                visualDensity: VisualDensity.compact,
                color: AppColors.inkSoft,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
