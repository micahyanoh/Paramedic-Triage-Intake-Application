import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/triage_record.dart';

/// Owns the local SQLite persistence layer. This is the "source of truth"
/// on the device — a submitted record is written here synchronously before
/// the app ever attempts a network call, which is what makes the app
/// offline-first rather than offline-tolerant: writes never wait on the
/// network, ever.
///
/// [SyncService] and the UI never touch sqflite directly; they only go
/// through this class, keeping persistence fully decoupled from both the
/// sync logic and the widgets (requirement C: separation of concerns).
class DatabaseService {
  DatabaseService._internal();
  static final DatabaseService instance = DatabaseService._internal();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'paramedic_triage.db');
    return openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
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
        await db.execute(
          'CREATE INDEX idx_sync_state ON triage_records (sync_state)',
        );
      },
    );
  }

  /// Allows tests to inject an in-memory / ffi database instead of the
  /// platform sqflite implementation.
  void setDatabaseForTesting(Database db) {
    _db = db;
  }

  Future<void> insertRecord(TriageRecord record) async {
    final db = await database;
    await db.insert(
      'triage_records',
      record.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<TriageRecord>> getAllRecords() async {
    final db = await database;
    final rows = await db.query(
      'triage_records',
      orderBy: 'created_at DESC',
    );
    return rows.map(TriageRecord.fromDbMap).toList();
  }

  Future<List<TriageRecord>> getUnsyncedRecords() async {
    final db = await database;
    final rows = await db.query(
      'triage_records',
      where: 'sync_state != ?',
      whereArgs: [SyncState.synced.name],
      orderBy: 'created_at ASC', // oldest first — first triaged, first sent
    );
    return rows.map(TriageRecord.fromDbMap).toList();
  }

  Future<int> countPendingSync() async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM triage_records WHERE sync_state != ?',
      [SyncState.synced.name],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> updateSyncState(
    String id, {
    required SyncState syncState,
    int? syncAttempts,
    String? lastSyncError,
  }) async {
    final db = await database;
    final values = <String, Object?>{'sync_state': syncState.name};
    if (syncAttempts != null) values['sync_attempts'] = syncAttempts;
    if (lastSyncError != null) values['last_sync_error'] = lastSyncError;
    await db.update(
      'triage_records',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
