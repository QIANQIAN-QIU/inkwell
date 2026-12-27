import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/ai_bridge.dart';
import '../core/chapter_binding.dart';
import '../core/book_export.dart';
import '../core/genre_packs.dart';
import '../core/quality_check.dart';
import '../core/theme.dart';
import '../core/workflow.dart';
import '../core/wordcount.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_run_helper.dart';
import 'ai_tools_pages.dart';
import 'ai_vault_pages.dart';
import 'book_info_dialog.dart';
import 'common.dart';
import 'editor_page.dart';

/// AI 协作的七种模式（底部弹层里用图标 + 说明展示，顶栏显示当前模式）。
class _CollabMode {
  final int value;
  final IconData icon;
  final String title;
  final String subtitle;
  const _CollabMode(this.value, this.icon, this.title, this.subtitle);
}

const _collabModes = <_CollabMode>[
  _CollabMode(0, Icons.auto_awesome_outlined, '章节协作', '导出整章请求，把 AI 返回的正文和追踪写回来'),
  _CollabMode(1, Icons.track_changes_outlined, '追踪总览', '角色当前状态、伏笔、时间线与逐章速记'),
  _CollabMode(2, Icons.rate_review_outlined, '审稿改写', '去 AI 味、改稿并写回本章，附审稿意见'),
  _CollabMode(3, Icons.account_tree_outlined, '细纲生成', '按章生成七要素细纲'),
  _CollabMode(4, Icons.inventory_2_outlined, '资料生成', '补人物卡、设定与前几章细纲'),
  _CollabMode(5, Icons.content_cut_outlined, '拆文分析', '拆卖点、结构、人物与可复用技法'),
  _CollabMode(6, Icons.checklist_rtl_outlined, '开书流程', '作品信息 → 人物设定 → 分章细纲 → 正文 → 审稿，一步步跑完'),
  _CollabMode(7, Icons.folder_open_outlined, '产出库', 'AI 返回的正文、追踪、审稿、细纲、伏笔等按文件夹收着，点开都能改'),
];

/// AI 协作：不联网的「导出给 AI 的内容 → 粘贴 AI 返回的 JSON → 写回正文并更新追踪」。
class AiCollabTab extends StatefulWidget {
  const AiCollabTab({super.key, required this.book});

  final Book book;

  @override
  State<AiCollabTab> createState() => _AiCollabTabState();
}

class _AiCollabTabState extends State<AiCollabTab> {
  BookExtras? _extras;
  int _mode = 0;
  int _chapterFilter = 0; // 0 全部 / 1 未写正文 / 2 未追踪

  _CollabMode get _currentMode => _collabModes.firstWhere((m) => m.value == _mode);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final e = await AppScope.read(context).extras(widget.book.id);
    if (mounted) setState(() => _extras = e);
  }

  List<ChapterMeta> get _orderedChapters {
    final out = <ChapterMeta>[];
    for (final v in widget.book.volumes) {
      out.addAll(v.chapters);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final extras = _extras;
    if (extras == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 4),
          child: Row(
            children: [
              Material(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _openModeSheet,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 7, 7, 7),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_currentMode.icon, size: 17, color: AppColors.accent),
                        const SizedBox(width: 6),
                        Text(
                          _currentMode.title,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        const Icon(Icons.expand_more, size: 18, color: AppColors.inkSoft),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${widget.book.chapterCount} 章 · 已追踪 ${extras.tracks.length} 章 · 未回收伏笔 ${extras.foreshadows.where((f) => !f.resolved).length} 条',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                ),
              ),
              IconButton(
                tooltip: '本书文风 / 作者习惯',
                onPressed: _editStyleNote,
                icon: const Icon(Icons.tune, size: 19, color: AppColors.inkSoft),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_mode) {
            0 => _chapterList(extras),
            1 => _trackingOverview(extras),
            2 => _reviewList(extras),
            3 => _outlineList(extras),
            4 => _setupView(extras),
            5 => _deconstructView(extras),
            6 => _workflowView(extras),
            _ => AiVaultView(bookId: widget.book.id, onChanged: _load),
          },
        ),
      ],
    );
  }

  Future<void> _openModeSheet() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              const Text('AI 协作', style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft)),
              const SizedBox(height: 4),
              for (final m in _collabModes)
                ListTile(
                  dense: true,
                  leading: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: m.value == _mode ? AppColors.accentSoft : AppColors.surface,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Icon(
                      m.icon,
                      size: 18,
                      color: m.value == _mode ? AppColors.accent : AppColors.inkSoft,
                    ),
                  ),
                  title: Text(
                    m.title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: m.value == _mode ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  subtitle: Text(
                    m.subtitle,
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                  ),
                  trailing: m.value == _mode
                      ? const Icon(Icons.check, size: 18, color: AppColors.accent)
                      : null,
                  onTap: () => Navigator.pop(ctx, m.value),
                ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _mode = picked);
  }

  Future<void> _openExchange(ChapterMeta c) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AiExchangePage(bookId: widget.book.id, chapterId: c.id),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      final chapters = _orderedChapters;
      final idx = chapters.indexWhere((e) => e.id == c.id);
      final next = idx >= 0 && idx + 1 < chapters.length ? chapters[idx + 1] : null;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('已写入《${c.title}》'),
            duration: const Duration(seconds: 6),
            action: next == null
                ? null
                : SnackBarAction(
                    label: '写下一章',
                    onPressed: () {
                      if (mounted) _openExchange(next);
                    },
                  ),
          ),
        );
      _load();
    } else {
      _load();
    }
  }

  Future<void> _openVaultPage(Widget page) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => page),
    );
    if (!mounted) return;
    if (saved == true) toast(context, '已保存修改');
    _load();
  }

  Future<void> _editStyleNote() async {
    final extras = _extras;
    if (extras == null) return;
    final ctrl = TextEditingController(text: extras.styleNote);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('本书文风 / 作者习惯'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '会一起发给 AI（写章、审稿改写、细纲生成都用）。可写视角、口吻、口癖、引号习惯、禁用词、每段句数上限等。',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                minLines: 4,
                maxLines: null,
                decoration: const InputDecoration(
                  hintText: '例如：第三人称限知（程野视角）；短句冷硬；对话用中文双引号；少用“仿佛/似乎”；每段不超过两句。',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 13, height: 1.6),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    extras.styleNote = ctrl.text.trim();
    await AppScope.read(context).saveExtras(widget.book.id);
    if (mounted) {
      toast(context, '已保存文风 / 作者习惯');
      _load();
    }
  }

  Widget _reviewRow(BookExtras extras, ChapterMeta c) {
    final r = extras.reviews[c.id];
    final sub = r == null
        ? '${c.words} 字 · 还没审稿'
        : '上次审稿 ${r.issues.length} 条意见 · 点进去再审或查看';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final saved = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => AiReviewPage(bookId: widget.book.id, chapterId: c.id),
              ),
            );
            if (!mounted) return;
            if (saved == true) toast(context, '已写入改写后的正文和审稿意见');
            _load();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5)),
                      const SizedBox(height: 3),
                      Text(
                        sub,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: r != null ? AppColors.accent : AppColors.inkSoft,
                        ),
                      ),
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

  Widget _reviewList(BookExtras extras) {
    if (widget.book.volumes.isEmpty) {
      return const EmptyState(
        icon: Icons.rate_review_outlined,
        title: '还没有章节',
        description: '先在「目录」里建章节，再来做审稿和去 AI 味改写。',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '选一章做审稿 / 去 AI 味改写：导出本章正文与审稿要求，把 AI 返回的 JSON 粘回来，'
          '改写后的正文写回本章并记下审稿意见。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 10),
        for (final v in widget.book.volumes) ...[
          if (v.title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
              child: Text(
                v.title.trim(),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkSoft,
                ),
              ),
            ),
          for (final c in v.chapters) _reviewRow(extras, c),
        ],
      ],
    );
  }

  Widget _outlineRow(BookExtras extras, ChapterMeta c) {
    OutlineItem? item;
    for (final o in extras.outline) {
      if (o.chapterId == c.id) {
        item = o;
        break;
      }
    }
    final missing = item == null ? const <String>[] : missingOutlineFields(item);
    final sub = item == null
        ? '还没有细纲 · 点进去生成'
        : (missing.isEmpty
            ? '细纲要素齐全 · 点进去重写或补充'
            : '细纲缺 ${missing.length} 项：${missing.join('、')}');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final saved = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => AiOutlineGenPage(bookId: widget.book.id, chapterId: c.id),
              ),
            );
            if (!mounted) return;
            if (saved == true) toast(context, '已写入本章细纲');
            _load();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5)),
                      const SizedBox(height: 3),
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: item != null && missing.isEmpty
                              ? AppColors.accent
                              : AppColors.inkSoft,
                        ),
                      ),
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

  Widget _outlineList(BookExtras extras) {
    if (widget.book.volumes.isEmpty) {
      return const EmptyState(
        icon: Icons.account_tree_outlined,
        title: '还没有章节',
        description: '先在「目录」里建章节，再来按章生成细纲。',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '按章生成细纲：导出本章设定、人物、前情与要求，把 AI 返回的 JSON 粘回来，'
          '写入本章的细纲要素（核心事件、目标情绪、目标/关键选择、章首钩子、爽点、章末钩子、情节走向）。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 10),
        for (final v in widget.book.volumes) ...[
          if (v.title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
              child: Text(
                v.title.trim(),
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkSoft,
                ),
              ),
            ),
          for (final c in v.chapters) _outlineRow(extras, c),
        ],
      ],
    );
  }

  Widget _setupView(BookExtras extras) {
    final withOutline = extras.outline
        .where((o) => o.chapterId != null && o.chapterId!.isNotEmpty)
        .length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '开书资料生成：把作品信息、简介和已有资料发给 AI，让它补全人物卡、设定条目和前几章细纲；'
          '把返回的 JSON 粘回来，确认后合并进本书（重名的人物/设定自动跳过，已有细纲只覆盖返回了的要素）。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.line, width: 0.7),
          ),
          child: Text(
            '本书当前资料：人物卡 ${extras.characters.length} 张 · 设定 ${extras.world.length} 条 · 细纲节点 $withOutline 个'
            '${extras.characters.isEmpty || extras.world.isEmpty ? '\n资料越全，写章时给 AI 的内容越完整。' : ''}',
            style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: () async {
            final saved = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => AiBookSetupPage(bookId: widget.book.id),
              ),
            );
            if (!mounted) return;
            if (saved == true) toast(context, '已写入生成的人物、设定和细纲');
            _load();
          },
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: const Text('生成人物 / 设定 / 细纲'),
        ),
      ],
    );
  }

  Future<void> _exportBook(BookExtras extras) async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.book.id) ?? widget.book;
    if (book.chapterCount == 0) {
      toast(context, '还没有章节，没什么可导出的');
      return;
    }
    final uri = await exportBookTxt(
      state,
      book,
      withSynopsis: book.synopsis.trim().isNotEmpty,
      withVolumes: book.volumes.length > 1,
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出全书 TXT');
  }

  Future<void> _editBookInfo() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.book.id) ?? widget.book;
    final res = await Navigator.of(context).push<BookInfoResult>(
      MaterialPageRoute(builder: (_) => BookInfoPage(book: book)),
    );
    if (res == null || !mounted) return;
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
    if (!mounted) return;
    toast(context, '已保存作品信息');
    _load();
  }

  Future<void> _runWorkflowAction(int action, BookExtras extras) async {
    switch (action) {
      case 0:
        await _editBookInfo();
        break;
      case 1:
      case 2:
        setState(() => _mode = 4);
        break;
      case 3:
        final chapters = _orderedChapters;
        ChapterMeta? next;
        for (final c in chapters) {
          if (c.words == 0) {
            next = c;
            break;
          }
        }
        if (next != null) {
          await _openExchange(next);
        } else {
          setState(() => _mode = 0);
        }
        break;
      case 4:
        setState(() => _mode = 2);
        break;
      case 5:
        await _exportBook(extras);
        break;
    }
  }

  /// 章节协作页顶部的精简流程条：告诉你走到第几步、下一步该做什么。
  Widget _workflowBanner(BookExtras extras) {
    final steps = buildWorkflowSteps(widget.book, extras);
    final done = workflowDoneCount(steps);
    final next = workflowNextStep(steps);
    if (next == null) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.accentSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.verified_outlined, size: 16, color: AppColors.accent),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                '开书流程已跑通：可以继续写下一章、回头审稿，或导出成书。',
                style: TextStyle(fontSize: 11.5, color: AppColors.ink, height: 1.5),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _mode = 6),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('查看', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line, width: 0.7),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _mode = 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              const Icon(Icons.checklist_rtl, size: 16, color: AppColors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '开书流程 $done/${steps.length} · 下一步：${next.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.ink),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _mode = 6),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('看流程', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _workflowView(BookExtras extras) {
    final steps = buildWorkflowSteps(widget.book, extras);
    final done = workflowDoneCount(steps);
    final next = workflowNextStep(steps);
    const actionLabels = <int, String>{
      0: '去完善',
      1: '去生成',
      2: '去生成',
      3: '去写',
      4: '去审稿',
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '开书 → 成书一条龙：作品信息 → 人物与设定 → 分章细纲 → 写正文 → 审稿去味。'
          '每一步都能一键跳到对应功能，做完自动打勾。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line, width: 0.7),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('已完成 $done/${steps.length} 步',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Text(
                    next == null ? '流程跑通' : '下一步：${next.title}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: next == null ? AppColors.accent : AppColors.inkSoft,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: steps.isEmpty ? 0 : done / steps.length,
                  minHeight: 6,
                  backgroundColor: AppColors.paper,
                  color: AppColors.accent,
                ),
              ),
              if (next != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _runWorkflowAction(next.action, extras),
                    icon: const Icon(Icons.arrow_forward, size: 17),
                    label: Text('下一步：${next.title} · ${actionLabels[next.action] ?? '继续'}'),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < steps.length; i++) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: steps[i].done ? AppColors.accent.withValues(alpha: 0.45) : AppColors.line,
                width: 0.7,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: steps[i].done ? AppColors.accentSoft : AppColors.paper,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: steps[i].done ? AppColors.accent : AppColors.line,
                      width: 0.8,
                    ),
                  ),
                  child: steps[i].done
                      ? const Icon(Icons.check, size: 15, color: AppColors.accent)
                      : Text(
                          '${i + 1}',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            steps[i].title,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              steps[i].status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: steps[i].done ? AppColors.accent : AppColors.inkSoft,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        steps[i].hint,
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.55),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                TextButton(
                  onPressed: () => _runWorkflowAction(steps[i].action, extras),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  ),
                  child: Text(
                    steps[i].done ? '查看' : (actionLabels[steps[i].action] ?? '继续'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: () => _exportBook(extras),
          icon: const Icon(Icons.ios_share_outlined, size: 17),
          label: const Text('导出全书 TXT'),
        ),
        const SizedBox(height: 6),
        const Text(
          '导出会把所有章节按「卷 → 章」拼成一份 TXT；也可以随时在作品页右上角导出。',
          style: TextStyle(fontSize: 11, color: AppColors.inkSoft, height: 1.5),
        ),
      ],
    );
  }

  String _reportText(DeconstructReport r) {
    final buf = StringBuffer();
    void section(String title, String body) {
      if (body.trim().isEmpty) return;
      buf.writeln('【$title】');
      buf.writeln(body.trim());
      buf.writeln();
    }

    void bullets(String title, List<String> items) {
      final list = items.where((e) => e.trim().isNotEmpty).toList();
      if (list.isEmpty) return;
      buf.writeln('【$title】');
      for (final e in list) {
        buf.writeln('· ${e.trim()}');
      }
      buf.writeln();
    }

    section('一句话卖点', r.oneLine);
    bullets('核心卖点', r.sellingPoints);
    section('开篇拆解', r.opening);
    bullets('结构节拍', r.structure);
    bullets('人物功能', r.characters);
    bullets('爽点 / 情绪点', r.highlights);
    bullets('可复用技法', r.techniques);
    bullets('启示与注意事项', r.lessons);
    return buf.toString().trim();
  }

  Widget _reportCard(BookExtras extras, DeconstructReport r) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _showReport(extras, r),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(r.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5)),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: AppColors.paper,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: AppColors.line, width: 0.7),
                              ),
                              child: Text(r.kind,
                                  style: const TextStyle(fontSize: 9.5, color: AppColors.inkSoft)),
                            ),
                          ],
                        ),
                        if (r.oneLine.trim().isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(r.oneLine.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5, height: 1.5, color: AppColors.inkSoft)),
                        ],
                        const SizedBox(height: 3),
                        Text(
                          [
                            if (r.sourceTitle.trim().isNotEmpty) '来源：${r.sourceTitle.trim()}',
                            if (r.createdAt.trim().isNotEmpty)
                              r.createdAt.replaceFirst('T', ' ').split('.').first,
                          ].join(' · '),
                          style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft),
                        ),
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

  Future<void> _showReport(BookExtras extras, DeconstructReport r) async {
    final text = _reportText(r);
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(r.title),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: SelectableText(
              text.isEmpty ? '（这份报告没有内容）' : text,
              style: const TextStyle(fontSize: 12.5, height: 1.7),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'delete'),
            child: const Text('删除', style: TextStyle(color: AppColors.danger)),
          ),
          if (r.techniques.isNotEmpty || r.lessons.isNotEmpty)
            FilledButton.tonal(
              onPressed: () => Navigator.pop(ctx, 'style'),
              child: const Text('写入本书文风'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'style') {
      await _appendReportToStyle(r);
    } else if (action == 'delete') {
      await _deleteReport(r);
    }
  }

  Future<void> _appendReportToStyle(DeconstructReport r) async {
    final extras = _extras;
    if (extras == null) return;
    final block = StringBuffer('【拆文借鉴：${r.title}】');
    final tech = r.techniques.where((e) => e.trim().isNotEmpty).toList();
    final les = r.lessons.where((e) => e.trim().isNotEmpty).toList();
    if (tech.isNotEmpty) {
      block.writeln();
      block.writeln('可复用技法：');
      for (final e in tech) {
        block.writeln('· ${e.trim()}');
      }
    }
    if (les.isNotEmpty) {
      block.writeln();
      block.writeln('注意事项 / 启示：');
      for (final e in les) {
        block.writeln('· ${e.trim()}');
      }
    }
    final old = extras.styleNote.trim();
    extras.styleNote = old.isEmpty ? block.toString() : '$old\n\n${block.toString()}';
    await AppScope.read(context).saveExtras(widget.book.id);
    if (!mounted) return;
    toast(context, '已把拆文技法追加到本书文风');
    _load();
  }

  Future<void> _deleteReport(DeconstructReport r) async {
    final ok = await confirm(
      context,
      title: '删除拆文报告？',
      message: '确定删除《${r.title}》这份拆文报告吗？删除后不可恢复。',
      confirm: '删除',
    );
    if (ok != true || !mounted) return;
    final extras = _extras;
    if (extras == null) return;
    extras.deconstructions.removeWhere((e) => e.id == r.id);
    await AppScope.read(context).saveExtras(widget.book.id);
    if (!mounted) return;
    toast(context, '已删除拆文报告');
    _load();
  }

  Widget _deconstructView(BookExtras extras) {
    final reports = extras.deconstructions;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '拆文分析：粘贴要拆的小说开头/章节/短篇正文，导出拆文请求给 AI，把返回的 JSON 粘回来，'
          '提炼卖点、结构节拍、人物功能与可复用技法，保存在本书里，还能一键追加进本书文风。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () async {
            final saved = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => AiDeconstructPage(bookId: widget.book.id),
              ),
            );
            if (!mounted) return;
            if (saved == true) toast(context, '已保存拆文报告');
            _load();
          },
          icon: const Icon(Icons.content_cut_outlined, size: 17),
          label: const Text('新建拆文'),
        ),
        const SizedBox(height: 14),
        if (reports.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 30),
            child: EmptyState(
              icon: Icons.menu_book_outlined,
              title: '还没有拆文报告',
              description: '点「新建拆文」，把想拆的作品贴进去，让 AI 拆出卖点、结构和技法。',
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('已保存 ${reports.length} 份拆文报告',
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
          ),
          for (final r in reports) _reportCard(extras, r),
        ],
      ],
    );
  }

  Widget _filterChip(String label, int value, int count) {
    final sel = _chapterFilter == value;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => setState(() => _chapterFilter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: sel ? AppColors.accentSoft : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: sel ? AppColors.accent : AppColors.line, width: 0.7),
        ),
        child: Text(
          '$label $count',
          style: TextStyle(
            fontSize: 11,
            color: sel ? AppColors.accent : AppColors.inkSoft,
            fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  Widget _chapterRow(BookExtras extras, ChapterMeta c, int no) {
    final tracked = extras.tracks.containsKey(c.id);
    final empty = c.words == 0;
    final sub = empty
        ? '未写正文 · 点进去让 AI 写'
        : (tracked ? '已导回追踪 · ${c.words} 字' : '正文 ${c.words} 字 · 待导出给 AI');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _openExchange(c),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tracked && !empty ? AppColors.accentSoft : AppColors.paper,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: Text(
                    '$no',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: tracked && !empty ? AppColors.accent : AppColors.inkSoft,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sub,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: tracked && !empty ? AppColors.accent : AppColors.inkSoft,
                        ),
                      ),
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

  Widget _chapterList(BookExtras extras) {
    final chapters = _orderedChapters;
    if (chapters.isEmpty) {
      return EmptyState(
        icon: Icons.auto_awesome_outlined,
        title: '还没有章节',
        description: '可以让 AI 按简介生成人物、设定和前几章细纲，并自动创建章节；也可以先去「目录」手动建章。',
        action: FilledButton.icon(
          onPressed: () async {
            final saved = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => AiBookSetupPage(bookId: widget.book.id),
              ),
            );
            if (!mounted) return;
            if (saved == true) toast(context, '已写入生成的资料');
            _load();
          },
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: const Text('用 AI 开书（自动建章 + 细纲）'),
        ),
      );
    }
    final total = chapters.length;
    final emptyCount = chapters.where((c) => c.words == 0).length;
    final untrackedCount = chapters.where((c) => !extras.tracks.containsKey(c.id)).length;
    ChapterMeta? pickNext() {
      for (final c in chapters) {
        if (c.words == 0) return c;
      }
      for (final c in chapters) {
        if (!extras.tracks.containsKey(c.id)) return c;
      }
      return null;
    }

    final next = pickNext();
    final nextReason = next == null ? '' : (next.words == 0 ? '还没写正文' : '正文已有，还没导回追踪');
    final nextNo = next == null ? 0 : chapters.indexWhere((e) => e.id == next.id) + 1;
    bool visible(ChapterMeta c) => switch (_chapterFilter) {
          1 => c.words == 0,
          2 => !extras.tracks.containsKey(c.id),
          _ => true,
        };
    final shown = chapters.where(visible).length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        const Text(
          '选一章：导出给 AI 的完整内容（设定/细纲/人物/前情/伏笔），把 AI 返回的 JSON 粘回来，'
          '正文和追踪记录一起写进软件。全程不需要软件联网。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 10),
        _workflowBanner(extras),
        if (next != null)
          ContinueBar(
            title: '继续写：${next.title}',
            subtitle: '第$nextNo章 · $nextReason · 点这里直接进入这一章',
            onTap: () => _openExchange(next),
          )
        else
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line, width: 0.7),
            ),
            child: const Text(
              '所有章节都有正文和追踪记录了；想重写、再审或更新追踪，点下面任意一章即可。',
              style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            _filterChip('全部', 0, total),
            const SizedBox(width: 8),
            _filterChip('未写正文', 1, emptyCount),
            const SizedBox(width: 8),
            _filterChip('未追踪', 2, untrackedCount),
          ],
        ),
        const SizedBox(height: 10),
        if (shown == 0)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Center(
              child: Text('没有符合筛选条件的章节', style: TextStyle(fontSize: 12, color: AppColors.inkSoft)),
            ),
          ),
        for (final v in widget.book.volumes) ...[
          if (v.chapters.any(visible)) ...[
            if (v.title.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
                child: Text(
                  v.title.trim(),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSoft,
                  ),
                ),
              ),
            for (final c in v.chapters.where(visible))
              _chapterRow(extras, c, chapters.indexWhere((e) => e.id == c.id) + 1),
          ],
        ],
      ],
    );
  }

  String _titleOf(BookExtras extras, String chapterId) {
    if (isFutureChapterRef(chapterId)) {
      final n = futureChapterNo(chapterId);
      return n > 0 ? '第$n章（未创建）' : '未创建章节';
    }
    for (final c in _orderedChapters) {
      if (c.id == chapterId) return c.title;
    }
    return '未知章节';
  }

  Widget _trackingOverview(BookExtras extras) {
    final chapters = _orderedChapters;
    final latest = <String, TrackedCharacter>{};
    for (final c in chapters) {
      final t = extras.tracks[c.id];
      if (t == null) continue;
      for (final s in t.characters) {
        if (s.name.trim().isNotEmpty) latest[s.name.trim()] = s;
      }
    }
    final pending = extras.foreshadows.where((f) => !f.resolved).toList();
    final done = extras.foreshadows.where((f) => f.resolved).toList();

    Widget sectionTitle(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
          child: Text(t,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 90),
      children: [
        if (latest.isEmpty && extras.foreshadows.isEmpty && extras.timeline.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: EmptyState(
              icon: Icons.track_changes,
              title: '还没有追踪记录',
              description: '去「章节协作」导出一章给 AI 写，再把返回的 JSON 粘回来，角色状态和伏笔就会记在这里。',
            ),
          )
        else ...[
          Row(
            children: [
              const Expanded(
                child: Text(
                  '追踪数据来自 AI 返回的 JSON；每次导入会覆盖该章的记录，并更新角色最新状态与伏笔。点任意卡片可直接修改。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _mode = 7),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('产出库', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (latest.isNotEmpty) ...[
            sectionTitle('角色当前状态'),
            for (final s in latest.values) _shadowCard(s),
          ],
          if (extras.foreshadows.isNotEmpty) ...[
            sectionTitle('伏笔清单'),
            if (pending.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('未回收 ${pending.length} 条',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              ),
              for (final f in pending) _foreshadowCard(extras, f),
            ],
            if (done.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Text('已回收 ${done.length} 条',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              ),
              for (final f in done) _foreshadowCard(extras, f),
            ],
          ],
          if (extras.timeline.isNotEmpty) ...[
            sectionTitle('双时间线（作者真相 / 读者已知）'),
            for (final t in extras.timeline) _timelineCard(extras, t),
          ],
          if (extras.tracks.isNotEmpty) ...[
            sectionTitle('逐章速记'),
            for (final c in chapters)
              if (extras.tracks[c.id] != null) _trackCard(c, extras.tracks[c.id]!),
          ],
        ],
      ],
    );
  }

  Widget _shadowCard(TrackedCharacter s) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.line, width: 0.7),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.name,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                [
                  if (s.state.trim().isNotEmpty) '状态：${s.state.trim()}',
                  if (s.location.trim().isNotEmpty) '位置：${s.location.trim()}',
                  if (s.goal.trim().isNotEmpty) '目标：${s.goal.trim()}',
                  if (s.abilities.isNotEmpty) '能力：${s.abilities.join('、')}',
                  if (s.resources.isNotEmpty) '资源：${s.resources.join('、')}',
                  if (s.knowledge.isNotEmpty) '已知信息：${s.knowledge.join('、')}',
                  if (s.openThreads.isNotEmpty) '未结线索：${s.openThreads.join('、')}',
                ].join('\n'),
                style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft),
              ),
            ],
          ),
        ),
      );

  Widget _foreshadowCard(BookExtras extras, ForeshadowTrack f) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openVaultPage(ForeshadowEditPage(bookId: widget.book.id, foreshadowId: f.id)),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(f.title,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: f.resolved ? AppColors.accentSoft : AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.line, width: 0.7),
                        ),
                        child: Text(
                          f.resolved ? '已回收' : '未回收',
                          style: TextStyle(
                            fontSize: 10,
                            color: f.resolved ? AppColors.accent : AppColors.inkSoft,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.edit_outlined, size: 15, color: AppColors.inkSoft),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (f.importance.trim().isNotEmpty)
                        '重要度：${f.importance.trim()}${f.plannedChapter == null ? '' : ' · 计划第${f.plannedChapter}章回收'}',
                      if (f.note.trim().isNotEmpty) f.note.trim(),
                      if (f.plantedChapterId.isNotEmpty) '埋于：${_titleOf(extras, f.plantedChapterId)}',
                      if (f.resolved && f.resolvedChapterId.isNotEmpty)
                        '收于：${_titleOf(extras, f.resolvedChapterId)}',
                    ].join('\n'),
                    style: const TextStyle(fontSize: 11, height: 1.6, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _trackCard(ChapterMeta c, ChapterTrack t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openVaultPage(TrackEditPage(bookId: widget.book.id, chapterId: c.id)),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(c.title,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                      const Icon(Icons.edit_outlined, size: 15, color: AppColors.inkSoft),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (t.summary.trim().isNotEmpty)
                    Text(t.summary.trim(),
                        style: const TextStyle(fontSize: 11.5, height: 1.6)),
                  if (t.events.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      t.events.map((e) => '· $e').join('\n'),
                      style: const TextStyle(fontSize: 11, height: 1.6, color: AppColors.inkSoft),
                    ),
                  ],
                  if (t.hook.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('章末钩子：${t.hook.trim()}',
                        style: const TextStyle(fontSize: 11, height: 1.5, color: AppColors.accent)),
                  ],
                  if (t.nextCommitments.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '下一章承诺：\n${t.nextCommitments.map((e) => '· $e').join('\n')}',
                      style: const TextStyle(fontSize: 11, height: 1.5, color: AppColors.inkSoft),
                    ),
                  ],
                  if (t.continuityRisks.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '连续性风险：\n${t.continuityRisks.map((e) => '· $e').join('\n')}',
                      style: const TextStyle(fontSize: 11, height: 1.5, color: AppColors.danger),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );

  Widget _timelineCard(BookExtras extras, TimelineEvent t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openVaultPage(TimelineEditPage(bookId: widget.book.id, eventId: t.id)),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.line, width: 0.7),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            if (t.chapterId.isNotEmpty) _titleOf(extras, t.chapterId),
                            if (t.storyTime.trim().isNotEmpty) t.storyTime.trim(),
                          ].join(' · '),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Icon(Icons.edit_outlined, size: 15, color: AppColors.inkSoft),
                    ],
                  ),
                  const SizedBox(height: 4),
                  if (t.authorTruth.trim().isNotEmpty)
                    Text('作者真相：${t.authorTruth.trim()}',
                        style: const TextStyle(fontSize: 11.5, height: 1.5, color: AppColors.danger)),
                  if (t.readerKnown.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text('读者已知：${t.readerKnown.trim()}',
                          style: const TextStyle(fontSize: 11.5, height: 1.5, color: AppColors.inkSoft)),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 单章 AI 协作页：导出请求 → 粘贴 JSON → 写回正文与追踪。
class AiExchangePage extends StatefulWidget {
  const AiExchangePage({super.key, required this.bookId, required this.chapterId});

  final String bookId;
  final String chapterId;

  @override
  State<AiExchangePage> createState() => _AiExchangePageState();
}

class _AiExchangePageState extends State<AiExchangePage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  ChapterMeta? _chapter;
  String _prompt = '';
  String _error = '';
  bool _busy = false;
  final _replyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    if (!mounted || book == null) return;
    final ordered = <ChapterMeta>[];
    for (final v in book.volumes) {
      ordered.addAll(v.chapters);
    }
    ChapterMeta? chapter;
    String? prevId;
    for (var i = 0; i < ordered.length; i++) {
      if (ordered[i].id == widget.chapterId) {
        chapter = ordered[i];
        if (i > 0) prevId = ordered[i - 1].id;
      }
    }
    var previousBody = '';
    if (prevId != null) {
      try {
        previousBody = await state.loadBody(widget.bookId, prevId);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
      _chapter = chapter;
      _prompt = buildAiChapterPrompt(
        book,
        extras,
        widget.chapterId,
        previousBody: previousBody,
      );
    });
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyPrompt() async {
    if (_prompt.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _prompt));
    if (mounted) toast(context, '已复制给 AI 的内容');
  }

  Future<void> _exportPrompt() async {
    if (_prompt.isEmpty || _chapter == null) return;
    final safe = _chapter!.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '第${_chapterNo()}_${safe}_AI请求.txt'
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'),
      bytes: utf8.encode(_prompt),
      mimeType: 'text/plain',
      dialogTitle: '导出给 AI 的内容',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出请求内容');
  }

  Future<void> _runAi() async {
    if (_busy || _prompt.isEmpty) return;
    final out = await callAiDirect(context, _prompt);
    if (out == null || !mounted) return;
    _replyCtrl.text = out;
    setState(() => _error = '');
    // 直连返回后直接弹确认预览，省掉再点一次「解析」
    await _importReply();
  }

  int _chapterNo() {
    final book = _book;
    if (book == null) return 0;
    var n = 0;
    for (final v in book.volumes) {
      for (final c in v.chapters) {
        n++;
        if (c.id == widget.chapterId) return n;
      }
    }
    return 0;
  }

  Future<void> _savePromptConfig(void Function(PromptConfig c) change, String message) async {
    final extras = _extras;
    final state = _state;
    final book = _book;
    if (extras == null || state == null || book == null) return;
    change(extras.promptConfig);
    await state.saveExtras(book.id);
    if (!mounted) return;
    toast(context, message);
    await _load();
  }

  Future<void> _editBookInfo() async {
    final state = _state;
    final book = _book;
    if (state == null || book == null) return;
    final res = await Navigator.of(context).push<BookInfoResult>(
      MaterialPageRoute(builder: (_) => BookInfoPage(book: book)),
    );
    if (res == null || !mounted) return;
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
    if (!mounted) return;
    toast(context, '已保存作品信息');
    await _load();
  }

  Future<void> _editChapterRule() async {
    final cfg = _extras?.promptConfig;
    if (cfg == null) return;
    final words = TextEditingController(text: '${cfg.chapterWords}');
    final req = TextEditingController(text: cfg.chapterRequirement);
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
    if (ok != true || !mounted) return;
    final w = int.tryParse(words.text.trim()) ?? 2200;
    await _savePromptConfig((c) {
      c.chapterWords = w;
      c.chapterRequirement = req.text.trim();
    }, '已保存本章要求');
  }

  Future<void> _editStyleRules() async {
    final cfg = _extras?.promptConfig;
    if (cfg == null) return;
    final ctrl = TextEditingController(text: cfg.styleRules);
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
    if (ok != true || !mounted) return;
    await _savePromptConfig((c) => c.styleRules = ctrl.text.trim(), '已保存文风与硬约束');
  }

  Future<void> _editGenrePack() async {
    final book = _book;
    final cfg = _extras?.promptConfig;
    if (book == null || cfg == null) return;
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
    if (ok != true || !mounted) return;
    await _savePromptConfig((c) {
      c.genreEnabled = enabled;
      c.genreName = nameCtrl.text.trim();
      c.genreGuidance = guideCtrl.text.trim();
    }, '已保存流派要点');
  }

  Future<void> _promptSectionAction(String action) async {
    switch (action) {
      case 'book':
        await _editBookInfo();
        break;
      case 'chapter':
        await _editChapterRule();
        break;
      case 'style':
        await _editStyleRules();
        break;
      case 'genre':
        await _editGenrePack();
        break;
    }
  }

  String? _sectionActionOf(String header) {
    if (header.startsWith('【作品信息】')) return 'book';
    if (header.startsWith('【本章】')) return 'chapter';
    if (header.startsWith('【流派要点')) return 'genre';
    if (header.startsWith('【文风与硬约束】')) return 'style';
    return null;
  }

  Widget _promptSectionBox(PromptSection sec) {
    if (sec.header.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SelectableText(sec.body,
            style: const TextStyle(fontSize: 11.5, height: 1.6, color: AppColors.inkSoft)),
      );
    }
    final action = _sectionActionOf(sec.header);
    final box = Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: action == null ? AppColors.paper : AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: action == null ? AppColors.line : AppColors.accent.withValues(alpha: 0.55),
          width: action == null ? 0.7 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(sec.header,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: action == null ? AppColors.ink : AppColors.accent,
                    )),
              ),
              if (action != null) ...[
                const Icon(Icons.edit_outlined, size: 13, color: AppColors.accent),
                const SizedBox(width: 3),
                const Text('点击配置', style: TextStyle(fontSize: 10.5, color: AppColors.accent)),
              ],
            ],
          ),
          if (sec.body.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(sec.body, style: const TextStyle(fontSize: 11.5, height: 1.6)),
          ],
        ],
      ),
    );
    if (action == null) return box;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _promptSectionAction(action),
        child: box,
      ),
    );
  }

  Widget _promptPreview() {
    final sections = splitPromptSections(_prompt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text('点带笔图标的方框直接进入对应配置；灰色方框是自动汇总的本书内容。',
              style: TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
        ),
        for (final s in sections) _promptSectionBox(s),
      ],
    );
  }

  Widget _configChip(String label, String action) => ActionChip(
        avatar: const Icon(Icons.edit_outlined, size: 14, color: AppColors.accent),
        label: Text(label, style: const TextStyle(fontSize: 11.5)),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: () => _promptSectionAction(action),
      );

  Future<void> _importReply() async {
    if (_busy) return;
    final raw = _replyCtrl.text;
    AiReply reply;
    try {
      reply = parseAiReplyLoose(raw);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    } catch (e) {
      setState(() => _error = 'JSON 解析失败：$e');
      return;
    }
    setState(() {
      _error = '';
      _busy = true;
    });
    try {
      final chars = TextCounter.count(reply.chapterBody, countPunctuation: true);
      final issues = checkChapterBody(reply.chapterBody,
          targetWords: _extras?.promptConfig.chapterWords ?? 2200);
      final preview = [
        '正文：$chars 字',
        if (reply.summary.trim().isNotEmpty) '概要：${reply.summary.trim()}',
        if (reply.nextHook.trim().isNotEmpty) '章末钩子：${reply.nextHook.trim()}',
        if (reply.characters.isNotEmpty)
          '角色状态：${reply.characters.map((e) => e.name).join('、')}',
        if (reply.storyTime.trim().isNotEmpty) '故事时间：${reply.storyTime.trim()}',
        if (reply.nextCommitments.isNotEmpty) '下一章承诺：${reply.nextCommitments.length} 条',
        if (reply.continuityRisks.isNotEmpty) '连续性风险：${reply.continuityRisks.length} 条',
        if (reply.timeline.isNotEmpty) '时间线：${reply.timeline.length} 条',
        if (reply.foreshadows.isNotEmpty)
          '伏笔：${reply.foreshadows.map((e) => '${e.title}(${e.status == 'resolved' ? '回收' : '埋下'}${e.importance.trim().isEmpty ? '' : '/重要度${e.importance.trim()}'})').join('、')}',
        '',
        if (issues.isEmpty)
          '自检：未发现明显问题。'
        else ...[
          '自检提示（${issues.length} 条，确认后可照常写入）：',
          for (final i in issues.take(6)) '· ${i.label}：${i.detail}',
          if (issues.length > 6) '· … 另有 ${issues.length - 6} 条',
        ],
        '',
        '写入后会用这段正文覆盖本章当前正文，并更新本章追踪记录。',
      ].join('\n');
      final ok = await confirm(
        context,
        title: '确认导入 AI 返回？',
        message: preview,
        confirm: '写入本章',
        preview: reply.chapterBody,
        previewLabel: '查看导入的正文（$chars 字）',
      );
      if (ok != true || !mounted) return;
      await _apply(reply);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(AiReply reply) async {
    final state = _state;
    final book = _book;
    final extras = _extras;
    if (state == null || book == null || extras == null) return;
    await state.saveBody(book, widget.chapterId, reply.chapterBody);

    final old = extras.tracks[widget.chapterId];
    extras.tracks[widget.chapterId] = ChapterTrack(
      summary: reply.summary.trim().isNotEmpty
          ? reply.summary.trim()
          : (old?.summary ?? ''),
      hook: reply.nextHook.trim().isNotEmpty
          ? reply.nextHook.trim()
          : (old?.hook ?? ''),
      events: reply.events.isNotEmpty ? reply.events : (old?.events ?? []),
      characters: reply.characters.isNotEmpty ? reply.characters : (old?.characters ?? const []),
      nextCommitments: reply.nextCommitments.isNotEmpty
          ? reply.nextCommitments
          : (old?.nextCommitments ?? const []),
      continuityRisks: reply.continuityRisks.isNotEmpty
          ? reply.continuityRisks
          : (old?.continuityRisks ?? const []),
      storyTime: reply.storyTime.trim().isNotEmpty
          ? reply.storyTime.trim()
          : (old?.storyTime ?? ''),
    );

    // 时间线：同一章重复导入时覆盖该章条目
    extras.timeline.removeWhere((e) => e.chapterId == widget.chapterId);
    var ti = 0;
    for (final t in reply.timeline) {
      extras.timeline.add(TimelineEvent(
        id: 'T${DateTime.now().microsecondsSinceEpoch}_${ti++}',
        chapterId: widget.chapterId,
        storyTime: t.storyTime.trim(),
        authorTruth: t.authorTruth.trim(),
        readerKnown: t.readerKnown.trim(),
      ));
    }

    for (final u in reply.foreshadows) {
      final title = u.title.trim();
      if (title.isEmpty) continue;
      ForeshadowTrack? f;
      for (final e in extras.foreshadows) {
        if (e.title.trim() == title) {
          f = e;
          break;
        }
      }
      if (f == null) {
        f = ForeshadowTrack(
          id: 'F${DateTime.now().microsecondsSinceEpoch}${extras.foreshadows.length}',
          title: title,
          plantedChapterId: widget.chapterId,
        );
        extras.foreshadows.add(f);
      }
      if (u.importance.trim().isNotEmpty) f.importance = u.importance.trim();
      if (u.plannedChapter != null) f.plannedChapter = u.plannedChapter;
      if (u.status == 'resolved') {
        f
          ..status = 'resolved'
          ..resolvedChapterId = widget.chapterId;
      } else {
        if (f.plantedChapterId.isEmpty) f.plantedChapterId = widget.chapterId;
      }
      if (u.note.trim().isNotEmpty) f.note = u.note.trim();
    }
    await state.saveExtras(book.id);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _openChapter() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(bookId: widget.bookId, chapterId: widget.chapterId),
      ),
    );
    if (mounted) _load();
  }

  List<String> _missingParts(BookExtras extras) {
    final linked = extras.outline.where((o) => o.chapterId == widget.chapterId).toList();
    final outlineGaps = <String>[];
    if (linked.isEmpty) {
      outlineGaps.add('本章细纲');
    } else {
      final missing = <String>{};
      for (final o in linked) {
        missing.addAll(missingOutlineFields(o));
      }
      if (missing.isNotEmpty) outlineGaps.add('细纲要素（缺${missing.join('、')}）');
    }
    return [
      if (extras.characters.isEmpty) '人物卡',
      if (extras.world.isEmpty) '设定条目',
      ...outlineGaps,
    ];
  }

  Widget _missingNotice(BookExtras extras) {
    final missing = _missingParts(extras);
    if (missing.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: AppColors.accentSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '给 AI 的内容偏少：这本书还没建${missing.join('、')}。补上后再导出，AI 才知道人物、设定和剧情走向。',
              style: const TextStyle(fontSize: 11.5, color: AppColors.ink, height: 1.6),
            ),
          ),
          TextButton(
            onPressed: () async {
              final saved = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => AiBookSetupPage(bookId: widget.bookId),
                ),
              );
              if (!mounted) return;
              if (saved == true) toast(context, '已写入生成的资料');
              _load();
            },
            child: const Text('去生成', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final extras = _extras;
    final track = extras?.tracks[widget.chapterId];
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(chapter == null ? 'AI 协作' : 'AI 协作 · ${chapter.title}')),
      body: chapter == null || extras == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '不用软件联网：① 复制下面的内容发给 AI；② AI 返回后复制结果，回来点「从剪贴板粘贴并解析」。'
                  '确认预览后会写回本章正文，并记下概要、角色状态和伏笔。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 10),
                if (_missingParts(extras).isNotEmpty) _missingNotice(extras),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Text('① 给 AI 的内容',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text('${_prompt.replaceAll(RegExp(r'\s'), '').length} 字',
                        style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    title: const Text('查看 / 配置给 AI 的内容（点方框可改作品信息、本章要求、流派要点、文风与硬约束）',
                        style: TextStyle(fontSize: 11.5)),
                    children: [
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(maxHeight: 420),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(child: _promptPreview()),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _configChip('作品信息', 'book'),
                    _configChip('本章要求', 'chapter'),
                    _configChip('文风与硬约束', 'style'),
                    _configChip('流派要点', 'genre'),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyPrompt,
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('复制给 AI', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _exportPrompt,
                        icon: const Icon(Icons.download_outlined, size: 16),
                        label: const Text('导出 txt', style: TextStyle(fontSize: 11.5)),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _busy ? null : _runAi,
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: const Text('直连 AI', style: TextStyle(fontSize: 11.5)),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          minimumSize: const Size(0, 38),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text('② 粘贴 AI 返回的 JSON',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                AiReplyBox(
                  controller: _replyCtrl,
                  hint: '把 AI 返回的正文或 JSON 粘到这里。可以直接粘纯小说正文（自动当作本章正文）；'
                    'JSON 最少只需 {"chapter_body":"正文全文"}，完整格式见上面导出的内容。',
                  error: _error,
                  onChanged: (_) {
                    if (_error.isNotEmpty) setState(() => _error = '');
                  },
                ),
                const SizedBox(height: 6),
                AiReplyActions(
                  busy: _busy,
                  controller: _replyCtrl,
                  onParse: _importReply,
                  parseLabel: '解析输入框',
                ),
                if (track != null) ...[
                  const SizedBox(height: 18),
                  const Text('当前追踪记录',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line, width: 0.7),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (track.summary.trim().isNotEmpty)
                          Text('概要：${track.summary.trim()}',
                              style: const TextStyle(fontSize: 12, height: 1.6)),
                        if (track.hook.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('钩子：${track.hook.trim()}',
                                style: const TextStyle(
                                    fontSize: 11.5, height: 1.6, color: AppColors.accent)),
                          ),
                        if (track.characters.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              track.characters
                                  .map((e) => '${e.name}：${[e.location, e.state, e.goal].where((x) => x.trim().isNotEmpty).join(' / ')}')
                                  .join('\n'),
                              style: const TextStyle(
                                  fontSize: 11, height: 1.6, color: AppColors.inkSoft),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                TextButton.icon(
                  onPressed: _openChapter,
                  icon: const Icon(Icons.article_outlined, size: 17),
                  label: const Text('打开本章正文'),
                ),
              ],
            ),
    );
  }
}
