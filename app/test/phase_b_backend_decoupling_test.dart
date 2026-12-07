import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api/backup_validation.dart';
import 'package:muse_app/api/resource_lock.dart';
import 'package:muse_app/core/chat/character_turn.dart';
import 'package:muse_app/core/chat/context_truncate.dart';
import 'package:muse_app/core/chat/isolation.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/embed.dart';
import 'package:muse_app/core/llm/chat_params.dart';
import 'package:muse_app/core/llm/llm.dart';
import 'package:muse_app/core/presets.dart';
import 'package:muse_app/core/services/json_file_key_store.dart';
import 'package:muse_app/core/services/key_store.dart';
import 'package:muse_app/core/turn_model_snapshot.dart';
import 'package:path/path.dart' as p;

const _ownNeedle = 'cobaltharbor';
const _otherNeedle = 'violetbridge';
const _safeText = 'The rain settles over the empty square. ';

class _ChunkModel extends LLMModel {
  _ChunkModel(this.chunks, {this.beforeStreamEnds})
      : super(id: 'phase-b-model', label: 'Phase B test model');

  final List<String> chunks;
  final void Function()? beforeStreamEnds;

  @override
  Stream<String> streamLegacy(
    List<Map<String, dynamic>> messages, {
    LLMParams params = const LLMParams(),
  }) async* {
    for (final chunk in chunks) {
      yield chunk;
    }
    beforeStreamEnds?.call();
  }
}

class _Events extends GenerationEvents implements QuarantineTurnEvents {
  final tokens = <String>[];
  String? endedWith;
  String? quarantinedId;

  @override
  void onSpeakerStart(String characterId, String characterName) {}

  @override
  void onToken(String characterId, String token) => tokens.add(token);

  @override
  void onSpeakerEnd(String characterId, String messageId, String content) {
    endedWith = tokens.join();
  }

  @override
  void onQuarantined(String messageId, String reason) {
    quarantinedId = messageId;
  }

  @override
  void onChoices(List<Map<String, String>> choices) {}

  @override
  void onError(String content) {}

  @override
  void onDone() {}
}

class _LegacyPreferences implements KeyStoreBackend {
  final values = <String, String>{};
  int reads = 0;
  bool deleteFails = false;

  @override
  Future<String?> read(String key) async {
    reads++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (deleteFails) throw StateError('Legacy store unavailable');
    values.remove(key);
  }
}

Future<Directory> _temporaryDirectory() async {
  final directory = await Directory.systemTemp.createTemp('muse-phase-b-');
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

Matcher _formatError(String message) => throwsA(
      isA<FormatException>().having((error) => error.message, 'message', message),
    );

void main() {
  group('QuarantineStreamGate', () {
    test('empty needles have no holdback', () {
      final gate = QuarantineStreamGate([''], initialText: 'already shown');
      expect(gate.push('Hello'), 'Hello');
      expect(gate.push(''), isEmpty);
      expect(gate.flush(), isEmpty);
      expect(gate.tripped, isFalse);
    });

    test('clean stream emits progressively and flushes the exact input', () {
      final gate = QuarantineStreamGate([_ownNeedle, _otherNeedle]);
      final chunks = ['The rain settles over ', 'the empty square.'];
      final emitted = StringBuffer();
      var received = 0;
      for (final chunk in chunks) {
        final output = gate.push(chunk);
        expect(output, isNotEmpty);
        emitted.write(output);
        received += chunk.length;
        expect(received - emitted.length, leakPrefixLen - 1);
      }
      emitted.write(gate.flush());
      expect(emitted.toString(), chunks.join());
      expect(gate.flush(), isEmpty);
      expect(gate.tripped, isFalse);
    });

    test('a case-insensitive split hit emits none of the matched prefix', () {
      final gate = QuarantineStreamGate(['CobaltHarbor', _ownNeedle, '']);
      final emitted = gate.push('${_safeText}CoBaLt');
      expect(emitted, isNotEmpty);
      expect(_safeText, startsWith(emitted));
      expect(gate.push('HaRbOr tail'), isEmpty);
      expect(gate.tripped, isTrue);
      expect(gate.push('anything'), isEmpty);
      expect(gate.flush(), isEmpty);
    });

    test('resumed text seeds matching and is never emitted again', () {
      final gate = QuarantineStreamGate([_ownNeedle],
          initialText: '${_safeText}CoBaLt');
      expect(gate.tripped, isFalse);
      expect(gate.push('HaRbOr tail'), isEmpty);
      expect(gate.tripped, isTrue);
      expect(gate.flush(), isEmpty);

      final alreadyTripped =
          QuarantineStreamGate([_ownNeedle], initialText: _ownNeedle);
      expect(alreadyTripped.tripped, isTrue);
      expect(alreadyTripped.push(_safeText), isEmpty);
    });

    test('holds an emoji together at the emit boundary', () {
      const emoji = '😀';
      final gate = QuarantineStreamGate([_ownNeedle]);
      expect(gate.push('a${emoji.substring(0, 1)}'), isEmpty);
      expect(gate.push('${emoji.substring(1)}1234567890'), 'a');
      expect(gate.push('!'), emoji);
      expect(gate.flush(), '1234567890!');

      final singleUnitNeedle = QuarantineStreamGate(['x']);
      expect(singleUnitNeedle.push(emoji.substring(0, 1)), isEmpty);
      expect(singleUnitNeedle.push(emoji.substring(1)), emoji);
    });
  });

  group('character turn quarantine stream', () {
    const sessionId = 'phase-b-session';
    const cardId = 'phase-b-card';
    const card = {'name': 'Actor', 'private': _ownNeedle};
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.characterCards).insert(CharacterCardsCompanion.insert(
          id: cardId, name: card['name']!, data: Value(jsonEncode(card))));
      await db.into(db.conversations).insert(ConversationsCompanion.insert(
          id: sessionId, memberIds: Value(jsonEncode([cardId]))));
    });

    Future<SpeakerResult> run(_ChunkModel model, _Events events,
        {String? resumePartialText}) async {
      final session = await db.select(db.conversations).getSingle();
      return runCharacterTurn(
        CharacterTurnInput(
          db: db,
          sessionId: sessionId,
          characterId: cardId,
          card: card,
          ctx: GenerationContext.fromConversation(session),
          defaultProvider: model.id,
          frozenModel: (
            modelId: model.id,
            bindingModelId: model.id,
            instance: model,
            parameters: FrozenCharacterParameters(
                defaultPreset, null, 8192, StoryScale.off),
          ),
          chatText: 'Look around',
          turnHistory: [
            {'role': 'user', 'content': 'Look around'}
          ],
          sessionLore: '',
          matchedSession: const [],
          retrievedRows: const [],
          truncator: ContextTruncate(maxContextTokens: 8192),
          contextWindow: 8192,
          charState: {},
          directorData: const {},
          gameEngineJson: const {},
          emb: LocalHashEmbedder(),
          promptLeakGuard: (_) {},
          outputSecretNeedles: const [_otherNeedle],
          outputPublicationPolicy: OutputPublicationPolicy.quarantineOnHit,
          resumePartialText: resumePartialText,
        ),
        events: events,
      );
    }

    for (final (kind, needle) in [
      ('own_private', _ownNeedle),
      ('other_private', _otherNeedle),
    ]) {
      test('split $kind is quarantined without live exposure', () async {
        final chunks = [
          '$_safeText${needle.substring(0, 6)}',
          '${needle.substring(6)} The scene continues.',
        ];
        final events = _Events();
        final turn = await run(_ChunkModel(chunks), events);
        final row = await db.select(db.messages).getSingle();
        final audit = await db.select(db.quarantineAudits).getSingle();
        expect(events.tokens, isNotEmpty);
        expect(_safeText, startsWith(events.tokens.join()));
        expect(events.quarantinedId, row.id);
        expect(turn.quarantined, isTrue);
        expect(row.content, chunks.join());
        expect(row.visibility, 'quarantined');
        expect(jsonDecode(row.quarantineReason!), {kind: 1});
        expect(audit.messageId, row.id);
      });
    }

    test('a leak spanning resumed text and new tokens is quarantined', () async {
      final events = _Events();
      final turn = await run(_ChunkModel(['harbor and more']), events,
          resumePartialText: '${_safeText}cobalt');
      expect(events.tokens, isEmpty);
      expect(turn.quarantined, isTrue);
      expect(events.quarantinedId, turn.messageId);
    });

    test('clean output streams before EOF and flushes before speaker end',
        () async {
      final events = _Events();
      const chunks = [_safeText, 'A lamp glows in the distance.'];
      String? streamedBeforeEnd;
      final model = _ChunkModel(chunks,
          beforeStreamEnds: () => streamedBeforeEnd = events.tokens.join());
      final turn = await run(model, events);
      final row = await db.select(db.messages).getSingle();
      expect(streamedBeforeEnd, isNotEmpty);
      expect(streamedBeforeEnd, isNot(chunks.join()));
      expect(events.tokens.join(), chunks.join());
      expect(events.endedWith, row.content);
      expect(turn.content, row.content);
      expect(turn.quarantined, isFalse);
      expect(await db.select(db.quarantineAudits).get(), isEmpty);
    });
  });

  group('ResourceWriteLock', () {
    test('serializes writes across instances with the lock outside the root',
        () async {
      final root = await _temporaryDirectory();
      final lockFile = File(resourceWriteLockPath(root.path));
      addTearDown(() async {
        if (await lockFile.exists()) await lockFile.delete();
      });
      expect(p.dirname(lockFile.path), Directory.systemTemp.path);
      expect(resourceWriteLockPath(p.join(root.path, '.')), lockFile.path);

      final entered = Completer<void>();
      final release = Completer<void>();
      final stages = <String>[];
      final first = ResourceWriteLock().run(root.path, () async {
        stages.add('first begins');
        entered.complete();
        await release.future;
        stages.add('first ends');
      });
      final second = ResourceWriteLock().run(root.path, () async {
        stages.add('second');
        return 42;
      });
      try {
        await Future.any([entered.future, first]);
        expect(stages, ['first begins']);
        expect(await lockFile.exists(), isTrue);
        expect(await root.list().toList(), isEmpty);
      } finally {
        release.complete();
        await first;
      }
      expect(await second, 42);
      expect(stages, ['first begins', 'first ends', 'second']);
      expect(await root.list().toList(), isEmpty);
    });
  });

  group('file preferences', () {
    test('concurrent writes and deletes persist across fresh backends', () async {
      final dir = await _temporaryDirectory();
      final path = p.join(dir.path, 'settings', 'muse_prefs.json');
      final backend = JsonFileKeyStoreBackend(path);
      expect(await backend.read('pref_missing'), isNull);
      await Future.wait([
        backend.write('pref_theme', 'dark'),
        backend.write('pref_remove', 'old'),
        backend.delete('pref_remove'),
        backend.write('pref_font', '夜'),
      ]);

      final fresh = JsonFileKeyStoreBackend(path);
      expect(await fresh.read('pref_theme'), 'dark');
      expect(await fresh.read('pref_font'), '夜');
      expect(await fresh.read('pref_remove'), isNull);
      expect(await Directory(p.dirname(path)).list().toList(), hasLength(1));
    });

    test('malformed and non-map JSON recover on the next write', () async {
      final dir = await _temporaryDirectory();
      final file = File(p.join(dir.path, 'muse_prefs.json'));
      for (final malformed in ['{broken', '[]', '{"pref_font":4}']) {
        await file.writeAsString(malformed);
        final backend = JsonFileKeyStoreBackend(file.path);
        expect(await backend.read('pref_font'), isNull);
        await backend.write('pref_font', 'normal');
        expect(jsonDecode(await file.readAsString()), {'pref_font': 'normal'});
      }
    });

    test('read-through migrates once and deletion clears both stores', () async {
      const key = 'pref_theme';
      final dir = await _temporaryDirectory();
      final path = p.join(dir.path, 'muse_prefs.json');
      final primary = JsonFileKeyStoreBackend(path);
      final legacy = _LegacyPreferences()..values[key] = 'dark';
      final backend = MigratingKeyStoreBackend(primary: primary, legacy: legacy);
      expect(await backend.read(key), 'dark');
      expect(legacy.reads, 1);
      expect(await backend.read(key), 'dark');
      expect(legacy.reads, 1);
      expect(await JsonFileKeyStoreBackend(path).read(key), 'dark');
      await backend.delete(key);
      expect(legacy.values, isEmpty);
      expect(await primary.read(key), isNull);
      expect(await backend.read(key), isNull);
    });

    test('legacy delete failure cannot resurrect a preference after reopening',
        () async {
      const key = 'pref_theme';
      final dir = await _temporaryDirectory();
      final path = p.join(dir.path, 'muse_prefs.json');
      final legacy = _LegacyPreferences()
        ..values[key] = 'dark'
        ..deleteFails = true;
      final backend = MigratingKeyStoreBackend(
          primary: JsonFileKeyStoreBackend(path), legacy: legacy);
      final migration = backend.read(key);
      final deletion = backend.delete(key);
      expect(await migration, 'dark');
      await deletion;
      final reopened = MigratingKeyStoreBackend(
          primary: JsonFileKeyStoreBackend(path), legacy: legacy);
      expect(await reopened.read(key), isNull);
      expect(legacy.reads, 1);

      // Re-writing and later cleanly deleting must clear the tombstone entry.
      await reopened.write(key, 'light');
      expect(await reopened.read(key), 'light');
      expect(jsonDecode(await File(path).readAsString()), {key: 'light'});
      legacy.deleteFails = false;
      await reopened.delete(key);
      expect(await reopened.read(key), isNull);
      expect(jsonDecode(await File(path).readAsString()), isEmpty);
    });

    test('KeyStore uses the file for preferences and keeps credentials separate',
        () async {
      final dir = await _temporaryDirectory();
      final file = File(p.join(dir.path, 'muse_prefs.json'));
      final legacy = _LegacyPreferences()..values['pref_theme'] = 'dark';
      KeyStore.setBackendsForTesting(secret: legacy);
      addTearDown(KeyStore.resetBackendsForTesting);
      KeyStore.setPreferencesBackend(MigratingKeyStoreBackend(
        primary: JsonFileKeyStoreBackend(file.path),
        legacy: KeyStore.secretBackend,
      ));

      await KeyStore.write('fixture', 'credential');
      await KeyStore.writeBaseUrl('fixture', 'https://fixture.example');
      expect(await KeyStore.readPref('theme'), 'dark');
      expect(await KeyStore.read('fixture'), 'credential');
      expect(await KeyStore.readBaseUrl('fixture'), 'https://fixture.example');
      expect(jsonDecode(await file.readAsString()), {'pref_theme': 'dark'});
    });
  });

  group('standalone backup validation', () {
    test('accepts the legacy envelope and preserves version diagnostics', () {
      expect(decodeBackupSnapshot('{"version":1}'), {'version': 1});
      expect(
        () => decodeBackupSnapshot('{"version":1,"formatVersion":7}'),
        throwsA(predicate<Object>((error) =>
            error is Exception &&
            error is! FormatException &&
            error.toString() == 'Exception: unsupported backup format version')),
      );
      expect(
        () => decodeBackupSnapshot('{"version":1,"sessionContractVersion":2}'),
        _formatError('unsupported session contract version'),
      );
    });

    test('rejects duplicate, corrupt and undeclared isolation fields', () {
      final isolation = <String, dynamic>{
        'isolation_mode': 'strict',
        'isolation_decision': 'new',
        'isolation_revision': 0,
        'isolation_pending_lines': '[]',
        'isolation_bootstrap_lines': '[]',
        'archived_legacy_memory': null,
        'isolation_recovery_bindings': null,
        'memory_scope': 'independent',
      };
      validateBackupIsolation(isolation, v30: true);
      expect(
        () => validateBackupIsolation(
            {...isolation, 'isolation_pending_lines': '["main","main"]'},
            v30: true),
        _formatError('invalid isolation story lines'),
      );
      expect(
        () => validateBackupIsolation(
            {...isolation, 'isolation_revision': -1}, v30: true),
        _formatError('invalid v30 session isolation'),
      );
      expect(
        () => decodeBackupSnapshot(jsonEncode({
          'version': 1,
          'conversations': [isolation],
        })),
        _formatError('invalid v30 isolation declaration'),
      );
    });

    test('rejects malformed writing and journal declarations', () {
      expect(
        () => decodeBackupWritingData({'writingAgentExecutionVersion': 1}),
        _formatError('invalid writing execution contract'),
      );
      expect(
        () => decodeTurnJournal({
          'turn_events': [0]
        }),
        _formatError('backup turn_events contains a non-map row'),
      );
    });
  });

  test('production main and core respect their dependency boundaries', () {
    expect(File('lib/main.dart').readAsStringSync(),
        isNot(contains('Engine.instance')));
    final files = Directory('lib/core')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in files) {
      expect(file.readAsStringSync(), isNot(contains('package:flutter/')),
          reason: file.path);
    }
  });
}
