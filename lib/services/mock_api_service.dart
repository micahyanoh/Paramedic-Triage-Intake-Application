import 'dart:math';

import '../models/triage_record.dart';

/// Stands in for a real backend. Per the assessment brief, no live server
/// is required — this class simulates `POST /api/v1/triage` with a
/// realistic network delay and a configurable random failure rate so the
/// sync queue's retry behaviour can be exercised and demonstrated without
/// any external dependency.
///
/// Swapping this for a real HTTP client (e.g. `dio` / `http`) later is a
/// one-file change: [SyncService] only depends on the [TriageApi]
/// interface below, never on this implementation directly.
abstract class TriageApi {
  Future<void> submitTriage(TriageRecord record);
}

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => 'ApiException: $message';
}

class MockTriageApiService implements TriageApi {
  MockTriageApiService({
    this.artificialDelay = const Duration(seconds: 2),
    this.failureRate = 0.3,
    Random? random,
  }) : _random = random ?? Random();

  /// Simulated round-trip latency, per the brief's "artificial 2-second
  /// delay" requirement.
  final Duration artificialDelay;

  /// Probability (0.0–1.0) that an otherwise-successful call fails, to
  /// simulate flaky field connectivity even while nominally "online".
  final double failureRate;

  final Random _random;

  /// Manual override for demos: force every call to fail (simulates
  /// Airplane Mode / total network loss) or force success, bypassing the
  /// random roll. Leave null to use [failureRate].
  bool? forceFailure;

  /// Tracks ids the mock server has "received", so re-sent retries for a
  /// record that actually made it through (but whose success response was
  /// lost) are idempotent instead of creating duplicates.
  final Set<String> _receivedIds = {};

  @override
  Future<void> submitTriage(TriageRecord record) async {
    await Future.delayed(artificialDelay);

    if (_receivedIds.contains(record.id)) {
      return; // already received — idempotent no-op success
    }

    final shouldFail = forceFailure ?? (_random.nextDouble() < failureRate);
    if (shouldFail) {
      throw ApiException('Simulated network failure for record ${record.id}');
    }

    _receivedIds.add(record.id);
  }
}
