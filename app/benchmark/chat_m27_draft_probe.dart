// Read-only baseline-risk reproduction, outside the CI test suite.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/chat_draft_store.dart';
import 'package:muse_app/application/chat_session.dart';
import 'package:muse_app/application/chat_workspace.dart';
import 'package:muse_app/core/engine.dart';

void main() {
  test(
      'record clear/reopen draft serial behavior without changing its contract',
      () async {
    final engine = await Engine.initForTesting();
    final api = ApiClient.forDatabase(engine.db);
    final card =
        (await api.createCard({'name': 'M27 serial probe'}))['id'] as String;
    final sid = (await api.createSession(mode: 'single', memberIds: [card])).id;
    final store = MemoryChatDraftStore();
    Future<ChatWorkspace> open() => ChatWorkspace.open(api, sid, [card],
        versionHistory: MessageVersionHistory(engine.db), draftStore: store);
    final scope = FormalDraftScope(sessionId: sid, storyLineId: 'main');
    final first = await open();
    first.updateDraft('M27 first');
    first.suspend();
    await store.flush();
    final saved = (await store.load(scope)).record;
    expect(saved?.text, 'M27 first');
    await first.resume();
    first.updateDraft('');
    first.suspend();
    await store.flush();
    first.dispose();
    await store.flush();
    final second = await open();
    second.updateDraft('M27 second');
    second.suspend();
    await store.flush();
    final loaded = (await store.load(scope)).record;
    final ledger = {
      'initial_saved_serial': saved?.editSerial,
      'reopened_revision': second.chat!.draftRevision,
      'in_memory': second.draft,
      'persisted': loaded?.text,
      'new_draft_verified_saved': loaded?.text == second.draft
    };
    // This probe reports the observed baseline behavior; it does not encode a
    // failing persistence expectation as an accepted new product contract.
    // ignore: avoid_print
    print('M27_DRAFT_PROBE ${jsonEncode(ledger)}');
    second.dispose();
    await store.flush();
    Engine.reset();
  });
}
