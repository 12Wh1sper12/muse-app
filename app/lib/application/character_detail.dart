import 'dart:io';
import 'dart:typed_data';

import '../api.dart';
import 'novel_characters.dart';
import 'observable.dart';

class CharacterDetailController extends ObservableState {
  final ApiClient api;
  final String cardId;
  final String? novelId;
  final bool allowAdd;

  CharacterDetailController({
    required this.api,
    required this.cardId,
    this.novelId,
    this.allowAdd = true,
  });

  bool loading = false, busy = false, notFound = false;
  bool addedToNovel = false, changed = false;
  CardDetailView? card;
  String? sourceRevision, loadError, actionError;
  int _readEpoch = 0;
  bool _disposed = false;

  Future<void> load() => refresh();

  Future<void> refresh() async {
    if (_disposed) return;
    final epoch = ++_readEpoch;
    loading = true;
    loadError = null;
    notFound = false;
    notifyListeners();
    try {
      CardDetailView? detail;
      String? revision;
      var added = false;
      final fetched = await api.getCardDetail(cardId);
      if (allowAdd) {
        if (fetched != null &&
            fetched.novelId == null &&
            fetched.currentRevisionId != null) {
          detail = fetched;
          revision = fetched.currentRevisionId;
          final target = novelId;
          if (target != null) {
            added = (await api.writingCharacters(target))
                .any((item) => item['source_card_id'] == cardId);
          }
        }
      } else {
        detail = fetched;
      }
      if (epoch != _readEpoch) return;
      card = detail;
      sourceRevision = revision;
      addedToNovel = added;
      notFound = detail == null;
    } catch (error) {
      if (epoch == _readEpoch) loadError = error.toString();
    } finally {
      if (epoch == _readEpoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void markChanged() {
    if (_disposed) return;
    changed = true;
    notifyListeners();
  }

  Future<String> replaceAvatar(Uint8List bytes, String ext) => _run(() async {
        final path = await api.setCardAvatar(cardId, bytes, ext);
        markChanged();
        await refresh();
        return path;
      });

  Future<File?> avatarFile(String? path) => api.cardAvatarFile(path);

  /// The card's multi-character mark as stored (null when never set).
  MultiCharacterMark? get multiCharacterMark {
    final data = card?.data;
    return data == null ? null : readMultiCharacterMark(data);
  }

  /// Saves a new multi-character mark as a new revision of the card.
  Future<void> setMultiCharacterMark(MultiCharacterMark mark) => _run(() async {
        await api.setCardMultiCharacterMark(cardId, mark);
        markChanged();
        await refresh();
      });

  /// The card's web mode switches as stored (off when never set).
  WebCardSettings get webSettings {
    final data = card?.data;
    return data == null ? WebCardSettings.off : readWebCardSettings(data);
  }

  /// What the card says about its web side: pages, scripts, hosts.
  WebCardSignals? get webSignals {
    final data = card?.data;
    return data == null ? null : readWebCardSignals(data);
  }

  /// Saves web mode switches as a new revision of the card.
  Future<void> setWebSettings(WebCardSettings settings) => _run(() async {
        await api.setCardWebSettings(cardId, settings);
        markChanged();
        await refresh();
      });

  /// 卡里带的正则脚本，顺序和运行顺序一致。
  List<CardRegexScript> get regexScripts {
    final data = card?.data;
    return data == null ? const [] : describeCardRegexScripts(data);
  }

  /// 打开或关掉一条正则脚本，存为卡的新修订。已经复制进作品的角色不受影响。
  Future<void> setRegexScriptEnabled(CardRegexScript script, bool enabled) =>
      _run(() async {
        await api.setCardRegexScriptEnabled(cardId,
            source: script.source, index: script.index, enabled: enabled);
        markChanged();
        await refresh();
      });

  Future<List<NovelSummary>> listTargetNovels() => api.listNovelSummaries();

  Future<void> addToNovel(String targetNovelId) => _run(() async {
        final revision = sourceRevision;
        if (revision == null) throw StateError('角色来源不可用');
        await NovelCharacters(api).add(targetNovelId, cardId, revision);
        if (!_disposed && novelId != null && targetNovelId == novelId) {
          _readEpoch++;
          loading = false;
          addedToNovel = true;
        }
      });

  Future<List<CardReference>> checkReferencingSessions() async => [
        for (final ref in await api.listSessionsReferencingCard(cardId))
          CardReference(id: ref.id, name: ref.name),
      ];

  Future<CardDeleteResult> deleteCard() => _run(() async {
        final result = await api.deleteCardGuarded(cardId);
        if (!_disposed && result.status != CardDeleteStatus.referenced) {
          _readEpoch++;
          loading = false;
          card = null;
          notFound = true;
          sourceRevision = null;
          addedToNovel = false;
          if (result.status == CardDeleteStatus.deleted) changed = true;
        }
        return result;
      });

  Future<T> _run<T>(Future<T> Function() action) async {
    if (_disposed || busy) throw StateError('角色操作暂不可用');
    busy = true;
    actionError = null;
    notifyListeners();
    try {
      return await action();
    } catch (error) {
      actionError = error.toString();
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _readEpoch++;
    super.dispose();
  }
}
