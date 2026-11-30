import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

const _lockError = BrowserSyncStorageException(
  'This browser could not lock its sync storage.',
);

final class BrowserSyncStorageException implements Exception {
  const BrowserSyncStorageException(this.message);

  final String message;
}

String browserSyncDatabase(String? profile) =>
    profile == null ? 'easy.manual-sync.v1' : 'easy.manual-sync.v1.$profile';

/// Web Locks coordinate a short operation across connections and browser tabs.
/// The origin owns the locks, so closing a tab releases all its locks.
Future<T> withBrowserSyncLock<T>(
  String name,
  Future<T> Function() action,
) async {
  final navigator = web.window.navigator;
  if (!web.window.isSecureContext ||
      !navigator.hasProperty('locks'.toJS).toDart) {
    throw const BrowserSyncStorageException(
      'Browser sync needs a secure origin with Web Locks.',
    );
  }
  final finished = Completer<T>();
  Future<JSAny?> run() async {
    try {
      finished.complete(await action());
    } catch (error, stack) {
      finished.completeError(error, stack);
    }
    return null;
  }

  try {
    final request = navigator.locks
        .request(name, ((web.Lock _) => run().toJS).toJS)
        .toDart;
    unawaited(
      request.then<void>(
        (_) {},
        onError: (Object _) {
          if (!finished.isCompleted) finished.completeError(_lockError);
        },
      ),
    );
  } catch (_) {
    throw _lockError;
  }
  return finished.future;
}
