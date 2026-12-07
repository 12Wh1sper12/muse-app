import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/core/agent/director_agent.dart';
import 'package:muse_app/core/chat/director.dart';
import 'package:muse_app/core/chat/isolation.dart';

void main() {
  for (final status in ['active', 'available']) {
    for (final legacy in [false, true]) {
      test('R2 public projection $status legacy=$legacy', () {
        final config = DirectorConfig.fromJson({
          'enabled': true,
          'agent_brief': 'PUBLIC_BRIEF',
          'events': [
            {
              'id': 'custom',
              'pack_id': 'custom',
              'status': status,
              'name': 'public event',
              'category': 'public category',
              'summary': 'PRIVATE_SUMMARY',
              if (!legacy) 'public_summary': 'PUBLIC_EVENT',
              if (!legacy) 'director_instruction_note': 'PRIVATE_NOTE',
              'description_markdown': 'UNCONFIRMED_DESCRIPTION',
              'hidden_truth': 'PRIVATE_TRUTH',
            }
          ]
        });
        final visible = buildDirectorVisiblePrompt(config);
        expect(visible, contains('PUBLIC_BRIEF'));
        expect(visible, isNot(contains('PRIVATE_')));
        expect(visible, isNot(contains('UNCONFIRMED_DESCRIPTION')));
        if (!legacy) expect(visible, contains('PUBLIC_EVENT'));
        final private = buildDirectorAgentSystemPrompt(config);
        expect(private, contains('PRIVATE_SUMMARY'));
        expect(private, contains('PRIVATE_TRUTH'));
        if (!legacy) expect(private, contains('PRIVATE_NOTE'));
      });
    }
  }
  test('R2 built-in public description requires exact trusted template', () {
    final event = allDirectorEventTemplates().first;
    final active = event.copyWith(status: DirectorEventStatus.active);
    final config = DirectorConfig(enabled: true, events: [active]);
    expect(buildDirectorVisiblePrompt(config),
        contains(event.descriptionMarkdown));
    final forged = active.copyWith(descriptionMarkdown: 'PRIVATE_FORGED');
    expect(buildDirectorVisiblePrompt(config.copyWith(events: [forged])),
        isNot(contains('PRIVATE_FORGED')));
  });
  test('R2 legacy writer keeps its existing event semantics', () {
    const config = DirectorConfig(enabled: true, events: [
      DirectorEvent(
          id: 'e',
          status: DirectorEventStatus.active,
          publicSummary: 'PUBLIC',
          directorInstructionNote: 'LEGACY_NOTE'),
      DirectorEvent(id: 'e2', summary: 'LEGACY_SUMMARY'),
    ]);
    expect(buildDirectorPrompt(config), contains('LEGACY_NOTE'));
    expect(buildDirectorPrompt(config), contains('LEGACY_SUMMARY'));
  });
  test('R2 tripwire exception never prints needle or arbitrary label', () {
    final exception = LeakException('PRIVATE_LABEL', ['PRIVATE_NEEDLE']);
    expect(exception.toString(), isNot(contains('PRIVATE')));
    expect(exception.toString(), contains('1'));
  });
}
