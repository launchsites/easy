import 'dart:convert';
import 'dart:io';

import 'package:easy/main.dart';
import 'package:easy/notes/desktop_note_editor.dart';
import 'package:easy/notes/note_markdown_export.dart';
import 'package:easy/notes/note_model.dart';
import 'package:easy/storage/workspace_store.dart';
import 'package:easy/workspace_data.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

NoteItem _note(String title, [String body = '']) => NoteItem(
  id: 'private-note-id',
  title: title,
  body: body,
  updated: DateTime.utc(2026, 12, 1),
  folder: 'Private folder',
  tags: const ['Private tag'],
  archivedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  test(
    'preserves exact source Markdown and escapes the title as plain text',
    () {
      const body =
          '- [x] **Finish**\r\n\r\n'
          '[one](https://example.com)\r\n'
          '```dart\r\nprint("héllo");\r\n```\r\n';
      final export = NoteMarkdownExport.fromNote(
        _note('  Projects\r\n[Q4] *draft* #  🧪  ', body),
      );
      expect(export.filename, 'Projects [Q4] draft # 🧪.md');
      expect(
        utf8.decode(export.bytes),
        '# Projects \\[Q4\\] \\*draft\\* \\# 🧪\n\n$body',
      );
    },
  );

  test('bounds filename bytes and handles reserved or unsafe names', () {
    final cases = <String, String>{
      '': 'Untitled.md',
      '  .../\\:*?\u0001  ': 'Untitled.md',
      ' ../../人 café ': '人 café.md',
      ' \u007fCON.backup.. ': 'Note CON.backup.md',
      'COM¹': 'Note COM¹.md',
      'conout\$': 'Note conout\$.md',
      '🏃' * 80: '${'🏃' * 60}.md',
    };
    for (final MapEntry(key: title, value: filename) in cases.entries) {
      final export = NoteMarkdownExport.fromNote(_note(title));
      expect(export.filename, filename);
      expect(utf8.encode(export.filename).length, lessThanOrEqualTo(255));
    }
    expect(
      utf8.decode(NoteMarkdownExport.fromNote(_note('  ')).bytes),
      '# Untitled\n',
    );
  });

  testWidgets('desktop export writes the latest saved Markdown', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);

    final output = Directory.systemTemp.createTempSync('easy-note-export-');
    addTearDown(() => output.deleteSync(recursive: true));
    const picker = MethodChannel('plugins.flutter.io/file_selector');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
    String? suggestedFilename;
    final destination = File('${output.path}/custom-filename.md');
    var cancel = true;
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'getSavePath');
      suggestedFilename = call.arguments['suggestedName'] as String;
      return cancel ? null : destination.path;
    });

    final note = _note('Sprint notes', 'Previous body').withArchive(null);
    await tester.pumpWidget(
      EasyApp(
        openStore: ({required preferences, required readLegacy}) =>
            openPreferenceWorkspaceStore(
              preferences: preferences,
              key: 'easy.test.markdown-export',
              readLegacy: () async => WorkspaceSnapshot(
                workspaceJson: WorkspaceData(
                  events: const [],
                  tasks: const [],
                  notes: [note],
                ).encode(),
                gymSessionJson: const [],
                workoutPlanJson: const [],
              ),
            ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(note.title).hitTestable().first);
    await tester.pumpAndSettle();
    final body = find
        .descendant(
          of: find.byType(DesktopNoteEditor),
          matching: find.byType(TextField),
        )
        .last;
    const source = '- [x] **Review**\n\nGuten Morgen 🌻';
    await tester.enterText(body, source);
    await tester.pump();

    Future<void> openExport() async {
      await tester.tap(find.byTooltip('Note options').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export Markdown').hitTestable());
    }

    await openExport();
    await tester.pumpAndSettle();
    expect(suggestedFilename, 'Sprint notes.md');
    expect(destination.existsSync(), isFalse);
    expect(find.text('The note could not be exported.'), findsNothing);

    cancel = false;
    await tester.runAsync(() async {
      await openExport();
      await tester.pumpAndSettle();
      final bytes = utf8.encode('# Sprint notes\n\n$source');
      for (var attempt = 0; attempt < 100; attempt++) {
        if (destination.existsSync() &&
            destination.lengthSync() == bytes.length) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await destination.readAsBytes(), bytes);
    });
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant({TargetPlatform.linux}));
}
