import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/backup_transfer.dart';
import 'package:muse_app/core/card_art.dart';
import 'package:muse_app/core/db/app_database.dart';
import 'package:muse_app/core/effective_history.dart';
import 'package:muse_app/core/scoped_summary.dart';

void main() {
  for (final portable in [false, true]) {
    final format = portable ? 'portable package' : 'JSON';
    test(
        'P2-01 restores a proven public summary after a short append ($format)',
        () async {
      final source = AppDatabase.forValidation();
      final target = AppDatabase.forValidation();
      addTearDown(source.close);
      addTearDown(target.close);
      const key = ScopedSummaryKey.public('s', 'main');
      final timestamp = DateTime.utc(2026, 1, 1);

      await source.into(source.conversations).insert(
            ConversationsCompanion.insert(id: key.sessionId),
          );
      Future<void> append(AppDatabase db, int index) async {
        await withEffectiveHistoryMutation(
          db,
          key.sessionId,
          key.storyLineId,
          () async {
            await db.into(db.messages).insert(MessagesCompanion.insert(
                  id: 'm$index',
                  sessionId: key.sessionId,
                  role: index.isEven ? 'assistant' : 'user',
                  content: Value('Original event $index'),
                  createdAt: Value(timestamp),
                ));
          },
        );
      }

      for (var i = 1; i <= scopedSummaryMessageTrigger; i++) {
        await append(source, i);
      }
      // Make the source cursor physically different from its restored rowid.
      await source.customStatement('UPDATE messages SET rowid = rowid + 1000');
      const summary = 'Summary through event 12';
      final generated = await refreshScopedSummary(
        source,
        key,
        generate: (previous, messages) async {
          expect(previous, isEmpty);
          expect(messages, hasLength(12));
          return summary;
        },
      );
      expect(generated.status, ScopedSummaryRefreshStatus.rebuilt);
      final proof =
          await source.select(source.conversationPublicSummaries).getSingle();
      expect(proof.summaryCursorMessageId, 'm12');
      expect(proof.summaryCursorRowid, 1012);
      expect(proof.summaryPrefixDigest, generated.sourceDigest);

      await append(source, 13);
      await append(source, 14);
      final below = await refreshScopedSummary(
        source,
        key,
        generate: (_, __) async => fail('the short suffix must not refresh'),
      );
      expect(below.status, ScopedSummaryRefreshStatus.belowThreshold);
      expect(below.sourceRevision, proof.effectiveHistoryRevision);
      expect(below.sourceDigest, proof.effectiveHistoryDigest);
      expect(below.observedHistory?.revision,
          greaterThan(proof.effectiveHistoryRevision));
      expect(
          below.observedHistory?.digest, isNot(proof.effectiveHistoryDigest));
      expect(
          await source.select(source.conversationPublicSummaries).getSingle(),
          proof);
      expect(await readScopedSummaryForInjection(source, key), summary);

      if (portable) {
        final temp = await Directory.systemTemp.createTemp('p2-01-');
        addTearDown(() => temp.delete(recursive: true));
        final sourceApi = ApiClient.forDatabase(source,
            cardArtStore: CardArtStore('${temp.path}/source'));
        final targetApi = ApiClient.forDatabase(target,
            cardArtStore: CardArtStore('${temp.path}/target'));
        final backup = await sourceApi.exportPortableBackup();
        final preview = await BackupTransfer(targetApi).preview(backup);
        expect(preview.resourceCount, 0);
        await targetApi.importPortableBackup(backup, operationId: 'p2-01');
      } else {
        final backup = await ApiClient.forDatabase(source).exportAll();
        await ApiClient.forDatabase(target).importAll(backup);
      }

      expect(
        await readEffectiveHistory(target, key.sessionId, key.storyLineId),
        await readEffectiveHistory(source, key.sessionId, key.storyLineId),
      );
      final restored =
          await target.select(target.conversationPublicSummaries).getSingle();
      final cursor = await target
          .customSelect(
            "SELECT rowid FROM messages WHERE id = 'm12' "
            "AND session_id = 's' AND story_line_id = 'main'",
          )
          .getSingle();
      final rowid = cursor.read<int>('rowid');
      expect(rowid, isNot(proof.summaryCursorRowid));
      expect(restored.summaryCursorRowid, rowid);
      expect(restored.summaryPrefixRowid, rowid);
      expect(restored.summaryCursorMessageId, proof.summaryCursorMessageId);
      expect(restored.summaryPrefixMessageId, proof.summaryPrefixMessageId);
      expect(restored.summaryPrefixDigest, proof.summaryPrefixDigest);
      expect(restored.effectiveHistoryRevision, proof.effectiveHistoryRevision);
      expect(restored.effectiveHistoryDigest, proof.effectiveHistoryDigest);
      expect(await readScopedSummaryForInjection(target, key), summary);

      for (var i = 15; i <= 2 * scopedSummaryMessageTrigger; i++) {
        await append(target, i);
      }
      final refreshed = await refreshScopedSummary(
        target,
        key,
        generate: (previousSummary, messages) async {
          expect(previousSummary, summary);
          expect(
            messages.map((message) => message['content']),
            List.generate(12, (index) => 'Original event ${index + 13}'),
          );
          return 'Full history through event 24';
        },
      );
      expect(refreshed.status, ScopedSummaryRefreshStatus.extended);
      expect(await readScopedSummaryForInjection(target, key),
          'Full history through event 24');
    });
  }
}
