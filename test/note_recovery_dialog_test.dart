import 'package:easy/notes/note_model.dart';
import 'package:easy/notes/note_recovery_dialog.dart';
import 'package:easy/notes/note_trash.dart';
import 'package:easy/ui_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'recovery tabs and restore fit a 320px RTL viewport at 200% text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final deleted = NoteTrashEntry.capture(
        NoteItem(
          id: 'note',
          title: 'A long recovered title',
          body: 'Draft body',
          updated: DateTime.utc(2026, 11, 30),
        ),
        at: DateTime.utc(2026, 11, 30),
      );
      var restored = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: easyTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
              reduceMotion: true,
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => NoteRecoveryDialog(
                    read: () async => NoteRecoverySnapshot(
                      drafts: const [],
                      deleted: [if (!restored) deleted],
                      archived: [deleted.note.withArchive(deleted.deletedAt)],
                      restorableDraftIds: const {},
                      restorableDeletedIds: const {},
                      damagedDrafts: 0,
                      draftReadFailed: false,
                    ),
                    recoverDraft: (_, {required asCopy}) async =>
                        NoteRecoveryResult.failed,
                    discardDraft: (_) async => NoteRecoveryResult.failed,
                    restoreArchived: (_) async => false,
                    restoreDeleted: (entry, {required asCopy}) async {
                      expect(entry, same(deleted));
                      expect(asCopy, isTrue);
                      restored = true;
                      return true;
                    },
                  ),
                ),
                child: const Text('Open recovery'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open recovery'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DefaultTabController>(find.byType(DefaultTabController))
            .animationDuration,
        Duration.zero,
      );
      final archiveTab = find.text('Archive');
      await tester.ensureVisible(archiveTab);
      await tester.pumpAndSettle();
      await tester.tap(archiveTab.hitTestable());
      await tester.pumpAndSettle();
      final archiveSearch = find.byType(TextField);
      await tester.enterText(archiveSearch, 'recovered');
      tester.view.viewInsets = const FakeViewPadding(bottom: 430);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(archiveSearch.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      await tester.pumpAndSettle();
      expect(archiveSearch.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final tab = find.text('Recently Deleted');
      await tester.ensureVisible(tab);
      await tester.pumpAndSettle();
      expect(tab.hitTestable(), findsOneWidget);
      expect(tester.getRect(tab).left, greaterThan(0));
      expect(tester.getRect(tab).right, lessThan(320));
      await tester.tap(tab);
      await tester.pumpAndSettle();
      final action = find.text('Restore as copy');
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(restored, isTrue);
      expect(find.text('Note restored as a copy.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.pumpAndSettle();
      expect(find.text('Note restored as a copy.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
