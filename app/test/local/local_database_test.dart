import 'package:flutter_test/flutter_test.dart';
import 'package:jm_manga/local/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('LocalDatabase schema & migration', () {
    test('onCreate creates core tables and v3 indexes', () async {
      final db = await openDatabase(
        inMemoryDatabasePath,
        version: LocalDatabase.currentVersion,
        onCreate: LocalDatabase.onCreate,
      );
      addTearDown(db.close);

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final tableNames = tables.map((r) => r['name'] as String).toSet();
      expect(
        tableNames,
        containsAll(['reading_progress', 'favorites', 'chapter_manifests']),
      );

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index'",
      );
      final indexNames = indexes.map((r) => r['name'] as String).toSet();
      expect(
        indexNames,
        containsAll([
          'idx_progress_owner_album_read',
          'idx_progress_owner_last_read',
          'idx_favorites_owner_cached',
          'idx_chapter_manifests_album',
        ]),
      );
    });

    test('onUpgrade from v1 adds chapter_manifests and v3 indexes', () async {
      final db = await openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);

      await db.execute('''
        CREATE TABLE reading_progress (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          owner_key TEXT NOT NULL,
          album_id TEXT NOT NULL,
          photo_id TEXT NOT NULL,
          title TEXT,
          image_index INTEGER NOT NULL DEFAULT 0,
          is_finished INTEGER NOT NULL DEFAULT 0,
          last_read_at TEXT NOT NULL,
          episode_index INTEGER,
          page_count INTEGER,
          cached_at TEXT NOT NULL,
          UNIQUE(owner_key, album_id, photo_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX idx_progress_owner_album ON reading_progress(owner_key, album_id)',
      );
      await db.execute('''
        CREATE TABLE favorites (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          owner_key TEXT NOT NULL,
          album_id TEXT NOT NULL,
          title TEXT NOT NULL,
          cover_url TEXT,
          author TEXT,
          tags TEXT,
          sync_status TEXT,
          cached_at TEXT NOT NULL,
          UNIQUE(owner_key, album_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX idx_favorites_owner ON favorites(owner_key)',
      );

      await LocalDatabase.onUpgrade(db, 1, LocalDatabase.currentVersion);

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      expect(
        tables.map((r) => r['name'] as String),
        contains('chapter_manifests'),
      );

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index'",
      );
      final indexNames = indexes.map((r) => r['name'] as String).toSet();
      expect(indexNames, contains('idx_progress_owner_album_read'));
      expect(indexNames, contains('idx_favorites_owner_cached'));
      expect(indexNames, isNot(contains('idx_progress_owner_album')));
      expect(indexNames, isNot(contains('idx_favorites_owner')));
    });
  });
}
