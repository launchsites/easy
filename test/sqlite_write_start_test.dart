import 'dart:io';
import 'dart:isolate';

import 'package:easy/storage/src/sqlite_configuration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('a prompt native BUSY retries before starting one write', () async {
    final folder = await Directory.systemTemp.createTemp('easy-write-start-');
    addTearDown(() => folder.delete(recursive: true));
    final path = '${folder.path}/workspace.sqlite';
    final holder = sqlite3.open(path);
    final busy = ReceivePort();
    try {
      configureSqliteWal(holder);
      holder.execute('CREATE TABLE records (value INTEGER)');
      holder.execute('BEGIN IMMEDIATE');
      final result = _writeFromAnotherIsolate(path, busy.sendPort);
      await busy.first.timeout(const Duration(seconds: 5));
      holder.execute('ROLLBACK');
      expect(await result, 0);
      expect(holder.select('SELECT value FROM records').single['value'], 7);
    } finally {
      busy.close();
      if (!holder.autocommit) holder.execute('ROLLBACK');
      holder.close();
    }
  });
}

Future<int> _writeFromAnotherIsolate(String path, SendPort firstBusy) =>
    Isolate.run(() {
      final database = sqlite3.open(path);
      var signaled = false;
      try {
        database.busyHandler = (_) {
          if (!signaled) {
            signaled = true;
            firstBusy.send(true);
          }
          return false;
        };
        beginSqliteWrite(database);
        database.execute('INSERT INTO records (value) VALUES (7)');
        database.execute('COMMIT');
        return 0;
      } on SqliteException catch (error) {
        return error.resultCode;
      } finally {
        database.close();
      }
    });
