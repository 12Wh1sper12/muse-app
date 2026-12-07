import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/application/chat_m26dr1_fixture.dart';
import 'package:muse_app/core/chat/game_engine_structure.dart';
import 'package:muse_app/core/chat/director.dart';

void main() {
  test('R1 current runtime retains future nested JSON and event status', () {
    final raw = snapshotRuntimeA();
    expect(parseDirectorRuntimeJson(jsonEncode(raw)), raw);
  });
  test('R1 known partial runtime stays exact without defaults', () {
    const raw = {'plan_status': 'ready', 'current_event': '门口'};
    expect(parseDirectorRuntimeJson(jsonEncode(raw), strict: true), raw);
  });
  test(
      'R1 current null boolean number string list and object values stay exact',
      () {
    final raw = {
      'author_notes': 'R1',
      'new_null': null,
      'new_bool': false,
      'new_number': -1.25,
      'new_string': '',
      'new_list': [null, {}, [], true, 2],
      'new_object': {'status': 'future', 'enabled': true},
    };
    expect(parseDirectorRuntimeJson(jsonEncode(raw), strict: true), raw);
  });
  test('R1 event_status and future values coexist without enum conversion', () {
    const raw = {
      'event_status': {'defined': 'active', 'future': 'future_status'},
      'extension': null
    };
    expect(parseDirectorRuntimeJson(jsonEncode(raw), strict: true), raw);
  });
  test('R1 legacy DirectorConfig preserves plan and defined event status only',
      () {
    const config = DirectorConfig(
        enabled: true,
        directorPlan: 'legacy plan',
        events: [
          DirectorEvent(
              id: 'e1', name: 'event', status: DirectorEventStatus.planted)
        ]);
    final result =
        parseDirectorRuntimeJson(jsonEncode(config.toJson()), strict: true);
    expect(result, directorRuntimeJson(config));
    expect(result['event_status'], {'e1': 'planted'});
    expect(result.keys.toSet().intersection(directorUserKeys), isEmpty);
  });
  test(
      'R1 existing v11 legacy fixture mixed config runtime keeps historical meaning',
      () {
    // Same shape as the unchanged game_engine_v11 legacy snapshot fixture.
    final result = parseDirectorRuntimeJson(
        jsonEncode({
          'enabled': true,
          'plan_status': 'running',
          'turns_since_review': 2,
          'events': [
            {'id': 'e1', 'status': 'planted'},
            {'id': 'e2', 'status': 'available'}
          ],
        }),
        strict: true);
    expect(result, {
      'plan_status': 'running',
      'plan_summary': '',
      'last_run_turn': 0,
      'turns_since_review': 2,
      'director_plan': '',
      'agent_brief': '',
      'event_status': {'e1': 'planted'}
    });
  });
  test('R1 null empty string and empty map retain initialization semantics',
      () {
    for (final raw in <String?>[null, '', '{}']) {
      expect(parseDirectorRuntimeJson(raw, strict: true), isEmpty);
    }
    expect(parseDirectorRuntimeJson('bad json'), isEmpty,
        reason:
            'unchanged legacy pure-read tolerance; not the DB restore path');
  });
  for (final raw in [
    'bad json',
    '[1,2]',
    'null',
    '7',
    'true',
    '"private sentinel"'
  ]) {
    test('R1 strict damaged or nonobject snapshot rejects $raw', () {
      expect(() => parseDirectorRuntimeJson(raw, strict: true),
          throwsFormatException);
    });
  }
  for (final raw in [
    '{"future_only":{"keep":true}}',
    '{"enabled":true,"plan_status":"ready","future_legacy":7}',
    '{"events":[],"event_status":{"e1":"active"}}',
    '{"author_notes":"keep","enabled":{"future":true}}',
    '{"director":{"enabled":true}}',
  ]) {
    test('R1 strict ambiguous structure rejects $raw', () {
      expect(() => parseDirectorRuntimeJson(raw, strict: true),
          throwsFormatException);
    });
  }
  for (final raw in [
    '{"author_notes":7}',
    '{"event_status":["active"]}',
    '{"event_status":{"e1":7}}',
    '{"turns_since_review":"2"}',
    '{"suspicion":{}}',
    '{"enabled":"true"}',
    '{"author_notes":"keep","future":1e999}',
  ]) {
    test('R1 strict invalid known or nonfinite JSON shape rejects $raw', () {
      expect(() => parseDirectorRuntimeJson(raw, strict: true),
          throwsFormatException);
    });
  }
  test('R1 strict error never includes private snapshot contents', () {
    try {
      parseDirectorRuntimeJson('{"future_only":"private-sentinel"}',
          strict: true);
      fail('must reject ambiguity');
    } on FormatException catch (e) {
      expect(e.toString(), isNot(contains('private-sentinel')));
    }
  });
}
