import 'dart:async';

import 'package:easy/storage/browser_storage_persistence_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _request = find.widgetWithText(
  OutlinedButton,
  'Request persistent storage',
);

void main() {
  testWidgets(
    'permission is requested only on demand and denial can be retried',
    (tester) async {
      final first = Completer<bool?>();
      var requests = 0;
      await _show(
        tester,
        BrowserStoragePersistencePanel(
          read: () async => false,
          request: () {
            requests++;
            return requests == 1 ? first.future : Future.value(true);
          },
        ),
      );
      expect(requests, 0);
      expect(_request.hitTestable(), findsOneWidget);

      await tester.tap(_request);
      await tester.tap(_request);
      await tester.pump();
      expect(requests, 1);
      expect(find.text('Requesting persistent storage…'), findsOneWidget);
      first.complete(false);
      await tester.pumpAndSettle();
      expect(
        find.text('The browser declined persistent storage.'),
        findsOneWidget,
      );
      expect(requests, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(
        find.textContaining('Persistent storage is enabled.'),
        findsOneWidget,
      );
      expect(_request, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an unavailable browser and an existing grant offer no request', (
    tester,
  ) async {
    for (final (status, expected) in [
      (null, 'Persistent storage is unavailable in this browser.'),
      (true, 'Persistent storage is enabled.'),
    ]) {
      await _show(
        tester,
        BrowserStoragePersistencePanel(
          key: ValueKey(status),
          read: () async => status,
          request: () async =>
              throw StateError('Unexpected permission request'),
        ),
      );
      expect(find.textContaining(expected), findsOneWidget);
      expect(_request, findsNothing);
    }
  });

  testWidgets('a read or permission API failure keeps an explicit retry', (
    tester,
  ) async {
    var reads = 0;
    var requests = 0;
    await _show(
      tester,
      BrowserStoragePersistencePanel(
        read: () async {
          if (++reads == 1) throw StateError('Synthetic browser policy error');
          return false;
        },
        request: () async {
          if (++requests == 1) {
            throw StateError('Synthetic browser request error');
          }
          return null;
        },
      ),
    );
    expect(
      find.text('Browser storage status could not be checked.'),
      findsOneWidget,
    );
    expect(requests, 0);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(_request, findsOneWidget);
    expect(reads, 2);
    expect(requests, 0);

    await tester.tap(_request);
    await tester.pumpAndSettle();
    expect(
      find.text('Persistent storage could not be requested.'),
      findsOneWidget,
    );
    await tester.tap(_request);
    await tester.pumpAndSettle();
    expect(
      find.text('Persistent storage is unavailable in this browser.'),
      findsOneWidget,
    );
    expect(requests, 2);
  });
}

Future<void> _show(
  WidgetTester tester,
  BrowserStoragePersistencePanel panel,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: panel)),
    ),
  );
  await tester.pumpAndSettle();
}
