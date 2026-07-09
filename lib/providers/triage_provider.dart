import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/triage_record.dart';
import '../services/database_service.dart';
import '../services/sync_service.dart';

/// The single point of contact between the UI layer and the
/// persistence/sync layers (requirement C: "UI views must be entirely
/// decoupled from your data persistence and sync logic").
///
/// Screens only ever talk to [TriageProvider]. They never import
/// [DatabaseService] or [SyncService] directly, and [SyncService] never
/// imports anything from `lib/screens`. That means the storage engine
/// (sqflite) or the sync transport (mock vs real API) can be swapped
/// without touching a single widget.
class TriageProvider extends ChangeNotifier {
  TriageProvider({
    required DatabaseService database,
    required SyncService syncService,
  })  : _database = database,
        _syncService = syncService {
    _syncService.pendingCountStream.listen((count) {
      _pendingCount = count;
      notifyListeners();
    });
    _syncService.statusStream.listen((status) {
      _engineStatus = status;
      notifyListeners();
    });
  }

  final DatabaseService _database;
  final SyncService _syncService;
  final _uuid = const Uuid();

  List<TriageRecord> _records = [];
  int _pendingCount = 0;
  SyncEngineStatus _engineStatus = SyncEngineStatus.idle;
  String? _formError;

  List<TriageRecord> get records => List.unmodifiable(_records);
  int get pendingCount => _pendingCount;
  SyncEngineStatus get engineStatus => _engineStatus;
  String? get formError => _formError;

  Future<void> initialize() async {
    _syncService.start();
    await refresh();
  }

  Future<void> refresh() async {
    _records = await _database.getAllRecords();
    notifyListeners();
  }

  /// Validates and submits a new triage intake. Returns true on successful
  /// local save (which — by design — is the only thing that determines
  /// success from the paramedic's point of view; network delivery happens
  /// asynchronously and never blocks or fails this call).
  Future<bool> submitTriageForm({
    required String patientName,
    required String conditionDescription,
    required int? priorityLevel,
    required TriageStatus status,
  }) async {
    _formError = _validate(patientName, conditionDescription, priorityLevel);
    if (_formError != null) {
      notifyListeners();
      return false;
    }

    final record = TriageRecord(
      id: _uuid.v4(),
      patientName: patientName.trim(),
      conditionDescription: conditionDescription.trim(),
      priorityLevel: priorityLevel!,
      status: status,
      createdAt: DateTime.now(),
    );

    // This is the offline-interception moment: local persistence happens
    // unconditionally here, regardless of connectivity. queueNewRecord
    // never throws for network reasons.
    await _syncService.queueNewRecord(record);
    await refresh();
    return true;
  }

  String? _validate(String name, String condition, int? priority) {
    if (name.trim().isEmpty) return 'Patient name is required.';
    if (condition.trim().isEmpty) return 'Condition description is required.';
    if (priority == null) return 'Priority level must be selected.';
    if (priority < 1 || priority > 5) return 'Priority must be between 1 and 5.';
    return null;
  }

  Future<void> onAppResumed() => _syncService.onAppResumed();

  Future<void> retrySyncNow() => _syncService.syncPendingRecords();

  @override
  void dispose() {
    _syncService.dispose();
    super.dispose();
  }
}
