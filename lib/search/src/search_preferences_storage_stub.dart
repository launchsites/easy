Future<String?> readSearchPreferences(
  String key,
  Future<String?> Function() readLegacy,
) => readLegacy();

Future<String> updateSearchPreferences(
  String key, {
  required Future<String?> Function() readLegacy,
  required Future<void> Function(String) writeLegacy,
  required String Function(String?) update,
}) async {
  final next = update(await readLegacy());
  await writeLegacy(next);
  return next;
}
