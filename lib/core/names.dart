import 'dart:math';

/// 取名器：本地词库组合，不联网。
///
/// 原版的取名是庞大的语料库，这里按「够用」原则给出常见组合：
/// 姓 + 名、地名、门派、法宝、招式、丹药、称号，各取所需。
class NameGen {
  NameGen([Random? random]) : _rand = random ?? Random();

  final Random _rand;

  static const modes = ['人名', '地名', '门派', '法宝', '招式', '丹药', '称号'];

  static const _surnames = [
    '赵', '钱', '孙', '李', '周', '吴', '郑', '王', '冯', '陈', '褚', '卫', '蒋', '沈', '韩', '杨',
    '朱', '秦', '尤', '许', '何', '吕', '施', '张', '孔', '曹', '严', '华', '金', '魏', '陶', '姜',
    '谢', '邹', '柏', '章', '云', '苏', '潘', '葛', '范', '彭', '鲁', '韦', '马', '苗', '方', '俞',
    '任', '袁', '柳', '鲍', '史', '唐', '费', '岑', '薛', '雷', '贺', '倪', '汤', '罗', '安', '顾',
    '萧', '段', '慕容', '上官', '司马', '欧阳', '夏侯', '独孤', '南宫', '东方',
  ];

  static const _maleChars = [
    '尘', '渊', '衍', '珩', '朔', '霄', '烬', '决', '岐', '骁', '琛', '屿', '亭', '舟', '川', '岳',
    '峥', '岚', '松', '柏', '梧', '砚', '墨', '白', '玄', '苍', '冽', '寒', '昀', '昭', '曜', '临',
    '野', '渡', '戈', '戟', '樾', '霈', '璋', '珣', '琅', '烬', '燃', '彻',
  ];

  static const _femaleChars = [
    '婉', '清', '妤', '嫣', '颜', '棠', '苓', '沅', '汐', '洛', '湘', '澄', '眠', '然', '微', '语',
    '谣', '笙', '箫', '琴', '玉', '瑾', '瑶', '琳', '玥', '璇', '绮', '绫', '莞', '茯', '菀',
    '蕤', '霜', '露', '萤', '檀', '柔', '初', '棠', '栀',
  ];

  static const _placePre = ['青', '云', '苍', '落', '玄', '白', '赤', '九', '幽', '寒', '太', '玉', '灵', '天', '星', '月', '雾', '霜', '雪', '龙', '虎', '凤'];
  static const _placeSuf = ['山', '城', '谷', '渊', '州', '海', '林', '峰', '崖', '关', '渡', '原', '泽', '岛', '洞', '墟', '川', '陵'];

  static const _sectPre = ['太虚', '玄天', '青云', '落霞', '万剑', '百花', '幽冥', '苍梧', '九霄', '归元', '寒山', '琉璃', '破军', '天枢', '无相'];
  static const _sectSuf = ['宗', '门', '阁', '殿', '教', '观', '寺', '府', '书院', '山庄'];

  static const _artifactPre = ['玄', '定', '破', '诛', '太', '混', '紫', '九', '赤', '镇', '斩', '碎'];
  static const _artifactSuf = ['剑', '刀', '塔', '幡', '珠', '印', '钟', '镜', '琴', '笛', '鼎', '葫芦', '枪', '鞭'];

  static const _movePre = ['一剑', '万剑', '碎星', '斩月', '追风', '听雨', '焚天', '沉渊', '扶摇', '踏雪', '裂空', '断流'];
  static const _moveSuf = ['诀', '式', '斩', '指', '掌', '步', '阵', '印', '拳', '腿'];

  static const _pillPre = ['九转', '回春', '洗髓', '筑灵', '破障', '凝神', '化元', '养魂', '续命', '驻颜'];
  static const _pillSuf = ['丹', '丸', '散', '膏', '露'];

  static const _titlePre = ['碎星', '斩月', '无相', '追风', '听雨', '焚天', '沉渊', '问道', '扶摇', '踏雪'];
  static const _titleSuf = ['剑仙', '真人', '尊者', '散人', '上人', '道人', '客', '君', '侯', '生'];

  String _pick(List<String> list) => list[_rand.nextInt(list.length)];

  /// 中国人名：可指定姓氏、性别、单/双字。
  List<String> chineseNames({
    String surname = '',
    String gender = '男',
    bool twoChars = false,
    int count = 12,
  }) {
    final out = <String>{};
    var guard = 0;
    final fixed = surname.trim();
    while (out.length < count && guard < count * 30) {
      guard++;
      final s = fixed.isEmpty ? _pick(_surnames) : fixed;
      final chars = gender == '男' ? _maleChars : _femaleChars;
      final given = twoChars ? '${_pick(chars)}${_pick(chars)}' : _pick(chars);
      out.add('$s$given');
    }
    return out.toList();
  }

  /// 生成 [count] 个不重复的候选。
  List<String> generate(String mode, {String gender = '男', int count = 10}) {
    final out = <String>{};
    var guard = 0;
    while (out.length < count && guard < count * 30) {
      guard++;
      switch (mode) {
        case '人名':
          final chars = gender == '男' ? _maleChars : _femaleChars;
          final two = _rand.nextBool();
          out.add('${_pick(_surnames)}${_pick(chars)}${two ? _pick(chars) : ''}');
        case '地名':
          out.add(_rand.nextBool()
              ? '${_pick(_placePre)}${_pick(_placeSuf)}'
              : '${_pick(_placePre)}${_pick(_placePre)}${_pick(_placeSuf)}');
        case '门派':
          out.add('${_pick(_sectPre)}${_pick(_sectSuf)}');
        case '法宝':
          out.add('${_pick(_artifactPre)}${_pick(_artifactSuf)}');
        case '招式':
          out.add('${_pick(_movePre)}${_pick(_moveSuf)}');
        case '丹药':
          out.add('${_pick(_pillPre)}${_pick(_pillSuf)}');
        case '称号':
          out.add('${_pick(_titlePre)}${_pick(_titleSuf)}');
      }
    }
    return out.toList();
  }
}
