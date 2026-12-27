import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/chapter_binding.dart';
import '../core/section_import.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'ai_run_helper.dart';
import 'card_edit_pages.dart' show ChapterBindingField, WorldEditPage;
import 'card_picker.dart';
import 'common.dart';
import 'editor_page.dart';

/// AI 助写导出：目录选章节 → 章节里的小节列表（默认自带一个小节）→ 进小节配置。
class AiExportTab extends StatefulWidget {
  const AiExportTab({super.key, required this.book});

  final Book book;

  @override
  State<AiExportTab> createState() => _AiExportTabState();
}

class _AiExportTabState extends State<AiExportTab> {
  BookExtras? _extras;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final e = await AppScope.read(context).extras(widget.book.id);
    if (mounted) setState(() => _extras = e);
  }

  @override
  Widget build(BuildContext context) {
    final extras = _extras;
    if (extras == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (widget.book.volumes.isEmpty) {
      return const EmptyState(
        icon: Icons.auto_awesome_outlined,
        title: '还没有章节',
        description: '先在「目录」里建卷和章节，再回来给每章配置 AI 助写。',
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        const Text(
          '每章里可以添加多个小节，每个小节单独选人物、设定与场景/情节/细节/伏笔。',
          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
        ),
        const SizedBox(height: 14),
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
          for (final c in v.chapters)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AiSectionsPage(
                          bookId: widget.book.id,
                          chapterId: c.id,
                          chapterTitle: c.title,
                        ),
                      ),
                    );
                    if (mounted) _load();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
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
                              Text(
                                c.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13.5),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                extras.aiPrompts.containsKey(c.id)
                                    ? '已配置 ${extras.aiPrompts[c.id]!.sections.length} 个小节'
                                    : '点进去添加小节',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: extras.aiPrompts.containsKey(c.id)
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
            ),
        ],
      ],
    );
  }
}

/// 某章的小节列表页：默认自带一个小节，可添加多个小节。
class AiSectionsPage extends StatefulWidget {
  const AiSectionsPage({
    super.key,
    required this.bookId,
    required this.chapterId,
    required this.chapterTitle,
  });

  final String bookId;
  final String chapterId;
  final String chapterTitle;

  @override
  State<AiSectionsPage> createState() => _AiSectionsPageState();
}

class _AiSectionsPageState extends State<AiSectionsPage> {
  AppState? _state;
  BookExtras? _extras;
  AiPromptData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final extras = await state.extras(widget.bookId);
    var data = extras.aiPrompts[widget.chapterId];
    var dirty = false;
    if (data == null) {
      data = AiPromptData(sections: []);
      extras.aiPrompts[widget.chapterId] = data;
      dirty = true;
    }
    if (data.sections.isEmpty) {
      data.sections.add(AiSection(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: '小节1',
      ));
      dirty = true;
    }
    if (dirty) await state.saveExtras(widget.bookId);
    if (!mounted) return;
    setState(() {
      _state = state;
      _extras = extras;
      _data = data;
    });
  }

  /// 把所有小节正文按顺序拼成完整章节，写进本章正文。
  /// 章节已有正文时弹确认（带预览、提示清空）；空章直接写入。
  Future<void> _writeToChapter() async {
    final state = _state;
    final data = _data;
    if (state == null || data == null) return;
    final merged = joinSectionBodies(data.sections);
    if (merged.trim().isEmpty) {
      toast(context, '小节里还没有正文，先在「打开正文编辑」里写');
      return;
    }
    final oldBody = await state.loadBody(widget.bookId, widget.chapterId);
    if (!mounted) return;
    final hasOld = oldBody.trim().isNotEmpty;
    final len = merged.replaceAll(RegExp(r'\s'), '').length;
    if (hasOld) {
      final oldLen = oldBody.replaceAll(RegExp(r'\s'), '').length;
      final ok = await confirm(
        context,
        title: '把小节正文写入本章？',
        message: '本章已有 $oldLen 字正文；继续会先清空它，再把 ${data.sections.length} 个小节按顺序拼成的 $len 字写进去。',
        confirm: '清空并写入',
        danger: true,
        preview: merged,
        previewLabel: '查看将要写入的正文（$len 字）',
      );
      if (ok != true || !mounted) return;
    }
    final book = state.bookById(widget.bookId);
    if (book == null || !mounted) return;
    await state.saveBody(book, widget.chapterId, merged);
    if (!mounted) return;
    toast(context, hasOld ? '已清空原正文并写入 $len 字' : '已写入章节正文 $len 字');
  }

  Future<void> _addSection() async {
    final data = _data;
    final state = _state;
    final extras = _extras;
    if (data == null || state == null || extras == null) return;
    final sec = AiSection(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: '小节${data.sections.length + 1}',
    );
    setState(() => data.sections.add(sec));
    await state.saveExtras(widget.bookId);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AiSectionPromptPage(
          bookId: widget.bookId,
          chapterId: widget.chapterId,
          chapterTitle: widget.chapterTitle,
          sectionId: sec.id,
        ),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _rename(AiSection sec) async {
    final ctrl = TextEditingController(text: sec.title);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('小节名称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(isDense: true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => sec.title = name);
    await _state?.saveExtras(widget.bookId);
  }

  Future<void> _delete(AiSection sec) async {
    final data = _data;
    final state = _state;
    if (data == null || state == null) return;
    if (data.sections.length <= 1) {
      toast(context, '至少保留一个小节');
      return;
    }
    final ok = await confirm(
      context,
      title: '删除「${sec.title}」？',
      message: '这个小组里选的人物、设定和描写会一起删掉。',
      confirm: '删除',
      danger: true,
    );
    if (ok != true || !mounted) return;
    setState(() => data.sections.remove(sec));
    await state.saveExtras(widget.bookId);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text(widget.chapterTitle),
        actions: [
          TextButton.icon(
            onPressed: _writeToChapter,
            icon: const Icon(Icons.ios_share_outlined, size: 17),
            label: const Text('一键写入到章节', style: TextStyle(fontSize: 12)),
          ),
          TextButton.icon(
            onPressed: _addSection,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('添加小节'),
          ),
        ],
      ),
      body: data == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              children: [
                const Text(
                  '每个小节单独配置人物、设定、场景、细节、伏笔和正文；正文按顺序拼成一整章，点右上角「一键写入到章节」写进本章正文。',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.7),
                ),
                const SizedBox(height: 12),
                for (final sec in data.sections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AiSectionPromptPage(
                                bookId: widget.bookId,
                                chapterId: widget.chapterId,
                                chapterTitle: widget.chapterTitle,
                                sectionId: sec.id,
                              ),
                            ),
                          );
                          if (mounted) _load();
                        },
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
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
                                    Text(sec.title,
                                        style: const TextStyle(
                                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                                    const SizedBox(height: 3),
                                    Text(
                                      '人物 ${sec.characterIds.length} · 设定 ${sec.locationIds.length}'
                                      ' · 场景 ${sec.scenes.length} · 情节 ${sec.plots.length}'
                                      ' · 细节 ${sec.details.length} · 伏笔 ${sec.foreshadows.length}'
                                      ' · 正文 ${sec.body.replaceAll(RegExp(r'\s'), '').length} 字',
                                      style: const TextStyle(
                                          fontSize: 10.5, color: AppColors.inkSoft),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '改名',
                                onPressed: () => _rename(sec),
                                icon: const Icon(Icons.edit_outlined,
                                    size: 17, color: AppColors.inkSoft),
                                visualDensity: VisualDensity.compact,
                              ),
                              IconButton(
                                tooltip: '删除小节',
                                onPressed: () => _delete(sec),
                                icon: const Icon(Icons.close,
                                    size: 18, color: AppColors.inkSoft),
                                visualDensity: VisualDensity.compact,
                              ),
                              const Icon(Icons.chevron_right, size: 18, color: AppColors.inkSoft),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// 单个小节的 AI 助写配置页。
class AiSectionPromptPage extends StatefulWidget {
  const AiSectionPromptPage({
    super.key,
    required this.bookId,
    required this.chapterId,
    required this.chapterTitle,
    required this.sectionId,
  });

  final String bookId;
  final String chapterId;
  final String chapterTitle;
  final String sectionId;

  @override
  State<AiSectionPromptPage> createState() => _AiSectionPromptPageState();
}

class _AiSectionPromptPageState extends State<AiSectionPromptPage> {
  AppState? _state;
  Book? _book;
  BookExtras? _extras;
  AiSection? _sec;
  final _scenes = <TextEditingController>[];
  final _plots = <TextEditingController>[];
  final _details = <TextEditingController>[];
  final _foreshadows = <TextEditingController>[];
  final _body = TextEditingController();
  final _bodyTile = ExpansibleController();
  bool _dirty = false;
  AiSection? _saved;
  /// 长按后进入"可删除"状态的 chip：'c:<人物id>' 或 'w:<设定id>'。
  String? _removableChipId;

  void _removeFromSection(String key) {
    final sec = _sec;
    if (sec == null) return;
    setState(() {
      if (key.startsWith('c:')) {
        sec.characterIds.remove(key.substring(2));
      } else if (key.startsWith('w:')) {
        sec.locationIds.remove(key.substring(2));
      }
      _removableChipId = null;
      _dirty = true;
    });
  }

  /// 小节里的人物/设定 chip：长按后右上角冒出小叉叉，点叉叉从小节移除。
  Widget _selectableChip({
    required String key,
    required String label,
    required Color labelColor,
    required VoidCallback onTap,
  }) {
    final removable = _removableChipId == key;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onLongPress: () => setState(() => _removableChipId = key),
          child: ActionChip(
            label: Text(label,
                style: TextStyle(fontSize: 12, color: labelColor)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: onTap,
          ),
        ),
        if (removable)
          Positioned(
            right: -4,
            top: -6,
            child: GestureDetector(
              onTap: () => _removeFromSection(key),
              child: Container(
                width: 17,
                height: 17,
                decoration: const BoxDecoration(
                  color: AppColors.danger,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 12, color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    final book = state.bookById(widget.bookId);
    final extras = await state.extras(widget.bookId);
    final data = extras.aiPrompts[widget.chapterId];
    AiSection? sec;
    for (final s in data?.sections ?? const <AiSection>[]) {
      if (s.id == widget.sectionId) sec = s;
    }
    if (!mounted) return;
    if (sec == null) {
      setState(() {
        _state = state;
        _book = book;
        _extras = extras;
        _sec = null;
      });
      return;
    }
    _scenes.addAll(sec.scenes.map((e) => TextEditingController(text: e)));
    _plots.addAll(sec.plots.map((e) => TextEditingController(text: e)));
    _details.addAll(sec.details.map((e) => TextEditingController(text: e)));
    _foreshadows.addAll(sec.foreshadows.map((e) => TextEditingController(text: e)));
    _body.text = sec.body;
    for (final c in [..._scenes, ..._plots, ..._details, ..._foreshadows]) {
      c.addListener(_markDirty);
    }
    setState(() {
      _state = state;
      _book = book;
      _extras = extras;
      _sec = sec;
      _saved = _clone(sec!);
      _dirty = false;
    });
  }

  static AiSection _clone(AiSection s) => AiSection(
        id: s.id,
        title: s.title,
        characterIds: [...s.characterIds],
        locationIds: [...s.locationIds],
        scenes: [...s.scenes],
        plots: [...s.plots],
        details: [...s.details],
        foreshadows: [...s.foreshadows],
        body: s.body,
      );

  Future<void> _handleBack() async {
    if (!_dirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('有未保存的修改'),
        content: const Text('离开这个小节前要保存吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, 1), child: const Text('不保存')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 2), child: const Text('保存并退出')),
        ],
      ),
    );
    if (choice == null || choice == 0 || !mounted) return;
    if (choice == 1) {
      final sec = _sec;
      final saved = _saved;
      if (sec != null && saved != null) {
        sec
          ..characterIds = [...saved.characterIds]
          ..locationIds = [...saved.locationIds]
          ..scenes = [...saved.scenes]
          ..plots = [...saved.plots]
          ..details = [...saved.details]
          ..foreshadows = [...saved.foreshadows]
          ..body = saved.body;
        _body.text = saved.body;
      }
      _dirty = false;
      Navigator.of(context).pop();
      return;
    }
    await _persistNow();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    for (final c in [..._scenes, ..._plots, ..._details, ..._foreshadows]) {
      c.dispose();
    }
    _body.dispose();
    super.dispose();
  }

  void _collect() {
    final sec = _sec;
    if (sec == null) return;
    sec
      ..scenes = _scenes.map((e) => e.text.trim()).toList()
      ..plots = _plots.map((e) => e.text.trim()).toList()
      ..details = _details.map((e) => e.text.trim()).toList()
      ..foreshadows = _foreshadows.map((e) => e.text.trim()).toList()
      ..body = _body.text;
  }

  void _markDirty() {
    if (!_dirty && mounted) setState(() => _dirty = true);
  }

  String _sectionRequestTemplate() {
    final e = _extras;
    final people = e?.characters
            .map((c) => c.name.trim())
            .where((n) => n.isNotEmpty)
            .join('、') ??
        '';
    final places = e?.world
            .map((w) => w.title.trim())
            .where((n) => n.isNotEmpty)
            .join('、') ??
        '';
    return '你是中文网文助手。请为《${widget.chapterTitle} · ${_sec?.title ?? '小节'}》生成小节配置，只返回 JSON，不要解释：\n'
        '{"characters":["从下面已有的人物里选名字"],"locations":["从下面已有的设定里选名字"],'
        '"scenes":["场景描写1"],"plots":["情节1"],"details":["注意细节1"],"foreshadows":["伏笔1"]}\n'
        '已有可选人物：${people.isEmpty ? '（暂无）' : people}\n'
        '已有可选设定：${places.isEmpty ? '（暂无）' : places}\n'
        '要求：每个列表可写多条；人物和设定必须填上面已有的名字；伏笔写作者自己定的伏笔，不要自己编设定。';
  }

  /// 用与正文完全相同的编辑器写这一小节：EditorPage 临时内容模式。
  /// 编辑器保存时回调写回本节正文，小节页仍需点右上角「保存」落盘。
  Future<void> _openBodyEditor() async {
    final sec = _sec;
    if (sec == null) return;
    final title = '${widget.chapterTitle} · ${sec.title}';
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(
          bookId: widget.bookId,
          chapterId: sec.id,
          scratchBody: _body.text,
          scratchTitle: title,
          onScratchChanged: (text) {
            if (text == _body.text) return;
            if (!mounted) return;
            setState(() {
              _body.text = text;
              _dirty = true;
            });
          },
        ),
      ),
    );
  }

  /// 用与正文完全相同的大编辑器写某一条场景/情节/细节/伏笔。
  /// scratch 模式只读入这条文本、保存只回调，不写章节文件。
  Future<void> _openEntryEditor(
    List<TextEditingController> list,
    int index,
    String label,
  ) async {
    if (index < 0 || index >= list.length) return;
    final title = '${widget.chapterTitle} · ${_sec?.title ?? ''} · $label${index + 1}';
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EditorPage(
          bookId: widget.bookId,
          chapterId: _sec?.id ?? widget.chapterId,
          scratchBody: list[index].text,
          scratchTitle: title,
          onScratchChanged: (text) {
            if (!mounted || index >= list.length) return;
            if (list[index].text == text) return;
            setState(() {
              list[index].text = text;
              _dirty = true;
            });
          },
        ),
      ),
    );
  }

  void _clearBody() {
    setState(() {
      _body.text = '';
      _dirty = true;
    });
  }

  Future<void> _pasteBodyFromClipboard() async {
    final text = await readClipboardText(context);
    if (text == null) return;
    final len = text.replaceAll(RegExp(r'\s'), '').length;
    setState(() {
      _body.text = text;
      _dirty = true;
    });
    _bodyTile.expand();
    if (mounted) toast(context, '已粘贴 $len 字到本节正文');
  }

  Future<void> _importConfigFromClipboard() async {
    final extras = _extras;
    final sec = _sec;
    if (extras == null || sec == null) return;
    final text = await readClipboardText(context);
    if (text == null) return;
    AiSectionImport imported;
    try {
      imported = parseAiSectionImport(text, extras);
    } on FormatException catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('没看懂剪贴板里的内容'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: SelectableText(
                '${e.message}\n\n支持两种格式：\n'
                '1）JSON：\n'
                '{"characters":["江云"],"locations":["406寝室"],"scenes":["……"],"plots":["……"],"details":["……"],"foreshadows":["……"]}\n\n'
                '2）带标题的文本：\n'
                '【人物】江云、王浩\n'
                '【设定】地点·406寝室\n'
                '【场景描写】四个大学生在寝室里打游戏\n'
                '【情节】为一段视频争吵\n'
                '【注意细节】只有江云信任胖子\n'
                '【伏笔】视频拍摄者失踪',
                style: const TextStyle(fontSize: 12, height: 1.6),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(text: _sectionRequestTemplate()),
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) toast(context, '请求模板已复制，发给 AI 后把返回内容粘回来');
              },
              child: const Text('复制请求模板', style: TextStyle(fontSize: 12)),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          ],
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      final src = _clone(sec);
      if (imported.characterIds.isNotEmpty) {
        src.characterIds = [...imported.characterIds];
      }
      if (imported.locationIds.isNotEmpty) {
        src.locationIds = [...imported.locationIds];
      }
      if (imported.scenes.isNotEmpty) src.scenes = [...imported.scenes];
      if (imported.plots.isNotEmpty) src.plots = [...imported.plots];
      if (imported.details.isNotEmpty) src.details = [...imported.details];
      if (imported.foreshadows.isNotEmpty) {
        src.foreshadows = [...imported.foreshadows];
      }
      sec
        ..characterIds = [...src.characterIds]
        ..locationIds = [...src.locationIds]
        ..scenes = [...src.scenes]
        ..plots = [...src.plots]
        ..details = [...src.details]
        ..foreshadows = [...src.foreshadows];
      _reloadControllers(src);
      _dirty = true;
    });
    final counts = <String>[
      if (imported.characterIds.isNotEmpty) '人物 ${imported.characterIds.length}',
      if (imported.locationIds.isNotEmpty) '设定 ${imported.locationIds.length}',
      if (imported.scenes.isNotEmpty) '场景 ${imported.scenes.length}',
      if (imported.plots.isNotEmpty) '情节 ${imported.plots.length}',
      if (imported.details.isNotEmpty) '细节 ${imported.details.length}',
      if (imported.foreshadows.isNotEmpty) '伏笔 ${imported.foreshadows.length}',
    ];
    final unmatched = imported.unmatched.isEmpty
        ? ''
        : '；未匹配：${imported.unmatched.join('、')}（先在人物卡/设定里建档）';
    toast(context, '已导入 ${counts.isEmpty ? '0 条' : counts.join(' · ')}$unmatched');
  }

  Future<void> _persistNow() async {
    final state = _state;
    final sec = _sec;
    if (state == null || sec == null) return;
    _collect();
    await state.saveExtras(widget.bookId);
    _saved = _clone(sec);
    if (mounted) setState(() => _dirty = false);
  }

  Future<void> _manualSave() async {
    await _persistNow();
    if (mounted) toast(context, '已保存');
  }

  void _reloadControllers(AiSection src) {
    for (final c in [..._scenes, ..._plots, ..._details, ..._foreshadows]) {
      c.dispose();
    }
    _scenes
      ..clear()
      ..addAll(src.scenes.map((e) => TextEditingController(text: e)));
    _plots
      ..clear()
      ..addAll(src.plots.map((e) => TextEditingController(text: e)));
    _details
      ..clear()
      ..addAll(src.details.map((e) => TextEditingController(text: e)));
    _foreshadows
      ..clear()
      ..addAll(src.foreshadows.map((e) => TextEditingController(text: e)));
    _body.text = src.body;
    for (final c in [..._scenes, ..._plots, ..._details, ..._foreshadows]) {
      c.addListener(_markDirty);
    }
  }

  Future<void> _resetContent() async {
    final sec = _sec;
    final saved = _saved;
    if (sec == null || saved == null) return;
    final ok = await confirm(
      context,
      title: '重置这个小节的内容？',
      message: '还没保存的修改会全部丢失。',
      confirm: '重置',
      danger: true,
    );
    if (ok != true || !mounted) return;
    setState(() {
      sec
        ..characterIds = [...saved.characterIds]
        ..locationIds = [...saved.locationIds]
        ..scenes = [...saved.scenes]
        ..plots = [...saved.plots]
        ..details = [...saved.details]
        ..foreshadows = [...saved.foreshadows]
        ..body = saved.body;
      _reloadControllers(saved);
      _dirty = false;
    });
    toast(context, '已重置');
  }

  int get _chapterNo => _book == null ? 0 : chapterNumber(_book!, widget.chapterId);

  CharacterStage? _stageOf(CharacterCard c) {
    final no = _chapterNo;
    for (final s in c.stages) {
      final b = s.chapterBinding.trim();
      if (b.isNotEmpty) {
        if (chapterMatchesBinding(b, no)) return s;
      } else if (s.chapterId == widget.chapterId) {
        return s;
      }
    }
    return null;
  }

  Future<void> _editStage(CharacterCard c) async {
    final stage = _stageOf(c);
    var binding = stage?.chapterBinding ?? '';
    if (binding.trim().isEmpty && stage != null && stage.chapterId.isNotEmpty) {
      final n = _book == null ? 0 : chapterNumber(_book!, stage.chapterId);
      if (n > 0) binding = '$n';
    }
    final age = TextEditingController(text: stage?.age ?? c.age);
    final appearance = TextEditingController(text: stage?.appearance ?? c.appearance);
    final feature = TextEditingController(text: stage?.feature ?? c.personality);
    final specialty = TextEditingController(text: stage?.specialty ?? c.specialty);
    final background = TextEditingController(text: stage?.background ?? c.background);
    final relations = TextEditingController(text: stage?.relations ?? c.relations);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${c.name} · ${widget.chapterTitle}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('设置这个角色在某些章节的状态；不设则沿用人物卡默认。',
                      style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
                  const SizedBox(height: 8),
                  ChapterBindingField(
                    value: binding,
                    onChanged: (v) => setLocal(() => binding = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: age,
                    decoration: const InputDecoration(labelText: '年龄', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: appearance,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(
                      labelText: '外貌', isDense: true, alignLabelWithHint: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: feature,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '性格', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: specialty,
                    decoration: const InputDecoration(labelText: '特长 / 本事（不导出）', isDense: true),
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: background,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '背景 / 处境', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: relations,
                    minLines: 2,
                    maxLines: null,
                    decoration: const InputDecoration(labelText: '人物关系', isDense: true),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (binding.trim().isEmpty) {
                  toast(ctx, '先设置绑定章节');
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
    if (ok == true && mounted) {
      c.stages.removeWhere((s) {
        final b = s.chapterBinding.trim();
        return b == binding.trim() || s.chapterId == widget.chapterId;
      });
      c.stages.add(CharacterStage(
        chapterBinding: binding.trim(),
        age: age.text.trim(),
        appearance: appearance.text.trim(),
        feature: feature.text.trim(),
        specialty: specialty.text.trim(),
        background: background.text.trim(),
        relations: relations.text.trim(),
      ));
      await _persistNow();
      if (mounted) setState(() {});
    }
  }

  Future<void> _pickCharacters() async {
    final e = _extras!;
    final sec = _sec!;
    if (e.characters.isEmpty) {
      toast(context, '还没有人物卡片，先去「人物」页添加');
      return;
    }
    final no = _chapterNo;
    final result = await pickCardsFromFolders(
      context: context,
      title: '选择人物',
      selected: sec.characterIds.toSet(),
      groups: e.characterGroups,
      showChapterFilter: true,
      items: [
        for (final c in e.characters)
          CardPickItem(
            id: c.id,
            name: c.name,
            subtitle: [c.role, c.background, c.personality]
                .where((s) => s.trim().isNotEmpty)
                .join(' · '),
            group: c.group,
            chapterMatch: chapterMatchesBinding(c.chapterBinding, no),
            unbound: isUnboundBinding(c.chapterBinding),
          ),
      ],
    );
    if (result == null || !mounted) return;
    setState(() {
      sec.characterIds = result.toList();
      _dirty = true;
    });
  }

  Future<void> _pickSettings() async {
    final e = _extras!;
    final sec = _sec!;
    final places = e.world;
    if (places.isEmpty) {
      toast(context, '还没有设定，先去「设定」页添加');
      return;
    }
    final no = _chapterNo;
    final result = await pickCardsFromFolders(
      context: context,
      title: '选择设定',
      selected: sec.locationIds.toSet(),
      groups: e.worldGroups,
      showChapterFilter: true,
      items: [
        for (final p in places)
          CardPickItem(
            id: p.id,
            name: p.title,
            subtitle: p.content,
            group: p.group,
            chapterMatch: chapterMatchesBinding(p.chapterBinding, no),
            unbound: isUnboundBinding(p.chapterBinding),
          ),
      ],
    );
    if (result == null || !mounted) return;
    setState(() {
      sec.locationIds = result.toList();
      _dirty = true;
    });
  }

  /// 已选设定按分类归组，保持 world 里的出现顺序。
  List<String> _settingCategories(List<WorldEntry> items) {
    final out = <String>[];
    for (final w in items) {
      final cat = w.category.trim().isEmpty ? '设定' : w.category.trim();
      if (!out.contains(cat)) out.add(cat);
    }
    return out;
  }

  void _addEntry(List<TextEditingController> list) {
    final ctrl = TextEditingController();
    ctrl.addListener(_markDirty);
    setState(() {
      list.add(ctrl);
      _dirty = true;
    });
  }

  void _removeEntry(List<TextEditingController> list, int i) {
    setState(() {
      final c = list.removeAt(i);
      c.dispose();
      _dirty = true;
    });
  }

  String _prompt() {
    final e = _extras!;
    final sec = _sec!;
    final buf = StringBuffer();
    final sections = e.aiPrompts[widget.chapterId]?.sections ?? const <AiSection>[];
    final idx = sections.indexWhere((item) => item.id == sec.id);
    final no = idx < 0 ? 1 : idx + 1;
    buf.writeln('你是中文网文作者。请为章节《${widget.chapterTitle}》的小节《${sec.title}》写一段小说正文，只返回正文文本，不要 JSON、不要解释、不要标题。');
    buf.writeln('同一章的不同小节是按顺序拼接成完整章节的：小节1 → 小节2 → …。现在写的是第$no小节（共 ${sections.isEmpty ? 1 : sections.length} 小节），要接住前面小节的收尾，不要重复已经写过的内容。');
    for (var i = 0; i < idx; i++) {
      final prev = sections[i].body.trim();
      if (prev.isEmpty) continue;
      buf.writeln('\n【前面小节${i + 1}：${sections[i].title}（正文）】');
      buf.writeln(prev);
    }
    final people = e.characters
        .where((c) => sec.characterIds.contains(c.id))
        .toList();
    if (people.isNotEmpty) {
      buf.writeln('\n【人物】');
      for (var i = 0; i < people.length; i++) {
        final c = people[i];
        final n = i + 1;
        final stage = _stageOf(c);
        final feature = (stage?.feature.trim().isNotEmpty ?? false)
            ? stage!.feature.trim()
            : c.personality.trim();
        final background = (stage?.background.trim().isNotEmpty ?? false)
            ? stage!.background.trim()
            : c.background.trim();
        final relations = (stage?.relations.trim().isNotEmpty ?? false)
            ? stage!.relations.trim()
            : c.relations.trim();
        final specialty = (stage?.specialty.trim().isNotEmpty ?? false)
            ? stage!.specialty.trim()
            : c.specialty.trim();
        final gender = c.gender.trim();
        final age = (stage?.age.trim().isNotEmpty ?? false)
            ? stage!.age.trim()
            : c.age.trim();
        final appearance = (stage?.appearance.trim().isNotEmpty ?? false)
            ? stage!.appearance.trim()
            : c.appearance.trim();
        buf.writeln('人物$n：${c.name}');
        if (gender.isNotEmpty) buf.writeln('人物$n性别：$gender');
        if (age.isNotEmpty) buf.writeln('人物$n年龄：$age');
        if (appearance.isNotEmpty) buf.writeln('人物$n外貌：$appearance');
        if (feature.isNotEmpty) buf.writeln('人物$n性格：$feature');
        if (specialty.isNotEmpty) buf.writeln('人物$n特长：$specialty');
        if (background.isNotEmpty) buf.writeln('人物$n背景：$background');
        if (relations.isNotEmpty) buf.writeln('人物$n关系：$relations');
      }
    }
    final places = e.world
        .where((w) => sec.locationIds.contains(w.id))
        .toList();
    if (places.isNotEmpty) {
      buf.writeln('\n【设定】');
      for (var i = 0; i < places.length; i++) {
        final n = i + 1;
        buf.writeln('设定$n：${places[i].title}');
        if (places[i].content.trim().isNotEmpty) {
          buf.writeln('设定$n说明：${places[i].content.trim()}');
        }
      }
    }
    void section(String title, String prefix, List<TextEditingController> list) {
      final items = list.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
      if (items.isEmpty) return;
      buf.writeln('\n【$title】');
      for (var i = 0; i < items.length; i++) {
        buf.writeln('$prefix${i + 1}：${items[i]}');
      }
    }

    section('场景描写', '场景描写', _scenes);
    section('情节描写', '情节', _plots);
    section('注意细节', '注意细节', _details);
    section('伏笔', '伏笔', _foreshadows);
    if (_foreshadows.any((c) => c.text.trim().isNotEmpty)) {
      buf.writeln('\n伏笔按上面列出的来，不要自己新增或改动伏笔。');
    }
    buf.writeln('\n请直接输出第$no小节的小说正文：每段 1~2 句，结尾停在动作或悬念上；不要 JSON、不要复述设定、不要写小节标题。');
    return buf.toString();
  }

  Future<void> _export() async {
    await _persistNow();
    if (!mounted) return;
    final safeName = '${_book?.title ?? '作品'}-${widget.chapterTitle}-${_sec?.title ?? ''}-AI助写'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '$safeName.txt',
      bytes: utf8.encode(_prompt()),
      mimeType: 'text/plain',
      dialogTitle: '导出 AI 助写提示词',
    );
    if (!mounted) return;
    if (uri != null) toast(context, '已导出提示词');
  }

  Future<void> _copy() async {
    await _persistNow();
    await Clipboard.setData(ClipboardData(text: _prompt()));
    if (mounted) toast(context, '提示词已复制');
  }

  Widget _header(String title, {VoidCallback? onAdd, String addLabel = '添加'}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Text(title,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (onAdd != null)
              TextButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 16),
                label: Text(addLabel, style: const TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
        ),
      );

  Widget _entryList(
    List<TextEditingController> list,
    String label,
    String hint,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('还没有$label，点右上角「添加」',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            ),
          for (var i = 0; i < list.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: SizedBox(
                      width: 22,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          for (final r in '$label${i + 1}'.runes)
                            Text(String.fromCharCode(r),
                                style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.5,
                                    color: AppColors.accent)),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: list[i],
                      minLines: 2,
                      maxLines: null,
                      decoration: InputDecoration(hintText: hint, isDense: true),
                      style: const TextStyle(fontSize: 13, height: 1.6),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: '在大界面编辑',
                        onPressed: () => _openEntryEditor(list, i, label),
                        icon: const Icon(Icons.open_in_full, size: 16, color: AppColors.accent),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                      ),
                      IconButton(
                        tooltip: '删除这一条',
                        onPressed: () => _removeEntry(list, i),
                        icon: const Icon(Icons.close, size: 16, color: AppColors.inkSoft),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final e = _extras;
    final sec = _sec;
    if (e == null || sec == null) {
      return Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(title: Text(widget.chapterTitle)),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final selectedChars = e.characters
        .where((c) => sec.characterIds.contains(c.id))
        .toList();
    final selectedPlaces = e.world
        .where((w) => sec.locationIds.contains(w.id))
        .toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('${widget.chapterTitle} · ${sec.title}'),
        actions: [
          TextButton(onPressed: _resetContent, child: const Text('重置')),
          TextButton(onPressed: _manualSave, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          _header('人物', onAdd: _pickCharacters, addLabel: '选择人物'),
          if (selectedChars.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('还没有选人物',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final c in selectedChars)
                  _selectableChip(
                    key: 'c:${c.id}',
                    label: c.name,
                    labelColor: _stageOf(c) != null ? AppColors.accent : AppColors.ink,
                    onTap: () => _editStage(c),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          _header('设定', onAdd: _pickSettings, addLabel: '选择设定'),
          if (selectedPlaces.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('还没有选设定',
                  style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft)),
            )
          else
            for (final cat in _settingCategories(selectedPlaces))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(cat,
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.inkSoft)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final w in selectedPlaces
                            .where((x) => x.category.trim() == cat))
                          _selectableChip(
                            key: 'w:${w.id}',
                            label: w.title,
                            labelColor: AppColors.ink,
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => WorldEditPage(
                                    bookId: widget.bookId,
                                    categories: const [
                                      '地点', '势力', '物品', '功法', '设定', '其他'
                                    ],
                                    defaultCategory: w.category,
                                    entry: w,
                                  ),
                                ),
                              );
                              if (mounted) _load();
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          _header('场景描写', onAdd: () => _addEntry(_scenes), addLabel: '添加场景'),
          _entryList(_scenes, '场景描写', '例如：四个大学生在寝室里打游戏……'),
          const SizedBox(height: 12),
          _header('情节描写', onAdd: () => _addEntry(_plots), addLabel: '添加情节'),
          _entryList(_plots, '情节', '这一段发生什么，例如：为一段坟场视频争吵……'),
          const SizedBox(height: 12),
          _header('注意细节', onAdd: () => _addEntry(_details), addLabel: '添加细节'),
          _entryList(_details, '注意细节', '例如：只有江云信任胖子；王浩全程害怕……'),
          const SizedBox(height: 12),
          _header('伏笔', onAdd: () => _addEntry(_foreshadows), addLabel: '添加伏笔'),
          _entryList(_foreshadows, '伏笔', '自己写这一章要埋或要收的伏笔，例如：主角捡到的旧钥匙先不解释，只露个刻痕……'),
          const SizedBox(height: 12),
          // 「打开正文编辑」独立成一行常驻，不用展开正文区再往下翻
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openBodyEditor,
              icon: const Icon(Icons.edit_note_outlined, size: 16),
              label: const Text('打开正文编辑', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 38),
              ),
            ),
          ),
          const SizedBox(height: 6),
          ExpansionTile(
            controller: _bodyTile,
            initiallyExpanded: false,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    _body.text.trim().isEmpty
                        ? '本节正文（点开查看 / 编辑）'
                        : '本节正文 · ${_body.text.replaceAll(RegExp(r'\s'), '').length} 字',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _pasteBodyFromClipboard,
                  icon: const Icon(Icons.content_paste_go_outlined, size: 15),
                  label: const Text('从剪贴板粘贴', style: TextStyle(fontSize: 11.5)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
            children: [
              const Text('AI 返回的小说正文贴在这里；同一章多个小节按顺序拼接成完整章节。',
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft)),
              const SizedBox(height: 6),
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
                    if (_body.text.trim().isEmpty)
                      const Text('（还没有正文：点上面「从剪贴板粘贴」，或打开编辑自己写）',
                          style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft))
                    else
                      SelectableText(
                        _body.text,
                        style: const TextStyle(fontSize: 13, height: 1.7),
                      ),
                    if (_body.text.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: _clearBody,
                          icon: const Icon(Icons.delete_outline, size: 15),
                          label: const Text('清空', style: TextStyle(fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(0, 38),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _importConfigFromClipboard,
              icon: const Icon(Icons.tune, size: 15),
              label: const Text('从剪贴板导入配置（人物 / 场景 / 伏笔等）',
                  style: TextStyle(fontSize: 11.5)),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_all_outlined, size: 16),
                  label: const Text('复制提示词', style: TextStyle(fontSize: 11.5)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 38),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _export,
                  icon: const Icon(Icons.ios_share, size: 16),
                  label: const Text('导出提示词', style: TextStyle(fontSize: 11.5)),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 38),
                  ),
                ),
              ),
            ],
          ),

        ],
      ),
    ),
    );
  }
}
