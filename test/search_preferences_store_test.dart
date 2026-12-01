@TestOn('vm')
library;

import 'dart:convert';

import 'package:easy/search/search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  const storageKey = 'easy.search.v1';
  const removed = SearchKey(SearchRecordKind.note, 'orchard');
  const added = SearchKey(SearchRecordKind.note, 'tangerine');
  const kept = SearchKey(SearchRecordKind.task, 'workshop');
  const recent = SearchKey(SearchRecordKind.event, 'lunch');
  late SharedPreferencesAsync preferences;

  setUp(() {
    final original = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = original);
    preferences = SharedPreferencesAsync();
  });

  test(
    'concurrent favourite intents preserve saved favourites and recents',
    () async {
      final prior = SearchPreferences(
        recent: [recent],
        favourites: [kept, removed],
      );
      await preferences.setString(storageKey, jsonEncode(prior.toJson()));
      final first = SearchPreferencesStore(preferences);
      final second = SearchPreferencesStore(SharedPreferencesAsync());
      await Future.wait([
        first.update((current) => current.withFavourite(removed, false)),
        second.update((current) => current.withFavourite(added, true)),
      ]);
      final saved = await first.read();
      expect(saved.favourites, {kept, added});
      expect(saved.recent, [recent]);
    },
  );

  test(
    'a damaged snapshot is retained and a later write can proceed',
    () async {
      final store = SearchPreferencesStore(preferences);
      await preferences.setString(storageKey, 'damaged snapshot');
      await expectLater(
        store.update((current) => current.withFavourite(added, true)),
        throwsFormatException,
      );
      expect(await preferences.getString(storageKey), 'damaged snapshot');

      await preferences.setString(
        storageKey,
        jsonEncode(SearchPreferences().toJson()),
      );
      final recovered = await store.update((current) => current.opened(recent));
      expect(recovered.recent, [recent]);
      expect((await store.read()).recent, [recent]);
    },
  );
}
