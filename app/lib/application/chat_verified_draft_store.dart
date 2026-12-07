import 'dart:convert';
import 'dart:io';

import '../core/chat/chat_recovery_identity.dart';
import 'chat_draft_file_store.dart';
import 'chat_draft_store.dart';
import 'chat_recovery_store.dart';

/// Adds database identity checks around the unchanged M2-2 draft store.
/// Legacy v1 drafts have only session/line IDs: validate reachability, then
/// anchor that identity before the next write. Unreachable records stay put.
class ChatVerifiedDraftStore implements ChatDraftStore {
  final ChatDraftStore inner;
  final ChatRecoveryStore recovery;
  final ChatRecoveryIdentity identity;
  final String? directoryPath;
  final _unisolated = <String>{};
  Future<void> _tail = Future.value();
  ChatVerifiedDraftStore(this.inner, this.recovery, this.identity,
      {this.directoryPath});

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> _check(ChatDraftScope scope, {bool anchor = false}) async {
    final current = switch (scope) {
      FormalDraftScope(:final sessionId, :final storyLineId) =>
        await identity.formal(sessionId, storyLineId),
      PreviewDraftScope(:final cardId) => await identity.preview(cardId),
    };
    final key = 'binding:${scope.key}';
    final saved = await recovery.read(key);
    if (saved != null && saved['identity'] != current) {
      throw StateError('数据库身份与草稿不一致；原草稿已保留，未覆盖。');
    }
    if (saved == null && anchor) {
      await recovery.write(key, {'identity': current});
    }
  }

  @override
  Future<ChatDraftLoad> load(ChatDraftScope scope) => _serial(() async {
        await _check(scope);
        final loaded = await inner.load(scope);
        if (loaded.corrupted) {
          _unisolated.add(scope.key);
          final dir = directoryPath;
          if (dir == null) {
            throw StateError('损坏草稿隔离状态未能核实；原文件保留。');
          }
          final name = switch (scope) {
            FormalDraftScope(:final sessionId, :final storyLineId) =>
              'formal-${ChatDraftFileStore.safeSegment(sessionId)}-${ChatDraftFileStore.safeSegment(storyLineId)}',
            PreviewDraftScope(:final cardId) =>
              'preview-${ChatDraftFileStore.safeSegment(cardId)}',
          };
          final original = File('$dir/$name.json');
          if (await original.exists()) {
            // The v1 adapter could not quarantine by rename. Preserve exact
            // bytes before allowing an edit to reuse the active filename.
            final bytes = await original.readAsBytes();
            await recovery.write(
                'corrupt-draft:${scope.key}:'
                '${DateTime.now().microsecondsSinceEpoch}',
                {
                  'scope': scope.key,
                  'rawBase64': base64Encode(bytes),
                });
          }
          _unisolated.remove(scope.key);
        }
        return loaded;
      });

  @override
  Future<ChatDraftSaveOutcome> save(ChatDraftRecord record) =>
      _serial(() async {
        if (_unisolated.contains(record.scope.key)) {
          throw StateError('损坏草稿未能留证，已阻止覆盖。');
        }
        await _check(record.scope, anchor: true);
        return inner.save(record);
      });

  @override
  Future<void> clear(ChatDraftScope scope, {required int serial}) =>
      _serial(() async {
        if (_unisolated.contains(scope.key)) {
          throw StateError('损坏草稿未能留证，已阻止清除。');
        }
        await _check(scope);
        await inner.clear(scope, serial: serial);
      });

  // No orphan cleanup or blanket wipe is authorized for recovery. These
  // management actions need an explicit, separately reviewed cleanup policy.
  @override
  Future<void> clearSession(String sessionId, {required int serial}) async =>
      throw UnsupportedError('恢复阶段保留失联草稿');
  @override
  Future<void> clearCard(String cardId, {required int serial}) async =>
      throw UnsupportedError('恢复阶段保留失联草稿');
  @override
  Future<void> clearAll() async => throw UnsupportedError('恢复阶段不允许全量清除草稿');
  @override
  Future<void> flush() async {
    await _tail;
    await recovery.flush();
    await inner.flush();
  }
}
