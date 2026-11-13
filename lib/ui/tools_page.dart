import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/theme.dart';
import '../core/wordcount.dart';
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
                    icon: Icons.badge_outlined,
                    title: '取名器',
                    subtitle: '人名 · 地名 · 门派 · 法宝，一次给十个',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NameGenPage())),
                  ),
                  _ToolCard(
                    icon: Icons.lightbulb_outline,
                    title: '灵感骰子',
                    subtitle: '冲突、场景、转折随机组合，专治「写不下去」',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const InspirationPage())),
                  ),
                  _ToolCard(
                    icon: Icons.fact_check_outlined,
                    title: '文本体检',
                    subtitle: '空章、重复标点、超长段落、半角标点混用',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CheckupPage())),
                  ),
                  _ToolCard(
                    icon: Icons.gpp_maybe_outlined,
                    title: '敏感词',
                    subtitle: '自己维护词表，全书扫描 + 编辑器内高亮',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SensitivePage())),
                  ),
                  _ToolCard(
                    icon: Icons.calculate_outlined,
                    title: '字数换算',
                    subtitle: '字数 / 阅读时长 / 稿费估算',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WordMathPage())),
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

// ---------------- 取名器 ----------------

class NameGenPage extends StatefulWidget {
  const NameGenPage({super.key});

  @override
  State<NameGenPage> createState() => _NameGenPageState();
}

class _NameGenPageState extends State<NameGenPage> {
  final _rand = Random();
  String _mode = '人名';
  String _gender = '男';
  List<String> _results = [];

  static const _modes = ['人名', '地名', '门派', '法宝', '称号'];

  static const _surnames = [
    '赵', '钱', '孙', '李', '周', '吴', '郑', '王', '冯', '陈', '褚', '卫', '蒋', '沈', '韩', '杨',
    '朱', '秦', '尤', '许', '何', '吕', '施', '张', '孔', '曹', '严', '华', '金', '魏', '陶', '姜',
    '谢', '邹', '柏', '章', '云', '苏', '潘', '葛', '范', '彭', '鲁', '韦', '马', '苗', '方', '俞',
    '任', '袁', '柳', '鲍', '史', '唐', '费', '岑', '薛', '雷', '贺', '倪', '汤', '罗', '安', '顾',
  ];

  static const _maleChars = [
    '尘', '渊', '衍', '珩', '朔', '霄', '烬', '决', '岐', '骁', '琛', '屿', '亭', '舟', '川', '岳',
    '峥', '岚', '松', '柏', '梧', '砚', '墨', '白', '玄', '苍', '冽', '寒', '昀', '昭', '曜', '临',
    '野', '渡', '戈', '戟', '樾', '霈', '珩', '璋', '珣', '琅',
  ];

  static const _femaleChars = [
    '婉', '清', '妤', '嫣', '颜', '棠', '苓', '沅', '汐', '洛', '湘', '澄', '眠', '然', '微', '语',
    '谣', '笙', '箫', '琴', '玉', '瑾', '瑶', '琳', '玥', '璇', '绮', '绫', '莞', '茯', '苓', '菀',
    '蕤', '霜', '露', '萤', '檀', '柔', '嫣', '初',
  ];

  static const _placePre = ['青', '云', '苍', '落', '玄', '白', '赤', '九', '幽', '寒', '太', '玉', '灵', '天', '星', '月', '雾', '霜', '雪', '龙', '虎', '凤'];
  static const _placeSuf = ['山', '城', '谷', '渊', '州', '海', '林', '峰', '崖', '关', '渡', '原', '泽', '岛', '洞', '墟', '川'];

  static const _sectPre = ['太虚', '玄天', '青云', '落霞', '万剑', '百花', '幽冥', '苍梧', '九霄', '归元', '寒山', '琉璃', '破军', '天枢'];
  static const _sectSuf = ['宗', '门', '阁', '殿', '教', '观', '寺', '府', '书院', '山庄'];

  static const _artifactPre = ['玄', '定', '破', '诛', '太', '混', '紫', '九', '赤', '镇'];
  static const _artifactSuf = ['剑', '刀', '塔', '幡', '珠', '印', '钟', '镜', '琴', '笛', '鼎', '葫芦'];

  static const _titlePre = ['碎星', '斩月', '无相', '追风', '听雨', '焚天', '沉渊', '问道', '扶摇', '踏雪'];
  static const _titleSuf = ['剑仙', '真人', '尊者', '散人', '上人', '道人', '客', '君', '侯', '生'];

  @override
  void initState() {
    super.initState();
    _generate();
  }

  String pick(List<String> list) => list[_rand.nextInt(list.length)];

  void _generate() {
    final out = <String>[];
    for (var i = 0; i < 10; i++) {
      switch (_mode) {
        case '人名':
          final chars = _gender == '男' ? _maleChars : _femaleChars;
          final two = _rand.nextBool();
          out.add('${pick(_surnames)}${pick(chars)}${two ? pick(chars) : ''}');
        case '地名':
          out.add(_rand.nextBool()
              ? '${pick(_placePre)}${pick(_placeSuf)}'
              : '${pick(_placePre)}${pick(_placePre)}${pick(_placeSuf)}');
        case '门派':
          out.add('${pick(_sectPre)}${pick(_sectSuf)}');
        case '法宝':
          out.add('${pick(_artifactPre)}${pick(_artifactSuf)}');
        case '称号':
          out.add('${pick(_titlePre)}${pick(_titleSuf)}');
      }
    }
    setState(() => _results = out.toSet().toList());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('取名器')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _modes
                        .map((m) => Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(m),
                                selected: _mode == m,
                                onSelected: (_) {
                                  setState(() => _mode = m);
                                  _generate();
                                },
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  color: _mode == m ? Colors.white : AppColors.inkSoft,
                                ),
                                selectedColor: AppColors.accent,
                                showCheckmark: false,
                              ),
                            ))
                        .toList(),
                  ),
                ),
                if (_mode == '人名') ...[
                  const SizedBox(height: 8),
                  Row(
                    children: ['男', '女']
                        .map((g) => Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(g),
                                selected: _gender == g,
                                onSelected: (_) {
                                  setState(() => _gender = g);
                                  _generate();
                                },
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  color: _gender == g ? Colors.white : AppColors.inkSoft,
                                ),
                                selectedColor: AppColors.accent,
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                              ),
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _results.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 3.2,
              ),
              itemBuilder: (context, i) => InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: _results[i]));
                  toast(context, '已复制「${_results[i]}」');
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.line, width: 0.7),
                  ),
                  child: Text(_results[i],
                      style: const TextStyle(fontSize: 16, letterSpacing: 2, fontWeight: FontWeight.w500)),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _generate,
                  icon: const Icon(Icons.casino_outlined, size: 18),
                  label: const Text('换一批'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- 灵感骰子 ----------------

class InspirationPage extends StatefulWidget {
  const InspirationPage({super.key});

  @override
  State<InspirationPage> createState() => _InspirationPageState();
}

class _InspirationPageState extends State<InspirationPage> {
  final _rand = Random();
  List<String> _cards = [];

  static const _conflicts = [
    '主角必须在两日内拿到某样东西，否则会失去一个重要的人',
    '一个多年不见的旧识突然出现，带着主角最不想被知道的秘密',
    '队伍里出现了内鬼，但证据指向的是最不可能的人',
    '主角救下的人，正是当年害死自己师门的那一派的少主',
    '一件本该毁掉的东西，出现在别人的手里',
    '主角被迫在一场必输的比试中出场',
    '最信任的长辈留下一句没头没尾的话就消失了',
    '主角的身份被人当众戳穿，而戳穿他的人有备而来',
    '一个承诺必须在今天兑现，但实现它的代价是背叛另一个承诺',
    '主角得到了想要的东西，却发现它需要用一个无辜者来换',
  ];

  static const _scenes = [
    '雨夜的破庙',
    '人声鼎沸的拍卖行',
    '宗门大比的擂台边',
    '只点了一盏灯的船舱',
    '城墙上，风很大',
    '灵堂后面的柴房',
    '满是灰尘的旧书阁',
    '悬崖边的石阶',
    '深夜的厨房',
    '荒废多年的矿洞',
  ];

  static const _turns = [
    '这个时候，最不该出现的人推门进来了',
    '主角以为自己赢了，直到看见对方手里的东西',
    '一句话让全场安静下来',
    '有人在暗处笑了一声',
    '远处传来钟声，所有人都变了脸色',
    '主角突然意识到，自己从一开始就搞错了对象',
    '一个无关紧要的细节，成了唯一的破绽',
    '对方没有还手，只是后退了一步',
    '多年后回想，转折其实发生在这里',
    '主角说了一句真话，反而没人信',
  ];

  static const _twists = [
    '把视角切到反派，让他也在为同一件事发愁',
    '让配角做一次主角不会做的选择',
    '把时间线往前拨三天，重新讲一遍',
    '让一个已经「死了」的人留下痕迹',
    '把结果提前告诉读者，只藏住原因',
    '让最顺利的那条路，正好通向最坏的结局',
  ];

  @override
  void initState() {
    super.initState();
    _roll();
  }

  String pick(List<String> l) => l[_rand.nextInt(l.length)];

  void _roll() {
    setState(() {
      _cards = [
        pick(_conflicts),
        pick(_scenes),
        pick(_turns),
        pick(_twists),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    const labels = ['冲突', '场景', '转折', '结构'];
    const icons = [Icons.bolt_outlined, Icons.place_outlined, Icons.swap_calls_outlined, Icons.schema_outlined];

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('灵感骰子')),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(22, 4, 22, 14),
            child: Text(
              '四张牌凑一个能写的场面。不满意就再摇一次——摇到你想动笔为止。',
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft, height: 1.6),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              itemCount: _cards.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, i) => Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.line, width: 0.7),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icons[i], size: 18, color: AppColors.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(labels[i],
                              style: const TextStyle(fontSize: 10.5, color: AppColors.accent, letterSpacing: 1)),
                          const SizedBox(height: 5),
                          Text(_cards[i], style: const TextStyle(fontSize: 14, height: 1.65)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_all_outlined, size: 16),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _cards.join('\n')));
                        toast(context, '四张牌已复制');
                      },
                      tooltip: '复制全部',
                    ),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _roll,
                  icon: const Icon(Icons.casino_outlined, size: 18),
                  label: const Text('再摇一次'),
                ),
              ),
            ),
          ),
        ],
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

  Future<void> _run() async {
    final state = AppScope.read(context);
    setState(() {
      _running = true;
      _issues = [];
    });
    final issues = <_Issue>[];
    for (final book in state.books) {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('文本体检')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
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
                ? const EmptyState(icon: Icons.fact_check_outlined, title: '还没检查', description: '点右上角「开始检查」')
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

// ---------------- 字数换算 ----------------

class WordMathPage extends StatefulWidget {
  const WordMathPage({super.key});

  @override
  State<WordMathPage> createState() => _WordMathPageState();
}

class _WordMathPageState extends State<WordMathPage> {
  final _controller = TextEditingController();
  int _words = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minutes = TextCounter.readingMinutes(_words);
    final hours = minutes / 60;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('字数换算')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(hintText: '输入字数，例如 300000'),
            onChanged: (v) => setState(() => _words = int.tryParse(v.trim()) ?? 0),
          ),
          const SizedBox(height: 18),
          _row('按 400 字/分钟阅读', minutes >= 60
              ? '约 ${hours.toStringAsFixed(1)} 小时'
              : '$minutes 分钟'),
          _row('按日更 3000 字', '${(_words / 3000).toStringAsFixed(1)} 天'),
          _row('按日更 6000 字', '${(_words / 6000).toStringAsFixed(1)} 天'),
          _row('千字 50 元稿费', '¥ ${(_words / 1000 * 50).toStringAsFixed(0)}'),
          _row('千字 100 元稿费', '¥ ${(_words / 1000 * 100).toStringAsFixed(0)}'),
          _row('折合出版页（约 800 字/页）', '${(_words / 800).toStringAsFixed(0)} 页'),
          const SizedBox(height: 20),
          const Text(
            '注：阅读速度与稿费单价都是估算，实际以平台规则为准。',
            style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: AppColors.inkSoft)),
          const Spacer(),
          Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
