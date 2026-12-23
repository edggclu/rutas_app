import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/data/local/app_database.dart';

void main() {
  test('una base de la versión 1 conserva sus fotos y gana las columnas del envío', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory(setup: (raw) {
      raw
        ..execute('CREATE TABLE settings_kv (key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (key))')
        ..execute("CREATE TABLE media_queue (uuid TEXT NOT NULL, visit_id INTEGER NOT NULL, kind TEXT NOT NULL, "
            "local_path TEXT NOT NULL, wifi_only INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL DEFAULT 'pending', "
            'created_at_utc INTEGER NOT NULL, PRIMARY KEY (uuid))')
        ..execute("INSERT INTO media_queue (uuid, visit_id, kind, local_path, created_at_utc) VALUES ('a', 7, 'progress', '/x.jpg', 1766500000)")
        ..execute('PRAGMA user_version = 1');
    }));
    addTearDown(db.close);
    final row = (await db.select(db.mediaQueue).get()).single;
    expect(row.uuid, 'a');
    expect(row.eventUuid, isNull);
    expect(row.attempts, 0);
  });
}
