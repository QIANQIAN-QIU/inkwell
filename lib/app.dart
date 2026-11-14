import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/theme.dart';
import 'ui/common.dart';
import 'ui/lock_page.dart';
import 'data/repository.dart';
import 'state/app_state.dart';
import 'ui/settings_page.dart';
import 'ui/shelf_page.dart';
import 'ui/stats_page.dart';
import 'ui/tools_page.dart';

/// 把 AppState 挂到 Widget 树上，子页面用 AppScope.of(context)。
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope 未挂载');
    return scope!.notifier!;
  }

  /// 不订阅刷新（用于回调里读数据）。
  static AppState read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope 未挂载');
    return scope!.notifier!;
  }
}

class InkwellApp extends StatelessWidget {
  const InkwellApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: '墨匣',
        debugShowCheckedModeBanner: false,
        // 不配这个，长按选词弹出来的就是英文 Cut / Copy / Paste
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildAppTheme(),
        // 锁定层必须挂在 Navigator 之上，否则进到编辑器路由后会被压在下面
        builder: (context, child) => LockHost(child: child ?? const SizedBox.shrink()),
        home: const HomeShell(),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  Timer? _autoSyncTimer;

  static const _pages = [ShelfPage(), StatsPage(), ToolsPage(), SettingsPage()];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 首帧之后再弹，避免和书架初次布局抢同一帧
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkPendingDrafts());
    // 桌面上没有「退出前」这种可靠时机，靠定时器兜住长时间写作
    _autoSyncTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      if (!mounted) return;
      AppScope.read(context).autoSync();
    });
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (mounted) AppScope.read(context).setForeground(resumed);
    // 切后台 / 最小化时本机数据可能刚写过，顺手推一次
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (mounted) AppScope.read(context).autoSync();
    }
  }

  /// 草稿只在「正文没能成功落盘」时才会残留，
  /// 所以扫到它基本等同于「上次没正常退出」，值得打扰用户一次。
  Future<void> _checkPendingDrafts() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    final drafts = await state.pendingDrafts();
    if (drafts.isEmpty || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DraftRecoveryDialog(drafts: drafts),
    );
  }

  DateTime? _seenUnlock;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.lastUnlockAt != null && state.lastUnlockAt != _seenUnlock) {
      _seenUnlock = state.lastUnlockAt;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) toast(context, '目标完成，已自动解锁');
      });
    }
    final wide = MediaQuery.sizeOf(context).width >= 900;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.all,
              backgroundColor: AppColors.paper,
              indicatorColor: AppColors.accentSoft,
              selectedIconTheme: const IconThemeData(color: AppColors.accent),
              selectedLabelTextStyle: const TextStyle(color: AppColors.accent, fontSize: 12),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.menu_book_outlined),
                  selectedIcon: Icon(Icons.menu_book),
                  label: Text('书架'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights),
                  label: Text('统计'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.auto_awesome_outlined),
                  selectedIcon: Icon(Icons.auto_awesome),
                  label: Text('工具'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.tune_outlined),
                  selectedIcon: Icon(Icons.tune),
                  label: Text('设置'),
                ),
              ],
            ),
            const VerticalDivider(width: 0.7),
            Expanded(child: IndexedStack(index: _index, children: _pages)),
          ],
        ),
      );
    }

    return Scaffold(
      body: IndexedStack(index: _index, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        backgroundColor: AppColors.surface,
        indicatorColor: AppColors.accentSoft,
        height: 62,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.menu_book_outlined), selectedIcon: Icon(Icons.menu_book), label: '书架'),
          NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: '统计'),
          NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: '工具'),
          NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune), label: '设置'),
        ],
      ),
    );
  }
}


/// 启动时的草稿恢复面板。
///
/// 不做「自动静默恢复」：草稿可能是一段废弃的实验文字，
/// 直接盖回正文反而是灾难。让用户看着预览自己决定。
class _DraftRecoveryDialog extends StatefulWidget {
  const _DraftRecoveryDialog({required this.drafts});

  final List<DraftInfo> drafts;

  @override
  State<_DraftRecoveryDialog> createState() => _DraftRecoveryDialogState();
}

class _DraftRecoveryDialogState extends State<_DraftRecoveryDialog> {
  late final List<DraftInfo> _pending = [...widget.drafts];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('发现未保存的内容'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '上次退出时这些章节没来得及写回正文。可以逐条恢复，也可以直接丢弃。',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft, height: 1.6),
            ),
            const SizedBox(height: 14),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _pending.length,
                separatorBuilder: (_, _) => const Divider(height: 14),
                itemBuilder: (_, i) => _tile(_pending[i]),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (_pending.length > 1)
          TextButton(
            onPressed: _discardAll,
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('全部丢弃'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后处理'),
        ),
      ],
    );
  }

  Widget _tile(DraftInfo d) {
    final state = AppScope.read(context);
    final book = state.bookById(d.bookId);
    final chapter = book == null
        ? null
        : state.flatChapters(book).where((c) => c.id == d.chapterId).firstOrNull;
    final alive = book != null && chapter != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                alive ? '${book.title} · ${chapter.title}' : '章节已不存在',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            Text(_ago(d.savedAt),
                style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          d.preview.isEmpty ? '（空白）' : d.preview,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, height: 1.55, color: AppColors.inkSoft),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text('${d.length} 字符',
                style: const TextStyle(fontSize: 10.5, color: AppColors.inkSoft)),
            const Spacer(),
            TextButton(
              onPressed: () => _discard(d),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: AppColors.inkSoft,
              ),
              child: const Text('丢弃', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: alive ? () => _restore(d) : null,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              child: const Text('恢复', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _restore(DraftInfo d) async {
    final state = AppScope.read(context);
    await state.acceptDraft(d);
    if (!mounted) return;
    _remove(d);
  }

  Future<void> _discard(DraftInfo d) async {
    final state = AppScope.read(context);
    await state.discardDraft(d);
    if (!mounted) return;
    _remove(d);
  }

  Future<void> _discardAll() async {
    final state = AppScope.read(context);
    for (final d in [..._pending]) {
      await state.discardDraft(d);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _remove(DraftInfo d) {
    setState(() => _pending.remove(d));
    if (_pending.isEmpty) Navigator.of(context).pop();
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }
}
