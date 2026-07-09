import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:paramedic_triage_app/models/triage_record.dart';
import 'package:paramedic_triage_app/services/connectivity_service.dart';
import 'package:paramedic_triage_app/services/database_service.dart';
import 'package:paramedic_triage_app/services/mock_api_service.dart';
import 'package:paramedic_triage_app/services/sync_service.dart';

/// A controllable fake so tests can flip connectivity on/off deterministically,
/// instead of depending on the real connectivity_plus platform channel
/// (which isn't available in a plain `flutter test` run).
class FakeConnectivityService implements ConnectivityService {
  bool _online = true;
  final _controller = StreamController<bool>.broadcast();

  void setOnline(bool online) {
    _online = online;
    _controller.add(online);
  }

  @override
  Future<bool> isOnline() async => _online;

  @override
  Stream<bool> get onConnectivityChanged => _controller.stream;

  void close() => _controller.close();
}

/// A fake API that always succeeds, so sync outcomes are deterministic and
/// independent of MockTriageApiService's randomised failureRate.
class AlwaysSucceedsApi implements TriageApi {
  int callCount = 0;

  @override
  Future<void> submitTriage(TriageRecord record) async {
    callCount++;
  }
}

/// A fake API that fails every call, to test that failed records stay
/// queued rather than being silently dropped.
class AlwaysFailsApi implements TriageApi {
  @override
  Future<void> submitTriage(TriageRecord record) async {
    throw ApiException('forced failure');
  }
}

void main() {
  late DatabaseService database;
  late FakeConnectivityService connectivity;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = DatabaseService.instance;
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
    database.setDatabaseForTesting(memoryDb);
    connectivity = FakeConnectivityService();
  });

  TriageRecord buildRecord({String id = 'r1'}) {
    return TriageRecord(
      id: id,
      patientName: 'Alex Kim',
      conditionDescription: 'Severe bleeding, right leg',
      priorityLevel: 1,
      status: TriageStatus.pending,
      createdAt: DateTime(2026, 7, 9, 9, 0),
    );
  }

  group('SyncService — offline interception & queuing', () {
    test('queueNewRecord always saves locally, even while offline', () async {
      connectivity.setOnline(false);
      final syncService = SyncService(
        database: database,
        api: AlwaysFailsApi(),
        connectivity: connectivity,
      );

      await syncService.queueNewRecord(buildRecord());

      final all = await database.getAllRecords();
      expect(all, hasLength(1));
      expect(all.first.syncState, SyncState.pendingSync);
    });

    test('does not attempt network calls while offline', () async {
      connectivity.setOnline(false);
      final api = AlwaysSucceedsApi();
      final syncService = SyncService(
        database: database,
        api: api,
        connectivity: connectivity,
      );

      await syncService.queueNewRecord(buildRecord());
      await syncService.syncPendingRecords();

      expect(api.callCount, 0);
      expect(await database.countPendingSync(), 1);
    });
  });

  group('SyncService — automatic sync on reconnection', () {
    test('draining the queue the moment connectivity is restored', () async {
      connectivity.setOnline(false);
      final api = AlwaysSucceedsApi();
      final syncService = SyncService(
        database: database,
        api: api,
        connectivity: connectivity,
      );

      await syncService.queueNewRecord(buildRecord(id: 'a'));
      await syncService.queueNewRecord(buildRecord(id: 'b'));
      expect(await database.countPendingSync(), 2);

      syncService.start();
      // Simulate the device coming back online.
      connectivity.setOnline(true);

      // Give the connectivity-change listener + async sync a moment to run.
      await Future.delayed(const Duration(milliseconds: 50));

      expect(api.callCount, 2);
      expect(await database.countPendingSync(), 0);

      syncService.dispose();
      connectivity.close();
    });

    test('failed records remain queued for the next sync attempt', () async {
      connectivity.setOnline(true);
      final api = AlwaysFailsApi();
      final syncService = SyncService(
        database: database,
        api: api,
        connectivity: connectivity,
      );

      await syncService.queueNewRecord(buildRecord(id: 'fail-me'));
      await syncService.syncPendingRecords();

      final record = (await database.getAllRecords()).single;
      expect(record.syncState, SyncState.failed);
      expect(record.syncAttempts, greaterThanOrEqualTo(1));
      // Still counted as "pending" for the queue banner / next retry.
      expect(await database.countPendingSync(), 1);

      syncService.dispose();
      connectivity.close();
    });

    test('onAppResumed re-triggers a sync attempt', () async {
      connectivity.setOnline(true);
      final api = AlwaysSucceedsApi();
      final syncService = SyncService(
        database: database,
        api: api,
        connectivity: connectivity,
      );

      await syncService.queueNewRecord(buildRecord());
      // queueNewRecord already fires a sync; wait for it, then verify a
      // fresh call to onAppResumed doesn't error and re-checks the queue.
      await Future.delayed(const Duration(milliseconds: 20));
      await syncService.onAppResumed();

      expect(await database.countPendingSync(), 0);

      syncService.dispose();
      connectivity.close();
    });
  });
}
