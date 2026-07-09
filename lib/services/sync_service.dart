import 'dart:async';

import '../models/triage_record.dart';
import 'connectivity_service.dart';
import 'database_service.dart';
import 'mock_api_service.dart';

enum SyncEngineStatus { idle, syncing, offline }

/// The offline-first resilience engine.
///
/// Responsibilities (and nothing else — persistence lives in
/// [DatabaseService], the network call lives behind [TriageApi]):
///  1. Watch connectivity and, the instant the device comes back online,
///     drain every locally-queued record to the server.
///  2. Never block the UI thread — all work here is async and fire-and-forget
///     from the caller's point of view; the UI observes progress via
///     [pendingCountStream] / [statusStream] instead of awaiting sync calls.
///  3. Be safe to call repeatedly (e.g. on app resume) without double-sending
///     records that are already mid-flight — guarded by [_isSyncing].
///  4. Retry with a small backoff instead of hammering the network when the
///     mock API simulates a flaky connection.
class SyncService {
  SyncService({
    required DatabaseService database,
    required TriageApi api,
    required ConnectivityService connectivity,
  })  : _database = database,
        _api = api,
        _connectivity = connectivity;

  final DatabaseService _database;
  final TriageApi _api;
  final ConnectivityService _connectivity;

  StreamSubscription<bool>? _connectivitySub;
  bool _isSyncing = false;
  static const int _maxAttemptsBeforeBackoffCap = 5;

  final _pendingCountController = StreamController<int>.broadcast();
  final _statusController =
      StreamController<SyncEngineStatus>.broadcast();

  /// Emits the current number of records still waiting to reach the server.
  /// The UI subscribes to this to show "3 pending sync" instead of the app
  /// ever showing a hard error.
  Stream<int> get pendingCountStream => _pendingCountController.stream;
  Stream<SyncEngineStatus> get statusStream => _statusController.stream;

  /// Starts listening for connectivity restoration. Call once, e.g. from
  /// the app's composition root / provider setup.
  void start() {
    _connectivitySub = _connectivity.onConnectivityChanged.listen((online) {
      if (online) {
        // Connection just came back — drain the queue automatically.
        syncPendingRecords();
      } else {
        _statusController.add(SyncEngineStatus.offline);
      }
    });
    // Also attempt a sync immediately in case there's already a backlog
    // from a previous session (e.g. app was killed mid-queue).
    syncPendingRecords();
  }

  void dispose() {
    _connectivitySub?.cancel();
    _pendingCountController.close();
    _statusController.close();
  }

  /// Call from a lifecycle observer when the app returns to the foreground.
  /// Covers the case where connectivity changed while the app was
  /// backgrounded and the OS didn't deliver (or we missed) the stream event.
  Future<void> onAppResumed() => syncPendingRecords();

  /// Persists a new record locally first (this always succeeds, online or
  /// not — that's the offline interception requirement), then opportunistically
  /// tries to sync immediately without blocking the caller.
  Future<void> queueNewRecord(TriageRecord record) async {
    await _database.insertRecord(record);
    await _refreshPendingCount();
    // Fire-and-forget: don't make form submission wait on the network.
    unawaited(syncPendingRecords());
  }

  /// Drains every unsynced record, in order, to the mock/real API.
  /// Safe to call as often as you like — re-entrant calls are ignored while
  /// a sync is already in flight.
  Future<void> syncPendingRecords() async {
    if (_isSyncing) return;

    final online = await _connectivity.isOnline();
    if (!online) {
      _statusController.add(SyncEngineStatus.offline);
      return;
    }

    _isSyncing = true;
    _statusController.add(SyncEngineStatus.syncing);
    try {
      final pending = await _database.getUnsyncedRecords();
      for (final record in pending) {
        // Bail out early (rather than mid-batch-erroring) if connectivity
        // drops again partway through the batch — remaining records simply
        // stay queued for the next trigger.
        if (!await _connectivity.isOnline()) break;
        await _syncOne(record);
      }
    } finally {
      _isSyncing = false;
      await _refreshPendingCount();
      _statusController.add(SyncEngineStatus.idle);
    }
  }

  Future<void> _syncOne(TriageRecord record) async {
    try {
      await _api.submitTriage(record);
      await _database.updateSyncState(
        record.id,
        syncState: SyncState.synced,
      );
    } on ApiException catch (e) {
      final attempts = record.syncAttempts + 1;
      await _database.updateSyncState(
        record.id,
        syncState: SyncState.failed,
        syncAttempts: attempts,
        lastSyncError: e.message,
      );
      // Small backoff before the next record, capped so one very flaky
      // record can't stall the whole batch for long.
      final backoffMs = 200 * attempts.clamp(1, _maxAttemptsBeforeBackoffCap);
      await Future.delayed(Duration(milliseconds: backoffMs));
    }
  }

  Future<void> _refreshPendingCount() async {
    final count = await _database.countPendingSync();
    _pendingCountController.add(count);
  }
}
