import 'package:easy/list_pages.dart';
import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/notes/note_drafts.dart';
import 'package:easy/notes/note_recovery_dialog.dart';
import 'package:easy/quick_capture.dart';
import 'package:easy/record_editor.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _key = 'easy.test.note-draft-recovery';
const _title = 'Workshop log';
const _originalBody = 'The durable original.';
const _body = 'An edit made immediately before closing.';
final _original = NoteItem(
  id: 'workshop-log',
  title: _title,
  body: _originalBody,
  updated: DateTime.utc(2026, 11, 27),
  category: 'work',
  folder: 'Workshop',
  tags: const ['Research'],
  pinned: true,
);

void main() {
  for (final isNew in [false, true]) {
    testWidgets(
      'a ${isNew ? 'new' : 'changed'} desktop note recovers after immediate restart',
      (tester) async {
        final fixture = await _Fixture.open(tester);
        if (isNew) {
          await tester.tap(find.text('New').hitTestable());
          await tester.pumpAndSettle();
        } else {
          await fixture.openNote();
        }
        await tester.enterText(fixture.desktopBody, _body);
        await tester.pump();
        expect((await fixture.data()).notes.single.body, _originalBody);
        expect((await fixture.journal.read()).drafts.single.note.body, _body);

        await fixture.restart();
        expect((await fixture.data()).notes.single.body, _originalBody);
        await fixture.recovery();
        final title = isNew ? 'Untitled' : _title;
        expect(fixture.recoveryText(title).hitTestable(), findsOneWidget);
        await tester.tap(fixture.recoveryText('Recover'));
        await tester.pumpAndSettle();
        final data = await fixture.data();
        final recovered = data.notes.singleWhere((note) => note.body == _body);
        expect(recovered.title, title);
        if (isNew) {
          expect(data.notes, hasLength(2));
          expect(recovered.id, isNot(_original.id));
        } else {
          expect(data.notes, hasLength(1));
          expect(recovered.id, _original.id);
          expect(recovered.tags, _original.tags);
          expect(recovered.pinned, isTrue);
        }
        expect((await fixture.journal.read()).drafts, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a newer saved note survives recovery of a conflicted draft as a copy',
    (tester) async {
      final fixture = await _Fixture.open(tester);
      await fixture.openNote();
      final first = await fixture.observer.read();
      final external = _original.withContent(
        title: _title,
        body: 'Saved in the other window.',
      );
      await fixture.observer.save(
        WorkspaceMutation.workspace(
          WorkspaceData.decode(first.snapshot.workspaceJson)
              .copyWith(notes: [external])
              .encode(),
        ),
        expectedRevision: first.revision,
      );

      await tester.enterText(fixture.desktopBody, _body);
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pumpAndSettle();
      expect(find.text('Review draft').hitTestable(), findsOneWidget);
      expect(fixture.bodyText(fixture.desktopBody), _body);
      await tester.tap(find.text('Review draft').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(fixture.recoveryText('Save as copy').hitTestable());
      await tester.pumpAndSettle();

      final notes = (await fixture.data()).notes;
      expect(
        notes.singleWhere((note) => note.id == external.id).toJson(),
        external.toJson(),
      );
      final copy = notes.singleWhere((note) => note.id != external.id);
      expect(copy.body, _body);
      expect(copy.folder, _original.folder);
      expect(copy.tags, _original.tags);
      expect((await fixture.journal.read()).drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone keeps the same note editor open after a storage failure', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester, size: const Size(320, 568));
    await fixture.openNote();
    final edit = find.text('Edit').hitTestable();
    await tester.tap(edit);
    await tester.pumpAndSettle();
    const body = ValueKey('note-markdown-source');
    final editor = find.byType(RecordEditor);
    await tester.enterText(find.byKey(body), _body);
    await tester.pumpAndSettle();
    fixture.platform.rejectNextWrite = true;
    await tester.tap(
      find.widgetWithText(FilledButton, 'Save changes').hitTestable(),
    );
    await tester.pumpAndSettle();

    expect(editor, findsOneWidget);
    expect(fixture.bodyText(find.byKey(body)), _body);
    expect(
      find.text('Changes could not be saved. Your edits are still here.'),
      findsOneWidget,
    );
    expect((await fixture.data()).notes.single.body, _originalBody);
    expect((await fixture.journal.read()).drafts.single.note.body, _body);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Retry save').hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect((await fixture.data()).notes.single.body, _body);
    expect((await fixture.journal.read()).drafts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone checkpoints only Note capture and recovers it after reload',
    (tester) async {
      final fixture = await _Fixture.open(tester, size: const Size(320, 568));
      final capture = find.byType(QuickCapture);
      final input = find.descendant(
        of: capture,
        matching: find.byType(TextField),
      );
      Finder kind(String label) => find.descendant(
        of: capture,
        matching: find.widgetWithText(TextButton, label),
      );
      Future<void> openCapture() async {
        await tester.tap(find.byTooltip('Add item').hitTestable());
        await tester.pumpAndSettle();
      }

      await openCapture();
      await tester.tap(kind('Task'));
      await tester.pumpAndSettle();
      await tester.enterText(input, 'Phone capture');
      await tester.pump();
      expect((await fixture.journal.read()).drafts, isEmpty);
      await tester.tap(kind('Note'));
      await tester.pumpAndSettle();
      final first = (await fixture.journal.read()).drafts.single;
      expect(first.note.title, 'Phone capture');
      expect(first.note.body, isEmpty);
      await tester.tap(kind('Task'));
      await tester.pumpAndSettle();
      expect((await fixture.journal.read()).drafts, isEmpty);
      await tester.tap(kind('Note'));
      await tester.pumpAndSettle();
      await tester.enterText(input, 'Phone capture\n$_body');
      await tester.pump();
      expect(
        (await fixture.journal.read()).drafts.single.note.id,
        first.note.id,
      );

      await fixture.restart();
      expect((await fixture.data()).notes, hasLength(1));
      await fixture.recovery();
      await tester.tap(fixture.recoveryText('Recover').hitTestable());
      await tester.pumpAndSettle();
      expect(
        (await fixture.data()).notes
            .singleWhere((note) => note.id == first.note.id)
            .body,
        _body,
      );
      expect((await fixture.journal.read()).drafts, isEmpty);

      await tester.tap(find.byTooltip('Close note recovery').hitTestable());
      await tester.pumpAndSettle();
      await openCapture();
      await tester.enterText(input, 'Durable pocket note\nA second body.');
      await tester.pump();
      final second = (await fixture.journal.read()).drafts.single;
      await tester.tap(find.byTooltip('Add note').hitTestable());
      await tester.pumpAndSettle();
      expect(capture, findsNothing);
      expect(
        (await fixture.data()).notes
            .singleWhere((note) => note.id == second.note.id)
            .body,
        'A second body.',
      );
      expect((await fixture.journal.read()).drafts, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('phone quick note stays open when the local draft write fails', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester, size: const Size(320, 568));
    final capture = find.byType(QuickCapture);
    final input = find.descendant(
      of: capture,
      matching: find.byType(TextField),
    );
    await tester.tap(find.byTooltip('Add item').hitTestable());
    await tester.pumpAndSettle();
    fixture.platform.rejectDraftWrites = true;
    await tester.enterText(
      input,
      'Phone note with unavailable draft storage\n$_body',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(of: capture, matching: find.byTooltip('Close'))
          .hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(capture, findsOneWidget);
    expect(fixture.bodyText(input), contains(_body));
    expect(
      find.textContaining('The draft could not be updated'),
      findsOneWidget,
    );
    expect((await fixture.data()).notes, hasLength(1));

    await tester.tap(find.byTooltip('Add note').hitTestable());
    await tester.pumpAndSettle();
    expect(capture, findsNothing);
    expect(
      (await fixture.data()).notes
          .singleWhere((note) => note.id != _original.id)
          .body,
      _body,
    );
    expect((await fixture.journal.read()).drafts, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

final class _Fixture {
  _Fixture(this.tester);

  final WidgetTester tester;
  final platform = _RejectingPreferences();
  late final WorkspaceStore observer;
  late final journal = openNoteDraftStore(
    SharedPreferencesAsync(),
    usePreferences: true,
  );
  late final app = EasyApp(
    openStore: ({required preferences, required readLegacy}) =>
        openPreferenceWorkspaceStore(
          preferences: preferences,
          readLegacy: readLegacy,
          key: _key,
        ),
  );

  final desktopBody = find
      .descendant(
        of: find.byType(DesktopNoteEditor),
        matching: find.byType(TextField),
      )
      .last;

  static Future<_Fixture> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final fixture = _Fixture(tester);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = fixture.platform;
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    fixture.observer = await openPreferenceWorkspaceStore(
      preferences: SharedPreferencesAsync(),
      key: _key,
      readLegacy: () async => WorkspaceSnapshot(
        workspaceJson: WorkspaceData(
          events: [],
          tasks: [],
          notes: [_original],
        ).encode(),
        gymSessionJson: [],
        workoutPlanJson: [],
      ),
    );
    await fixture.restart();
    return fixture;
  }

  Future<void> restart() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    if (tester.view.physicalSize.width < 720) {
      await tester.tap(find.byTooltip('Navigate'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Notes').hitTestable());
    } else {
      await tester.tap(find.text('Notes').first);
    }
    await tester.pumpAndSettle();
  }

  Future<WorkspaceData> data() async =>
      WorkspaceData.decode((await observer.read()).snapshot.workspaceJson);

  Future<void> openNote() async {
    await tester.tap(
      find
          .descendant(of: find.byType(NotesPage), matching: find.text(_title))
          .hitTestable(),
    );
    await tester.pumpAndSettle();
  }

  Future<void> recovery() async {
    await tester.tap(find.byTooltip('Note recovery').hitTestable());
    await tester.pumpAndSettle();
  }

  Finder recoveryText(String label) => find.descendant(
    of: find.byType(NoteRecoveryDialog),
    matching: find.text(label),
  );

  String bodyText(Finder field) => tester
      .widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      )
      .controller
      .text;
}

final class _RejectingPreferences extends InMemorySharedPreferencesAsync {
  _RejectingPreferences() : super.empty();

  bool rejectNextWrite = false;
  bool rejectDraftWrites = false;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) async {
    if (rejectDraftWrites && key.startsWith('easy.note-draft.v1.')) {
      throw StateError('Synthetic draft storage failure');
    }
    if (key == _key && rejectNextWrite) {
      rejectNextWrite = false;
      throw StateError('Synthetic workspace write failure');
    }
    return super.setString(key, value, options);
  }
}
