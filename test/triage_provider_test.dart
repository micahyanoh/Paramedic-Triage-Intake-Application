import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:paramedic_triage_app/models/triage_record.dart';
import 'package:paramedic_triage_app/providers/triage_provider.dart';
import 'package:paramedic_triage_app/services/database_service.dart';
import 'package:paramedic_triage_app/services/mock_api_service.dart';
import 'package:paramedic_triage_app/services/sync_service.dart';

import 'sync_service_test.dart' show FakeConnectivityService;

void main() {
  late DatabaseService database;
  late FakeConnectivityService connectivity;
  late TriageProvider provider;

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

    connectivity = FakeConnectivityService()..setOnline(false);
    final syncService = SyncService(
      database: database,
      api: MockTriageApiService(failureRate: 0, artificialDelay: Duration.zero),
      connectivity: connectivity,
    );
    provider = TriageProvider(database: database, syncService: syncService);
    await provider.initialize();
  });

  group('TriageProvider — validation', () {
    test('rejects a blank patient name', () async {
      final ok = await provider.submitTriageForm(
        patientName: '',
        conditionDescription: 'Minor laceration',
        priorityLevel: 4,
        status: TriageStatus.pending,
      );

      expect(ok, isFalse);
      expect(provider.formError, contains('Patient name'));
      expect(provider.records, isEmpty);
    });

    test('rejects a blank condition description', () async {
      final ok = await provider.submitTriageForm(
        patientName: 'Sam Otieno',
        conditionDescription: '   ',
        priorityLevel: 3,
        status: TriageStatus.pending,
      );

      expect(ok, isFalse);
      expect(provider.formError, contains('Condition description'));
    });

    test('rejects a missing priority level', () async {
      final ok = await provider.submitTriageForm(
        patientName: 'Sam Otieno',
        conditionDescription: 'Twisted ankle',
        priorityLevel: null,
        status: TriageStatus.pending,
      );

      expect(ok, isFalse);
      expect(provider.formError, contains('Priority level'));
    });
  });

  group('TriageProvider — submission & offline behaviour', () {
    test('a valid submission is saved locally immediately, even offline',
        () async {
      connectivity.setOnline(false);

      final ok = await provider.submitTriageForm(
        patientName: 'Grace Wanjiru',
        conditionDescription: 'Difficulty breathing',
        priorityLevel: 1,
        status: TriageStatus.pending,
      );

      expect(ok, isTrue);
      expect(provider.records, hasLength(1));
      expect(provider.records.first.isCritical, isTrue);
      expect(provider.pendingCount, 1);
    });

    test('submitting never throws even when the network is unreachable',
        () async {
      connectivity.setOnline(false);

      await expectLater(
        provider.submitTriageForm(
          patientName: 'Peter Mwangi',
          conditionDescription: 'Suspected concussion',
          priorityLevel: 2,
          status: TriageStatus.inTransit,
        ),
        completion(isTrue),
      );
    });
  });
}
