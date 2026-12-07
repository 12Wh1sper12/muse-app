import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_reading_preferences.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/engine.dart';
import 'package:muse_app/models.dart' show ChatEvent;
import 'package:muse_app/ui/chat/chat_page.dart';
import 'support/session_isolation_fixture.dart';

class _Wire extends ApiChatGateway {
  final request = Completer<ChatTurnRequest>();
  _Wire(super.api);

  @override
  Future<ChatTurnResult> generate(ChatTurnRequest turn,
      ChatCancellation cancellation, void Function(ChatEvent) onEvent) async {
    request.complete(turn);
    return const ChatTurnResult(
      outcome: ChatTurnOutcome.failed,
      strict: true,
      retrySafe: false,
      error: 'fixture',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Engine.reset);

  for (final status in ['truncated', 'stopped']) {
    testWidgets('reply actions respect $status provenance', (tester) async {
      final (workspace, wire, reading) = (await tester.runAsync(() async {
        final engine = await Engine.initForTesting();
        final api = legacyChatApi(engine.db);
        final card = await api.createCard({'name': 'Test speaker'});
        final owner = card['id'] as String;
        final session =
            await api.createSession(mode: 'single', memberIds: [owner]);
        await engine.db
            .into(engine.db.messages)
            .insert(MessagesCompanion.insert(
              id: 'saved-reply',
              sessionId: session.id,
              role: 'assistant',
              characterId: Value(owner),
              groupId: const Value('reply-versions'),
              content: const Value('Saved reply'),
              provenance: Value(jsonEncode({
                'generation_status': status,
                if (status == 'truncated')
                  'generation_model_snapshot_digest': 'a' * 64,
              })),
            ));
        final gateway = _Wire(api);
        final workspace = await ChatWorkspace.open(api, session.id, [owner],
            gateway: gateway, versionHistory: MessageVersionHistory(engine.db));
        final reading = ChatReadingPreferences(
          key: 'model_partial_fixture',
          read: () async => '',
          write: (_) async {},
        );
        await reading.load();
        return (workspace, gateway, reading);
      }))!;
      await tester.pumpWidget(MaterialApp(
          home: ChatPage(workspace: workspace, readingPreferences: reading)));
      await tester.pumpAndSettle();
      final resume = find.byTooltip('续写');
      expect(find.byTooltip('重写'), findsOneWidget);
      if (status == 'truncated') {
        expect(find.text('已截断'), findsOneWidget);
        expect(resume, findsOneWidget);
        await tester.runAsync(() async {
          await tester.tap(resume);
          final turn =
              await wire.request.future.timeout(const Duration(seconds: 5));
          expect(turn.replyToMessageId, 'saved-reply');
          expect(turn.resumePartial, isTrue);
          expect(turn.skipUserSave, isTrue);
        });
        for (var i = 0; i < 40 && workspace.chat!.state.busy; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(workspace.chat!.state.busy, isFalse);
      } else {
        expect(find.text('已停止'), findsOneWidget);
        expect(resume, findsNothing);
      }
    });
  }
}
