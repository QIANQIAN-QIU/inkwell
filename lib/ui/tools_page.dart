
import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import 'common.dart';
import 'editor_page.dart';
import 'sensitive_page.dart';

class ToolsPage extends StatelessWidget {
  const ToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: PageWidth(
          child: ListView(
          padding: const EdgeInsets.only(bottom: 90),
          children: [
            const PageHeader(title: '工具', subtitle: '卡住的时候，用点别的办法'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                children: [
                  _ToolCard(
                    icon: Icons.fact_check_outlined,
                    title: '文本体检',
                    subtitle: '空章、重复标点、超长段落、半角标点混用',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CheckupPage())),
                  ),
                  _ToolCard(
                    icon: Icons.gpp_maybe_outlined,
                    title: '敏感词管理',
                    subtitle: '自己维护词表，一行一个词',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SensitivePage())),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 20, color: AppColors.accent),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(subtitle, style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- 文本体检 ----------------

class _Issue {
  final String bookTitle;
  final String chapterTitle;
  final String bookId;
  final String chapterId;
  final String type;
  final String detail;
  _Issue(this.bookTitle, this.chapterTitle, this.bookId, this.chapterId, this.type, this.detail);
}

class CheckupPage extends StatefulWidget {
  const CheckupPage({super.key});

  @override
  State<CheckupPage> createState() => _CheckupPageState();
}

class _CheckupPageState extends State<CheckupPage> {
  bool _running = false;
  bool _done = false;
  List<_Issue> _issues = [];
  String? _bookId;

  Future<void> _run() async {
    final state = AppScope.read(context);
    setState(() {
      _running = true;
      _issues = [];
    });
    final issues = <_Issue>[];
    final books = _bookId == null
        ? state.books
        : state.books.where((b) => b.id == _bookId).toList();
    for (final book in books) {
      for (final v in book.volumes) {
        for (final c in v.chapters) {
          final body = (await state.loadBody(book.id, c.id)).trim();
          if (body.isEmpty) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '空章节', '正文为空'));
            continue;
          }
          if (body.length < 300) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '过短', '仅 ${body.length} 字，可能没写完'));
          }
          final dupPunct = RegExp(r'([，。！？、])\1{1,}').allMatches(body).length;
          if (dupPunct > 0) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '重复标点', '$dupPunct 处连续标点'));
          }
          if (body.contains('\n\n\n')) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '空行过多', '存在连续 3 行以上空白'));
          }
          final halfPunct = RegExp(r'[\u4e00-\u9fa5][,\.\?\!]').allMatches(body).length;
          if (halfPunct > 2) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '半角标点', '$halfPunct 处中文里混用了半角标点'));
          }
          final longPara = body
              .split('\n')
              .where((p) => p.trim().length > 400)
              .length;
          if (longPara > 0) {
            issues.add(_Issue(book.title, c.title, book.id, c.id, '段落过长', '$longPara 段超过 400 字'));
          }
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _issues = issues;
      _running = false;
      _done = true;
    });
  }

  String _bookTitle(BuildContext context) {
    if (_bookId == null) return '全部作品';
    final state = AppScope.of(context);
    for (final b in state.books) {
      if (b.id == _bookId) return b.title;
    }
    return '全部作品';
  }

  Future<void> _pickBook() async {
    final state = AppScope.read(context);
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.paper,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('选择书籍', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.all_inbox_outlined, size: 19),
              title: const Text('全部作品'),
              trailing: _bookId == null
                  ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                  : null,
              onTap: () => Navigator.pop(ctx, '__all__'),
            ),
            for (final b in state.books)
              ListTile(
                leading: const Icon(Icons.menu_book_outlined, size: 19),
                title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${b.chapterCount} 章',
                    style: const TextStyle(fontSize: 10.5)),
                trailing: _bookId == b.id
                    ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, b.id),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _bookId = picked == '__all__' ? null : picked;
      _done = false;
      _issues = [];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('文本体检')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 6, 22, 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _pickBook,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.line, width: 0.7),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.menu_book_outlined, size: 17, color: AppColors.accent),
                    const SizedBox(width: 8),
                    Text(_bookTitle(context),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    const Text('切换', style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                    const Icon(Icons.chevron_right, size: 17, color: AppColors.inkSoft),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '在导出投稿前跑一遍：空章、过短、重复标点、半角标点、超长段落。',
                    style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft, height: 1.6),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(
                  onPressed: _running ? null : _run,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  child: Text(_running ? '检查中' : (_done ? '重新检查' : '开始检查')),
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: !_done
                ? const EmptyState(icon: Icons.fact_check_outlined, title: '还没检查', description: '点右侧「开始检查」')
                : _issues.isEmpty
                    ? const EmptyState(
                        icon: Icons.check_circle_outline,
                        title: '没发现问题',
                        description: '格式干净，可以去投稿了。',
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: _issues.length,
                        itemBuilder: (context, i) {
                          final it = _issues[i];
                          return ListTile(
                            dense: true,
                            leading: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.accentSoft,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(it.type, style: const TextStyle(fontSize: 10, color: AppColors.accent)),
                            ),
                            title: Text(it.chapterTitle, style: const TextStyle(fontSize: 13)),
                            subtitle: Text('${it.bookTitle} · ${it.detail}',
                                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                            trailing: const Icon(Icons.chevron_right, size: 16),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => EditorPage(bookId: it.bookId, chapterId: it.chapterId),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
