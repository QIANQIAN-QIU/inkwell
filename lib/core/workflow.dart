import '../models/models.dart';

/// 开书 → 成书的一条龙流程检查（纯函数，方便单测）。
///
/// 五步：作品信息 → 人物与设定 → 分章与细纲 → 写正文 → 审稿去味。
/// 每步带完成状态、当前进度文案和一个「下一步去哪」的动作编号。
class WorkflowStep {
  final String key;
  final String title;
  final String hint;
  final String status;
  final bool done;

  /// 0 作品信息 / 1 资料生成 / 2 分章细纲（资料生成） / 3 章节协作 / 4 审稿改写 / 5 导出
  final int action;

  const WorkflowStep({
    required this.key,
    required this.title,
    required this.hint,
    required this.status,
    required this.done,
    required this.action,
  });
}

List<ChapterMeta> orderedChaptersOf(Book book) {
  final out = <ChapterMeta>[];
  for (final v in book.volumes) {
    out.addAll(v.chapters);
  }
  return out;
}

List<WorkflowStep> buildWorkflowSteps(Book book, BookExtras extras) {
  final chapters = orderedChaptersOf(book);
  final total = chapters.length;
  final written = chapters.where((c) => c.words > 0).length;
  final outlined = chapters
      .where((c) => extras.outline.any((o) => o.chapterId == c.id))
      .length;
  final reviewed = chapters
      .where((c) => c.words > 0 && extras.reviews.containsKey(c.id))
      .length;
  final synopsisLen = book.synopsis.trim().length;

  return [
    WorkflowStep(
      key: 'info',
      title: '作品信息',
      hint: '书名、分类、简介、标签、目标字数；简介越具体，AI 越懂你要写什么',
      status: synopsisLen == 0
          ? '还没写简介'
          : '已填简介 $synopsisLen 字${book.targetWords > 0 ? ' · 目标 ${book.targetWords} 字' : ''}',
      done: synopsisLen > 0,
      action: 0,
    ),
    WorkflowStep(
      key: 'bible',
      title: '人物与设定',
      hint: '人物卡、地点 / 势力 / 物品 / 规则；写章时会自动带给 AI',
      status: '人物 ${extras.characters.length} 张 · 设定 ${extras.world.length} 条',
      done: extras.characters.isNotEmpty && extras.world.isNotEmpty,
      action: 1,
    ),
    WorkflowStep(
      key: 'outline',
      title: '分章与细纲',
      hint: '每一章列出核心事件、钩子、爽点和情节走向；没有章节可以一次生成并自动建章',
      status: total == 0
          ? '还没有章节'
          : '$outlined/$total 章有细纲${outlined < total ? '，还差 ${total - outlined} 章' : ''}',
      done: total > 0 && outlined >= total,
      action: 2,
    ),
    WorkflowStep(
      key: 'draft',
      title: '写正文',
      hint: '逐章交给 AI 生成，或自己写；写完自动回写追踪与伏笔',
      status: total == 0
          ? '先有章节'
          : '已写 $written/$total 章 · 共 ${book.words} 字',
      done: total > 0 && written >= total,
      action: 3,
    ),
    WorkflowStep(
      key: 'review',
      title: '审稿去味',
      hint: '对写完的章节做审稿和去 AI 味改写，意见会随章保存',
      status: written == 0 ? '写完正文再来' : '已审 $reviewed/$written 章',
      done: written > 0 && reviewed >= written,
      action: 4,
    ),
  ];
}

int workflowDoneCount(List<WorkflowStep> steps) => steps.where((s) => s.done).length;

WorkflowStep? workflowNextStep(List<WorkflowStep> steps) {
  for (final s in steps) {
    if (!s.done) return s;
  }
  return null;
}
