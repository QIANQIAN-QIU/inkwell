import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'book_page.dart';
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
      floatingActionButton: FloatingActionButton.extended(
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
              SliverToBoxAdapter(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(top: 56),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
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
                      ),
                    ],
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
    return PageHeader(
      title: '书架',
      subtitle: '${state.books.length} 部作品 · 累计 ${shortNumber(totalWords)} 字',
      actions: [
        IconButton(
          tooltip: '搜索正文',
          onPressed: () => openSearch(context),
          icon: const Icon(Icons.search, size: 21),
        ),
        IconButton(
          tooltip: '回收站',
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const TrashPage())),
          icon: const Icon(Icons.delete_outline, size: 21),
        ),
        IconButton(
          tooltip: '同步与备份',
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          icon: const Icon(Icons.cloud_download_outlined, size: 21),
        ),
      ],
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

  Future<void> _createBook(BuildContext context) async {
    final state = AppScope.read(context);
    final result = await showDialog<_NewBookResult>(
      context: context,
      builder: (_) => const _NewBookDialog(),
    );
    if (result == null) return;
    final book = state.createBook(
      title: result.title,
      genre: result.genre,
      synopsis: result.synopsis,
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
              subtitle: Text('${book.genre} · ${book.chapterCount} 章'),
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

class _NewBookResult {
  final String title;
  final String genre;
  final String synopsis;
  _NewBookResult(this.title, this.genre, this.synopsis);
}

class _NewBookDialog extends StatefulWidget {
  const _NewBookDialog();

  @override
  State<_NewBookDialog> createState() => _NewBookDialogState();
}

class _NewBookDialogState extends State<_NewBookDialog> {
  final _title = TextEditingController();
  final _synopsis = TextEditingController();
  String _genre = '玄幻';

  static const _genres = [
    '玄幻',
    '仙侠',
    '都市',
    '历史',
    '科幻',
    '悬疑',
    '言情',
    '游戏',
    '短篇',
    '其他',
  ];

  @override
  void dispose() {
    _title.dispose();
    _synopsis.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建作品'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              decoration: const InputDecoration(hintText: '书名'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _genres
                  .map(
                    (g) => ChoiceChip(
                      label: Text(g),
                      selected: _genre == g,
                      onSelected: (_) => setState(() => _genre = g),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: _genre == g ? Colors.white : AppColors.inkSoft,
                      ),
                      selectedColor: AppColors.accent,
                      showCheckmark: false,
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _synopsis,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(hintText: '一句话简介（可后补）'),
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final t = _title.text.trim();
            if (t.isEmpty) return;
            Navigator.pop(
              context,
              _NewBookResult(t, _genre, _synopsis.text.trim()),
            );
          },
          child: const Text('创建'),
        ),
      ],
    );
  }
}
