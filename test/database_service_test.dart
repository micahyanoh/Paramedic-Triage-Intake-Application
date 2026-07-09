import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:paramedic_triage_app/models/triage_record.dart';
import 'package:paramedic_triage_app/services/database_service.dart';

/// These tests run against an in-memory SQLite database via
/// sqflite_common_ffi, so they execute on any machine (CI included)
/// without an emulator or physical device.
void main() {
  late DatabaseService db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = DatabaseService.instance;
    final memoryDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
    );
    await memoryDb.execute('''
      CREATE TABLE triage_records (
        id TEXT PRIMARY KEY,
        patient_name TEXT NOT NULL,
        condition_description TEXT NOT NULL,
        priority_level INTEGER NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        sync_state TEXT NOT NULL,
        sync_attempts INTEGER NOT NULL DEFAULT 0,
        last_sync_error TEXT
      )
    ''');
    db.setDatabaseForTesting(memoryDb);
  });

  TriageRecord buildRecord({String id = 'r1', SyncState? syncState}) {
    return TriageRecord(
      id: id,
      patientName: 'John Smith',
      conditionDescription: 'Chest pain, shortness of breath',
      priorityLevel: 1,
      status: TriageStatus.pending,
      createdAt: DateTime(2026, 7, 9, 8, 30),
      syncState: syncState ?? SyncState.pendingSync,
    );
  }

  group('DatabaseService', () {
    test('insertRecord then getAllRecords round-trips correctly', () async {
      await db.insertRecord(buildRecord());
      final all = await db.getAllRecords();

      expect(all, hasLength(1));
      expect(all.first.patientName, 'John Smith');
      expect(all.first.priorityLevel, 1);
      expect(all.first.syncState, SyncState.pendingSync);
    });

    test('getUnsyncedRecords excludes synced records', () async {
      await db.insertRecord(buildRecord(id: 'a', syncState: SyncState.synced));
      await db.insertRecord(
        buildRecord(id: 'b', syncState: SyncState.pendingSync),
      );
      await db.insertRecord(buildRecord(id: 'c', syncState: SyncState.failed));

      final unsynced = await db.getUnsyncedRecords();

      expect(unsynced.map((r) => r.id), containsAll(['b', 'c']));
      expect(unsynced.map((r) => r.id), isNot(contains('a')));
    });

    test('updateSyncState transitions a record to synced', () async {
      await db.insertRecord(buildRecord(id: 'x'));
      await db.updateSyncState('x', syncState: SyncState.synced);

      final all = await db.getAllRecords();
      expect(all.single.syncState, SyncState.synced);
    });

    test('countPendingSync reflects only non-synced records', () async {
      await db.insertRecord(buildRecord(id: '1'));
      await db.insertRecord(buildRecord(id: '2'));
      await db.insertRecord(buildRecord(id: '3', syncState: SyncState.synced));

      expect(await db.countPendingSync(), 2);
    });
  });
}
