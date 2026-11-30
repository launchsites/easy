import 'package:shared_preferences/shared_preferences.dart';

import '../../storage/src/indexed_db_workspace_store.dart';
import '../../storage/workspace_store.dart';

Future<WorkspaceStore> openAiDeviceStore({
  required SharedPreferencesAsync preferences,
  required Future<WorkspaceSnapshot> Function() readLegacy,
  String? databasePath,
}) async {
  if (databasePath != null) {
    throw const WorkspaceStoreException(
      'A device ledger path requires a native workspace.',
    );
  }
  return openIndexedDbWorkspaceStore(
    databaseName: 'easy.ai-device.v1',
    readLegacy: readLegacy,
  );
}
