import 'dart:async';
import 'package:muse_app/api.dart';
import 'package:muse_app/application/worldbook_management.dart';

class FaultAccess extends WorldbookManagementAccess {
  FaultAccess(super.api);
  bool readFails = false, failRefreshAfterWrite = false;
  bool loseCreate = false, loseCopy = false;
  int creates = 0, copies = 0, deletes = 0;
  String? confirmedToken;
  Completer<void>? hold;
  Future<List<ManagedWorldbookSummary>> Function(WorldbookManagementScope)?
      read;
  ManagedWorldbookDeleteResult? deletionResult;
  @override
  Future<List<ManagedWorldbookSummary>> inspect(
      WorldbookManagementScope scope) async {
    if (readFails) throw StateError('synthetic read failure');
    return read == null ? super.inspect(scope) : read!(scope);
  }

  @override
  Future<String> create(WorldbookManagementScope scope, String name,
      String description, String mode) async {
    creates++;
    await hold?.future;
    final id = await super.create(scope, name, description, mode);
    if (failRefreshAfterWrite) readFails = true;
    if (loseCreate) throw StateError('lost acknowledgement after commit');
    return id;
  }

  @override
  Future<String> copy(String novelId, String sourceId) async {
    copies++;
    await hold?.future;
    final id = await super.copy(novelId, sourceId);
    if (failRefreshAfterWrite) readFails = true;
    if (loseCopy) throw StateError('lost copy acknowledgement');
    return id;
  }

  @override
  Future<ManagedWorldbookDeleteResult> delete(
      WorldbookManagementScope scope, ManagedWorldbookSummary confirmed) async {
    deletes++;
    confirmedToken = confirmed.deletionToken;
    await hold?.future;
    final result = deletionResult ?? await super.delete(scope, confirmed);
    if (failRefreshAfterWrite) readFails = true;
    return result;
  }
}
