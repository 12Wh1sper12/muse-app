// 创作尺度测试：ChatParams 序列化 + 注入 system。
import 'package:flutter_test/flutter_test.dart';

import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/prompt.dart';

void main() {
  test('StoryScale 序列化往返', () {
    const p = ChatParams(storyScale: StoryScale.direct);
    final back = ChatParams.fromJson(p.toJson());
    expect(back.storyScale, StoryScale.direct);
    expect(ChatParams.fromJson('{"story_scale":"standard"}').storyScale,
        StoryScale.standard);
    expect(ChatParams.fromJson('{"story_scale":"bogus"}').storyScale,
        StoryScale.off);
  });

  test('off 不注入 prompt', () {
    expect(StoryScale.off.systemPrompt, isEmpty);
    expect(StoryScale.standard.systemPrompt, isNotEmpty);
    expect(StoryScale.direct.systemPrompt, contains('露骨'));
  });

  test('注入到 system 片段', () {
    final registry = PromptRegistry();
    registry.set('story_scale', StoryScale.direct.systemPrompt, order: 10);
    registry.set('worldbook', '城堡设定', order: 80);
    final msgs = buildMessages({'name': '卡', 'description': '角色'},
        [], [{'role': 'user', 'content': '你好'}], registry: registry);
    final system = msgs.firstWhere((m) => m['role'] == 'system');
    final content = system['content'] as String;
    expect(content, contains('创作声明'));
    expect(content, contains('露骨'));
    // 创作声明在 story 之后（order 10 靠后，但 story 先拼）
    expect(content.indexOf('创作声明'), greaterThan(content.indexOf('角色')));
  });
}
