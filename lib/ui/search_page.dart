import 'dart:async';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
import 'common.dart';
import 'editor_page.dart';

class _Hit {
  _Hit({
    required this.bookId,
    required this.bookTitle,
    required this.chapterId,
    required this.chapterTitle,
    required this.snippet,
    required this.offset,
  });

  final String bookId;
  final String bookTitle;
  final String chapterId;
  final String chapterTitle;
  final String snippet;
  final int offset;
}

/// 全书搜索：跨作品、跨章节，定位到具体那一句。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.bookId});

  /// 为空表示搜全部作品。
  final String? bookId;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;

  bool _searching = false;
  bool _searched = false;
  String _query = '';
  List<_Hit> _hits = [];
  int _scannedChapters = 0;
  int _totalChapters = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), () => _run(v.trim()));
  }

  Future<void> _run(String q) async {
    if (q.isEmpty) {
      setState(() {
        _hits = [];
        _searched = false;
        _query = '';
        _searching = false;
      });
      return;
    }
    final state = AppScope.read(context);
    final books = widget.bookId == null
        ? state.books
        : [if (state.bookById(widget.bookId!) != null) state.bookById(widget.bookId!)!];

    var total = 0;
    for (final b in books) {
      total += b.chapterCount;
    }

    setState(() {
      _searching = true;
      _searched = true;
      _query = q;
      _hits = [];
      _scannedChapters = 0;
      _totalChapters = total;
    });

    final ql = q.toLowerCase();
    final hits = <_Hit>[];
    var scanned = 0;

    for (final book in books) {
      for (final volume in book.volumes) {
        for (final chapter in volume.chapters) {
          final body = await state.loadBody(book.id, chapter.id);
          scanned++;
          if (body.isNotEmpty) {
            final lower = body.toLowerCase();
            var from = 0;
            var perChapter = 0;
            while (perChapter < 8) {
              final idx = lower.indexOf(ql, from);
              if (idx < 0) break;
              hits.add(_Hit(
                bookId: book.id,
                bookTitle: book.title,
                chapterId: chapter.id,
                chapterTitle: chapter.title,
                snippet: _snippet(body, idx, q.length),
                offset: idx,
              ));
              perChapter++;
              from = idx + q.length;
              if (hits.length >= 400) break;
            }
          }
          if (hits.length >= 400) break;
        }
        if (hits.length >= 400) break;
      }
      if (hits.length >= 400) break;
    }

    if (!mounted || _query != q) return;
    setState(() {
      _hits = hits;
      _scanningDone(scanned);
      _searching = false;
    });
  }

  void _scanningDone(int scanned) => _scannedChapters = scanned;

  String _snippet(String body, int idx, int len) {
    const radius = 34;
    var start = (idx - radius).clamp(0, body.length);
    var end = (idx + len + radius).clamp(0, body.length);
    var text = body.substring(start, end).replaceAll('\n', ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _input,
          focusNode: _focus,
          onChanged: _onChanged,
          style: const TextStyle(fontSize: 14.5),
          decoration: const InputDecoration(
            hintText: '搜索全书内容…',
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: 8),
          ),
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => _run(v.trim()),
        ),
        actions: [
          if (_input.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close, size: 19),
              onPressed: () {
                _input.clear();
                _run('');
              },
            ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (!_searched) {
      return EmptyState(
        icon: Icons.search,
        title: '搜情节、搜人名、搜那句台词',
        description: widget.bookId == null ? '输入关键词，会在所有作品的正文里找。' : '输入关键词，会在本书所有章节里找。',
      );
    }
    if (_searching && _hits.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 14),
            Text('已扫描 $_scannedChapters / $_totalChapters 章',
                style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
          ],
        ),
      );
    }
    if (_hits.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: '没找到「$_query」',
        description: '换个词试试，或者确认这几章是不是还没写。',
      );
    }

    // 按书分组
    final grouped = <String, List<_Hit>>{};
    for (final h in _hits) {
      grouped.putIfAbsent('${h.bookId}|${h.bookTitle}', () => []).add(h);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
          child: Text(
            '共 ${_hits.length} 处匹配 · 扫描 $_totalChapters 章',
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
          ),
        ),
        for (final entry in grouped.entries) ...[
          Container(
            width: double.infinity,
            color: AppColors.accentSoft.withValues(alpha: 0.35),
            padding: const EdgeInsets.fromLTRB(20, 7, 20, 7),
            child: Text(
              entry.key.split('|').last,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.accent),
            ),
          ),
          for (final h in entry.value) _hitTile(h),
        ],
      ],
    );
  }

  Widget _hitTile(_Hit h) {
    return InkWell(
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => EditorPage(
              bookId: h.bookId,
              chapterId: h.chapterId,
              initialQuery: _query,
            ),
          ),
        );
        if (mounted) setState(() {});
      },
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFEFE9DC), width: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.article_outlined, size: 13, color: AppColors.inkSoft),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    h.chapterTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(shortNumber(h.offset), style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
              ],
            ),
            const SizedBox(height: 4),
            _highlight(h.snippet, _query),
          ],
        ),
      ),
    );
  }

  Widget _highlight(String text, String q) {
    final spans = <TextSpan>[];
    final lower = text.toLowerCase();
    final ql = q.toLowerCase();
    var from = 0;
    while (true) {
      final i = lower.indexOf(ql, from);
      if (i < 0) {
        spans.add(TextSpan(text: text.substring(from)));
        break;
      }
      if (i > from) spans.add(TextSpan(text: text.substring(from, i)));
      spans.add(TextSpan(
        text: text.substring(i, i + q.length),
        style: const TextStyle(
          color: AppColors.accent,
          fontWeight: FontWeight.w600,
          backgroundColor: Color(0x1F8A5A3B),
        ),
      ));
      from = i + q.length;
    }
    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: const TextStyle(fontSize: 12.5, height: 1.55, color: AppColors.inkSoft),
        children: spans,
      ),
    );
  }
}

/// 给书架/书页用的搜索入口。
Future<void> openSearch(BuildContext context, {String? bookId}) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => SearchPage(bookId: bookId)),
  );
}
