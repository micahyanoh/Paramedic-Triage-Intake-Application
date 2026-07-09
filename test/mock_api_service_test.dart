import 'package:flutter_test/flutter_test.dart';
import 'package:paramedic_triage_app/models/triage_record.dart';
import 'package:paramedic_triage_app/services/mock_api_service.dart';

void main() {
  TriageRecord buildRecord({String id = 'r1'}) {
    return TriageRecord(
      id: id,
      patientName: 'Jane Doe',
      conditionDescription: 'Suspected fracture, left arm',
      priorityLevel: 2,
      status: TriageStatus.pending,
      createdAt: DateTime(2026, 7, 9, 12, 0),
    );
  }

  group('MockTriageApiService', () {
    test('respects the artificial delay', () async {
      final api = MockTriageApiService(
        artificialDelay: const Duration(milliseconds: 50),
        failureRate: 0, // deterministic success
      );

      final stopwatch = Stopwatch()..start();
      await api.submitTriage(buildRecord());
      stopwatch.stop();

      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(50));
    });

    test('forceFailure = true always throws ApiException', () async {
      final api = MockTriageApiService(
        artificialDelay: Duration.zero,
        forceFailure: true,
      );

      expect(
        () => api.submitTriage(buildRecord()),
        throwsA(isA<ApiException>()),
      );
    });

    test('forceFailure = false always succeeds', () async {
      final api = MockTriageApiService(
        artificialDelay: Duration.zero,
        forceFailure: false,
      );

      await expectLater(api.submitTriage(buildRecord()), completes);
    });

    test('retrying an already-received id is idempotent (no throw)', () async {
      final api = MockTriageApiService(
        artificialDelay: Duration.zero,
        forceFailure: false,
      );
      final record = buildRecord(id: 'idempotent-1');

      await api.submitTriage(record);
      // Second call for the same id must not throw, even if we now force
      // failures — simulates a retry after a lost success response.
      api.forceFailure = true;
      await expectLater(api.submitTriage(record), completes);
    });

    test('failureRate = 1 always fails', () async {
      final api = MockTriageApiService(
        artificialDelay: Duration.zero,
        failureRate: 1.0,
      );

      expect(
        () => api.submitTriage(buildRecord(id: 'always-fails')),
        throwsA(isA<ApiException>()),
      );
    });
  });
}
