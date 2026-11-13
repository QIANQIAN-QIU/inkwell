import 'dart:math';

/// 生成器的本地内容：取名（中/西/装备/武学）、微剧情、细节描写。
///
/// 不联网。原版这些走的是云端语料，这里用组合式模板顶上，
/// 至少能保证「点一下有东西可挑」，而不是转圈等接口。
class GeneratorCore {
  GeneratorCore([Random? random]) : _r = random ?? Random();

  final Random _r;

  static const westernFirst = [
    '艾德里安', '艾伦', '阿尔文', '布莱恩', '卡尔', '德里克', '埃德加', '费恩',
    '加文', '海登', '伊恩', '贾斯珀', '凯尔', '卢卡斯', '马库斯', '诺兰',
    '奥利弗', '珀西', '昆汀', '罗恩', '塞缪尔', '特里斯坦', '维克多', '泽维尔',
    '艾琳娜', '贝拉', '克拉拉', '黛安娜', '伊芙', '菲奥娜', '格蕾丝', '海伦',
    '伊莎贝拉', '朱莉娅', '凯瑟琳', '莉迪亚', '玛格丽特', '妮娜', '奥菲莉亚', '罗莎琳德',
  ];

  static const westernLast = [
    '阿什福德', '布莱克伍德', '坎贝尔', '道森', '埃利奥特', '费尔法克斯', '格雷', '霍华德',
    '欧文', '金斯利', '兰开斯特', '莫里森', '诺顿', '奥斯本', '彭布罗克', '奎因',
    '罗斯', '萨默塞特', '特纳', '厄普顿', '温莎', '约克', '阿彻', '巴克利',
  ];

  static const equipPrefix = ['玄铁', '寒星', '赤霄', '流云', '碎月', '青霜', '紫电', '沉水', '鸣沙', '照夜'];
  static const equipBody = ['长剑', '短刀', '重甲', '软靴', '扳指', '护腕', '长枪', '折扇', '面具', '披风'];

  static const martialPrefix = ['太虚', '无相', '九曜', '两仪', '归元', '破军', '听雨', '焚天', '照影', '沉渊'];
  static const martialBody = ['剑诀', '心法', '步法', '掌法', '刀谱', '指法', '阵法', '身法', '拳经', '秘录'];

  static const microPlotGenres = [
    'XXXX年', '爱情故事', '犯罪故事', '古装故事', '惊悚故事',
    '历史故事', '奇幻故事', '喜剧故事', '战争故事',
  ];

  String pick(List<String> list) => list[_r.nextInt(list.length)];

  List<String> westernNames({int count = 12}) {
    final out = <String>{};
    var guard = 0;
    while (out.length < count && guard < count * 30) {
      guard++;
      out.add('${pick(westernFirst)} ${pick(westernLast)}');
    }
    return out.toList();
  }

  List<String> equipNames({int count = 12}) {
    final out = <String>{};
    var guard = 0;
    while (out.length < count && guard < count * 30) {
      guard++;
      out.add('${pick(equipPrefix)}${pick(equipBody)}');
    }
    return out.toList();
  }

  List<String> martialNames({int count = 12}) {
    final out = <String>{};
    var guard = 0;
    while (out.length < count && guard < count * 30) {
      guard++;
      out.add('《${pick(martialPrefix)}${pick(martialBody)}》');
    }
    return out.toList();
  }

  /// 微剧情：给出两个人名，按题材套一个"有冲突"的梗概。
  String microPlot(String genre, String a, String b) {
    final one = a.trim().isEmpty ? '甲' : a.trim();
    final two = b.trim().isEmpty ? '乙' : b.trim();
    switch (genre) {
      case '爱情故事':
        return '$one 以为自己早就放下了，直到在婚礼上看见 $two 挽着别人的手。'
            '敬酒时 $two 低声说了一句只有他们听得懂的话，$one 手里的杯子晃了一下。';
      case '犯罪故事':
        return '案发现场只有 $one 一个人的指纹，可 $one 有完整的不在场证明。'
            '负责这个案子的正是 $two——三年前，$one 亲手把 $two 送进过审讯室。';
      case '古装故事':
        return '$one 奉旨入宫那日，正撞见 $two 跪在殿外。'
            '一个要进，一个要出，中间隔着一道还没宣读的圣旨。';
      case '惊悚故事':
        return '每天凌晨三点，$one 都会收到一条来自 $two 的消息。'
            '问题是，$two 已经死了两年，手机就埋在 $one 家后院。';
      case '历史故事':
        return '城破前一夜，$one 把最后一道军令交给 $two。'
            '$two 接了令，却在出门后把它烧了——这件事，史书上没有写。';
      case '奇幻故事':
        return '$one 是最后一个记得 $two 的人。'
            '只要 $one 闭上眼睛，$two 就会从这个世界上彻底消失。';
      case '喜剧故事':
        return '$one 只是想借个充电器，结果在 $two 家客厅里坐了一下午，'
            '还替对方挡了三拨上门讨债的人。';
      case '战争故事':
        return '停战协议签下的前一小时，$one 和 $two 还在战壕两端互相射击。'
            '谁也不知道对方长什么样，除了那支一模一样的口琴。';
      default:
        return '$one 在旧物里翻到一张照片，照片背面写着 $two 的名字。'
            '而 $two 此刻正站在门口，问他："你确定要想起这件事吗？"';
    }
  }

  static const detailCategories = [
    '古代女子服饰', '古代女子外貌', '古代男子外貌',
    '现代女性服装', '景色描写生成器', '对话描写',
  ];

  String detail(String category) {
    switch (category) {
      case '古代女子服饰':
        return '她穿一件${pick(['月白', '藕荷', '鸦青', '绯红'])}色${pick(['襦裙', '褙子', '广袖衫'])}，'
            '袖口绣着${pick(['缠枝莲', '折枝梅', '暗八仙'])}，走动时裙裾扫过门槛，带起一点极淡的香气。';
      case '古代女子外貌':
        return '她生得并不算惊艳，只是眉眼间有一点${pick(['清冷', '倦怠', '锋利'])}的意思，'
            '看人的时候先垂一下眼，再抬起来，像在掂量对方值不值得开口。';
      case '古代男子外貌':
        return '他身量很高，肩背挺得笔直，穿一身${pick(['墨青', '玄黑', '灰白'])}长袍，'
            '腰间只系一根旧革带，带扣磨得发亮。';
      case '现代女性服装':
        return '她穿一件${pick(['米色', '藏蓝', '酒红'])}风衣，里面是简单的白衬衫，'
            '袖口挽到小臂，露出一截细瘦的手腕和一块旧表。';
      case '景色描写生成器':
        return '${pick(['风', '雪', '雨'])}停的时候，整条街安静得能听见屋檐滴水。'
            '远处${pick(['灯', '旗', '炊烟'])}还亮着，像有人忘了收。';
      case '对话描写':
        return '"${pick(['你早就知道了。', '这事没得商量。', '我只问一次。'])}"\n\n'
            '他${pick(['没有抬头', '把杯子放下', '笑了一下'])}，"${pick(['知道又怎样。', '那就别问。', '你问得太晚了。'])}"';
      default:
        return '他站在门口，没有立刻进来。';
    }
  }
}
