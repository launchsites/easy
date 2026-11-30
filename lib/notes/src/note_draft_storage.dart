abstract interface class NoteDraftStorage {
  Future<void> write(String key, String value);
  Future<Map<String, String>> read(String prefix);
  Future<bool> removeIfEqual(String key, String value);
}
