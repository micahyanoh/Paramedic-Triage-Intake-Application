/// Clinical / dispatch status of the patient, as set by the paramedic.
/// This is distinct from [SyncState], which tracks whether the record has
/// reached the server yet.
enum TriageStatus { pending, inTransit }

extension TriageStatusX on TriageStatus {
  String get label => switch (this) {
        TriageStatus.pending => 'Pending',
        TriageStatus.inTransit => 'In-Transit',
      };

  static TriageStatus fromLabel(String value) => switch (value) {
        'In-Transit' => TriageStatus.inTransit,
        _ => TriageStatus.pending,
      };
}

/// Local sync-queue state for a record. Never shown to the paramedic as a
/// clinical field — it exists purely so the sync engine and UI can reason
/// about "has this reached the server yet?".
enum SyncState { pendingSync, syncing, synced, failed }

extension SyncStateX on SyncState {
  static SyncState fromValue(String value) => SyncState.values.firstWhere(
        (e) => e.name == value,
        orElse: () => SyncState.pendingSync,
      );
}

/// A single triage intake record.
///
/// [id] is generated client-side (UUID v4) at creation time — this is what
/// makes offline creation safe: the record has a permanent, globally-unique
/// identity before it has ever touched the network, so a retried upload can
/// never create a duplicate on the server (the mock API treats POSTs with
/// an already-seen id as a no-op success).
class TriageRecord {
  final String id;
  final String patientName;
  final String conditionDescription;
  final int priorityLevel; // 1 (most critical) .. 5 (least)
  final TriageStatus status;
  final DateTime createdAt;
  final SyncState syncState;
  final int syncAttempts;
  final String? lastSyncError;

  const TriageRecord({
    required this.id,
    required this.patientName,
    required this.conditionDescription,
    required this.priorityLevel,
    required this.status,
    required this.createdAt,
    this.syncState = SyncState.pendingSync,
    this.syncAttempts = 0,
    this.lastSyncError,
  }) : assert(priorityLevel >= 1 && priorityLevel <= 5,
            'priorityLevel must be between 1 and 5');

  bool get isCritical => priorityLevel <= 2;

  TriageRecord copyWith({
    SyncState? syncState,
    int? syncAttempts,
    String? lastSyncError,
  }) {
    return TriageRecord(
      id: id,
      patientName: patientName,
      conditionDescription: conditionDescription,
      priorityLevel: priorityLevel,
      status: status,
      createdAt: createdAt,
      syncState: syncState ?? this.syncState,
      syncAttempts: syncAttempts ?? this.syncAttempts,
      lastSyncError: lastSyncError ?? this.lastSyncError,
    );
  }

  /// Row representation for sqflite.
  Map<String, Object?> toDbMap() {
    return {
      'id': id,
      'patient_name': patientName,
      'condition_description': conditionDescription,
      'priority_level': priorityLevel,
      'status': status.label,
      'created_at': createdAt.toIso8601String(),
      'sync_state': syncState.name,
      'sync_attempts': syncAttempts,
      'last_sync_error': lastSyncError,
    };
  }

  factory TriageRecord.fromDbMap(Map<String, Object?> map) {
    return TriageRecord(
      id: map['id'] as String,
      patientName: map['patient_name'] as String,
      conditionDescription: map['condition_description'] as String,
      priorityLevel: map['priority_level'] as int,
      status: TriageStatusX.fromLabel(map['status'] as String),
      createdAt: DateTime.parse(map['created_at'] as String),
      syncState: SyncStateX.fromValue(map['sync_state'] as String),
      syncAttempts: map['sync_attempts'] as int? ?? 0,
      lastSyncError: map['last_sync_error'] as String?,
    );
  }

  /// Wire payload for POST /api/v1/triage. Deliberately excludes local-only
  /// sync bookkeeping (sync_state, sync_attempts) — the server doesn't need
  /// to know how many times we retried.
  Map<String, Object?> toApiJson() {
    return {
      'id': id,
      'patient_name': patientName,
      'condition_description': conditionDescription,
      'priority_level': priorityLevel,
      'status': status.label,
      'created_at': createdAt.toIso8601String(),
    };
  }
}
