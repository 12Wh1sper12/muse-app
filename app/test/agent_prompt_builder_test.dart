import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/agent/projection.dart';
import 'package:muse_app/core/prompt.dart';
import 'package:muse_app/core/turn_run_protocol.dart';

void main() {
  final history = [
    {'role': 'user', 'content': 'USER_1'},
    {'role': 'assistant', 'content': 'A_1', 'character_id': 'a'},
    {'role': 'assistant', 'content': 'B_1', 'character_id': 'b'},
    {'role': 'assistant', 'content': 'C_1', 'character_id': 'c'},
  ];

  AgentProjection writer(String owner) => AgentProjection(
        sessionId: 's1',
        storyLineId: 'main',
        role: AgentProjectionRole.writer,
        visibility: AgentVisibility.privateScoped,
        ownerCharacterId: owner,
        allowedCardIds: [owner],
        allowedHistoryIds: const ['m1'],
        includePrivate: true,
        baseRevision: const TurnRevision(session: 1, storyLine: 1),
      );

  test('three-speaker projection preserves character ids to final mapping', () {
    final projected = AgentPromptBuilder.projectHistory(history,
        ownerCharacterId: 'b',
        displayNames: const {'a': 'Alpha', 'b': 'Beta', 'c': 'Gamma'},
        projection: writer('b'));

    expect(projected.map((m) => m.characterId), [null, 'a', 'b', 'c']);
    expect(projected[0].role, 'user');
    expect(projected[1].role, 'user');
    expect(projected[2].role, 'assistant');
    expect(projected[3].role, 'user');
    expect(projected[1].content, '[公开剧情事件｜发言人：Alpha]\nA_1');
    expect(projected[3].content, '[公开剧情事件｜发言人：Gamma]\nC_1');
    expect(AgentPromptBuilder.toModelHistory(projected), [
      {'role': 'user', 'content': 'USER_1'},
      {'role': 'user', 'content': '[公开剧情事件｜发言人：Alpha]\nA_1'},
      {'role': 'assistant', 'content': 'B_1'},
      {'role': 'user', 'content': '[公开剧情事件｜发言人：Gamma]\nC_1'},
    ]);
  });

  test('writer private scope fails closed unless owner and sole card match',
      () {
    final invalid = AgentProjection(
      sessionId: 's1',
      storyLineId: 'main',
      role: AgentProjectionRole.writer,
      visibility: AgentVisibility.privateScoped,
      ownerCharacterId: 'a',
      allowedCardIds: const ['a', 'b'],
      includePrivate: true,
      baseRevision: const TurnRevision(),
    );
    expect(() => invalid.requireWellFormed(),
        throwsA(isA<CapabilityScopeViolation>()));
  });

  test('legacy mode is explicit and the common builder remains unchanged', () {
    expect(PromptProjectionMode.legacy, isNot(PromptProjectionMode.projected));
    final legacy = buildMessages({}, [], history);
    expect(legacy.last, {'role': 'assistant', 'content': 'C_1'});
  });

  test('missing historical display name uses a neutral placeholder', () {
    final projected = AgentPromptBuilder.projectHistory([
      {'role': 'assistant', 'content': 'DEPARTED_REPLY', 'character_id': 'old'},
    ], ownerCharacterId: 'current');
    expect(projected.single.displayName, '离开的角色');
    expect(projected.single.content, '[公开剧情事件｜发言人：离开的角色]\nDEPARTED_REPLY');
  });
}
