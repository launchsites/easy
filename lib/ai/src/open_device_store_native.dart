import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../storage/workspace_store.dart';

Future<WorkspaceStore> openAiDeviceStore({
  required SharedPreferencesAsync preferences,
  required Future<WorkspaceSnapshot> Function() readLegacy,
  String? databasePath,
}) async {
  final path =
      databasePath ??
      (await getApplicationSupportDirectory()).uri
          .resolve('easy/ai-device.sqlite3')
          .toFilePath();
  return openWorkspaceStore(
    preferences: preferences,
    readLegacy: readLegacy,
    databasePath: path,
  );
}
