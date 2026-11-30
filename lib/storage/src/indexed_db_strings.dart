import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'contracts.dart';

const _objectStore = 'records';

Future<IndexedDbStrings> openIndexedDbStrings(String name) async {
  final ready = Completer<web.IDBDatabase>();
  late final web.IDBOpenDBRequest request;
  try {
    request = web.window.indexedDB.open(name, 1);
  } catch (_) {
    throw const WorkspaceStoreException('Browser storage could not be opened.');
  }
  request.onupgradeneeded = ((web.Event _) {
    final database = request.result as web.IDBDatabase;
    database.createObjectStore(_objectStore);
  }).toJS;
  request.onerror = ((web.Event _) {
    if (!ready.isCompleted) ready.completeError(_databaseError(request.error));
  }).toJS;
  request.onblocked = ((web.Event _) {
    if (!ready.isCompleted) {
      ready.completeError(
        const WorkspaceStoreException(
          'Close older Easy tabs before opening this workspace.',
        ),
      );
    }
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final database = request.result as web.IDBDatabase;
    if (ready.isCompleted) {
      database.close();
    } else {
      ready.complete(database);
    }
  }).toJS;
  return IndexedDbStrings._(await ready.future);
}

class IndexedDbStrings {
  IndexedDbStrings._(this._database) {
    _database.onversionchange = ((web.Event _) => unawaited(close())).toJS;
  }

  final web.IDBDatabase _database;
  final _pending = <Future<void>>{};
  bool _closed = false;

  Future<T> transact<T>(
    void Function(IndexedDbStringTransaction<T>) run, {
    bool write = false,
  }) async {
    if (_closed) {
      throw const WorkspaceStoreException('The workspace is closed.');
    }
    late final web.IDBTransaction transaction;
    try {
      transaction = write
          ? _database.transaction(
              _objectStore.toJS,
              'readwrite',
              web.IDBTransactionOptions(durability: 'strict'),
            )
          : _database.transaction(_objectStore.toJS, 'readonly');
    } catch (_) {
      throw const WorkspaceStoreException(
        'The browser could not start a workspace transaction.',
      );
    }
    final operation = IndexedDbStringTransaction<T>._(transaction);
    final pending = operation._result.future.then<void>(
      (_) {},
      onError: (_) {},
    );
    _pending.add(pending);
    try {
      operation._guard(() => run(operation));
      return await operation._result.future;
    } finally {
      _pending.remove(pending);
    }
  }

  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      _database.close();
    }
    await Future.wait(_pending.toList());
  }
}

/// Callbacks enqueue their next requests synchronously in the same IndexedDB
/// event. An asynchronous callback can outlive the active transaction on Safari.
class IndexedDbStringTransaction<T> {
  IndexedDbStringTransaction._(this._transaction) {
    _transaction.oncomplete = ((web.Event _) {
      if (_finished) {
        _result.complete(_value);
      } else {
        _result.completeError(
          const WorkspaceStoreException(
            'The workspace transaction was incomplete.',
          ),
        );
      }
    }).toJS;
    _transaction.onabort = ((web.Event _) {
      _result.completeError(
        _failure ?? _databaseError(_transaction.error),
        _failureStack,
      );
    }).toJS;
  }

  final web.IDBTransaction _transaction;
  final _result = Completer<T>();
  late final _store = _transaction.objectStore(_objectStore);
  Object? _failure;
  StackTrace? _failureStack;
  bool _finished = false;
  late T _value;

  void _guard(void Function() action) {
    if (_failure != null) return;
    try {
      action();
    } catch (error, stack) {
      _failure = error;
      _failureStack = stack;
      _transaction.abort();
    }
  }

  void get(String key, void Function(String?) receive) {
    final request = _store.get(key.toJS);
    request.onsuccess = ((web.Event _) {
      _guard(() {
        final value = request.result;
        if (value != null && !value.isA<JSString>()) {
          throw const FormatException('Invalid browser workspace data.');
        }
        receive((value as JSString?)?.toDart);
      });
    }).toJS;
  }

  void put(String key, String value) => _store.put(value.toJS, key.toJS);

  void delete(String key) => _store.delete(key.toJS);

  void finish(T value) {
    _value = value;
    _finished = true;
  }
}

WorkspaceStoreException _databaseError(web.DOMException? error) =>
    WorkspaceStoreException(switch (error?.name) {
      'QuotaExceededError' =>
        'Browser storage is full. Your last saved workspace is intact.',
      'SecurityError' => 'This browser blocked access to workspace storage.',
      _ => 'The browser could not commit the workspace operation.',
    });
