// 信息隔离纯函数测试（剧场模式 A3，core/chat/isolation.dart）。
//
// 口径：秘密 needle = 私密文本行首剥 markdown 符号后的前 12 字（<3 字丢弃，
// ASCII 小写折叠）；发前断言只扫 system 侧构造产物（口径取舍见该文件头）。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/chat/isolation.dart';

void main() {
  group('cardPrivateText', () {
    test('缺省键不产生：无 private 返回空串', () {
      expect(cardPrivateText(null), '');
      expect(cardPrivateText({'name': 'A'}), '');
    });

    test('有 private 返回文本', () {
      expect(cardPrivateText({'private': '秘密内容'}), '秘密内容');
    });
  });

  group('secretNeedles', () {
    test('按行拆分 + markdown 前缀剥离 + 截前 12 字', () {
      final needles = secretNeedles(
          '## 秘密：真实身份是卧底警察，代号夜莺\n- 隐藏计划：偷走保险柜里的合同');
      expect(needles, contains('秘密：真实身份是卧底警察'));
      expect(needles, contains('隐藏计划：偷走保险柜里的'));
      expect(needles.length, 2); // 整段首 12 字与首行去重
    });

    test('ASCII 大小写折叠', () {
      final needles = secretNeedles('SecretCode: X-77');
      expect(
        findLeakHits('the secretcode: x-77 was leaked', needles),
        isNotEmpty,
      );
    });

    test('短于 3 字的行丢弃', () {
      expect(secretNeedles('ab\n\n##\n真实线索在这里'), ['真实线索在这里']);
    });

    test('空文本返回空', () {
      expect(secretNeedles(''), isEmpty);
      expect(secretNeedles('   \n  '), isEmpty);
    });
  });

  group('collectSecretNeedles', () {
    test('排除本人，汇总他人；无 private 的卡无贡献', () {
      final needles = collectSecretNeedles({
        'c1': {'private': 'c1 的秘密内容'},
        'c2': {'private': 'c2 的秘密内容'},
        'c3': {'name': '无名'},
      }, excludeId: 'c1');
      expect(needles, contains('c2 的秘密内容'));
      expect(needles, isNot(contains('c1 的秘密内容')));
      expect(needles.length, 1);
    });
  });

  // 剧场模式 A5：不知情导演视角——所有人（含玩家）的私密对导演都不存在。
  group('collectAllSecretNeedles', () {
    test('无排除汇总全场卡的私密', () {
      final needles = collectAllSecretNeedles({
        'c1': {'private': 'c1 的秘密内容'},
        'c2': {'private': ''},
        'c3': {'name': '无名'},
      });
      expect(needles, contains('c1 的秘密内容'));
      expect(needles.length, 1);
    });
  });

  group('assertNoLeak / findLeakHits', () {
    final needles = secretNeedles('真实身份是卧底警察');

    test('命中抛 LeakException（带命中片段）', () {
      expect(
        () => assertNoLeak(
            ['system 段落里出现 真实身份是卧底警察 字样'], needles, label: 't'),
        throwsA(isA<LeakException>().having(
            (e) => e.hits, 'hits', isNotEmpty)),
      );
    });

    test('未命中通过', () {
      expect(() => assertNoLeak(['clean system'], needles), returnsNormally);
    });

    test('空 needles / 空文本跳过', () {
      expect(() => assertNoLeak(['真实身份是卧底警察'], const []),
          returnsNormally);
      expect(() => assertNoLeak(const <String>[], needles), returnsNormally);
    });

    test('findLeakHits 返回命中 needle', () {
      expect(findLeakHits('她说：真实身份是卧底警察啊', needles), isNotEmpty);
      expect(findLeakHits('无关内容', needles), isEmpty);
    });

    test('ownTexts 豁免：自家私密卡合法持有同前缀不抛', () {
      const own = ['我的搭档真实身份是卧底警察，这事只有我知道'];
      expect(
        () => assertNoLeak(['system 里复述：真实身份是卧底警察'], needles,
            label: 't', ownTexts: own),
        returnsNormally,
      );
    });

    test('ownTexts 豁免只放行撞词条：其余他人私密仍抛', () {
      const own = ['我的搭档真实身份是卧底警察'];
      final mixed = secretNeedles('真实身份是卧底警察\n保险柜密码是九八七六');
      expect(
        () => assertNoLeak(['真实身份是卧底警察，但保险柜密码是九八七六'], mixed,
            label: 't', ownTexts: own),
        throwsA(isA<LeakException>()),
      );
    });

    test('不传 ownTexts 保持旧口径（撞词即抛）', () {
      expect(
        () => assertNoLeak(['system 里复述：真实身份是卧底警察'], needles,
            label: 't'),
        throwsA(isA<LeakException>()),
      );
    });
  });
}
