import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/triage_record.dart';
import '../providers/triage_provider.dart';
import '../services/sync_service.dart';
import '../theme/app_theme.dart';

/// The one screen this assessment asks for: a fast, thumb-friendly intake
/// form. It is a "dumb" view — every piece of state it reads comes from
/// [TriageProvider], and every action it triggers is a single provider
/// method call. It has zero knowledge of SQLite, connectivity, or the API.
class TriageFormScreen extends StatefulWidget {
  const TriageFormScreen({super.key});

  @override
  State<TriageFormScreen> createState() => _TriageFormScreenState();
}

class _TriageFormScreenState extends State<TriageFormScreen> {
  final _nameController = TextEditingController();
  final _conditionController = TextEditingController();
  int? _selectedPriority;
  TriageStatus _selectedStatus = TriageStatus.pending;

  @override
  void dispose() {
    _nameController.dispose();
    _conditionController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit(TriageProvider provider) async {
    final success = await provider.submitTriageForm(
      patientName: _nameController.text,
      conditionDescription: _conditionController.text,
      priorityLevel: _selectedPriority,
      status: _selectedStatus,
    );

    if (!mounted) return;

    if (success) {
      // This confirmation fires immediately, whether the device is online
      // or not — the paramedic never sees a network error here, satisfying
      // the "must not fail or show a generic error screen" requirement.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Triage record saved. It will sync automatically.'),
          duration: Duration(seconds: 2),
        ),
      );
      _nameController.clear();
      _conditionController.clear();
      setState(() {
        _selectedPriority = null;
        _selectedStatus = TriageStatus.pending;
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(provider.formError ?? 'Please check the form.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TriageProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Triage Intake')),
      body: SafeArea(
        child: Column(
          children: [
            _SyncStatusBanner(
              pendingCount: provider.pendingCount,
              status: provider.engineStatus,
              onRetry: provider.retrySyncNow,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Patient Name',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _conditionController,
                      minLines: 3,
                      maxLines: 6,
                      decoration: const InputDecoration(
                        labelText: 'Condition Description',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text('Priority Level', style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    _PrioritySelector(
                      selected: _selectedPriority,
                      onChanged: (p) => setState(() => _selectedPriority = p),
                    ),
                    const SizedBox(height: 18),
                    Text('Status', style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    SegmentedButton<TriageStatus>(
                      segments: const [
                        ButtonSegment(
                          value: TriageStatus.pending,
                          label: Text('Pending'),
                        ),
                        ButtonSegment(
                          value: TriageStatus.inTransit,
                          label: Text('In-Transit'),
                        ),
                      ],
                      selected: {_selectedStatus},
                      onSelectionChanged: (s) =>
                          setState(() => _selectedStatus = s.first),
                    ),
                    const SizedBox(height: 28),
                    FilledButton(
                      onPressed: () => _handleSubmit(provider),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                      ),
                      child: const Text(
                        'SUBMIT TRIAGE',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrioritySelector extends StatelessWidget {
  final int? selected;
  final ValueChanged<int> onChanged;

  const _PrioritySelector({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: List.generate(5, (i) {
        final priority = i + 1;
        final color = AppTheme.colorForPriority(priority);
        final isSelected = selected == priority;
        return ChoiceChip(
          label: Text(AppTheme.labelForPriority(priority)),
          selected: isSelected,
          onSelected: (_) => onChanged(priority),
          selectedColor: color,
          backgroundColor: color.withValues(alpha: 0.15),
          labelStyle: TextStyle(
            color: isSelected ? Colors.white : color,
            fontWeight: FontWeight.bold,
          ),
          side: BorderSide(color: color, width: isSelected ? 0 : 1.4),
        );
      }),
    );
  }
}

/// Always-visible strip showing the offline queue state. This is the UI
/// half of the offline-resilience requirement: the paramedic can see at a
/// glance "N records waiting to sync" instead of the app pretending
/// everything is fine or throwing an error dialog.
class _SyncStatusBanner extends StatelessWidget {
  final int pendingCount;
  final SyncEngineStatus status;
  final VoidCallback onRetry;

  const _SyncStatusBanner({
    required this.pendingCount,
    required this.status,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final (icon, text, color) = switch (status) {
      SyncEngineStatus.offline when pendingCount > 0 => (
          Icons.cloud_off,
          '$pendingCount record${pendingCount == 1 ? '' : 's'} saved offline — will sync automatically',
          AppTheme.priorityUrgent,
        ),
      SyncEngineStatus.offline => (
          Icons.cloud_off,
          'Offline — new records will be saved locally',
          AppTheme.textSecondary,
        ),
      SyncEngineStatus.syncing => (
          Icons.sync,
          'Syncing $pendingCount pending record${pendingCount == 1 ? '' : 's'}…',
          AppTheme.accent,
        ),
      SyncEngineStatus.idle when pendingCount > 0 => (
          Icons.schedule,
          '$pendingCount record${pendingCount == 1 ? '' : 's'} queued for sync',
          AppTheme.priorityUrgent,
        ),
      SyncEngineStatus.idle => (
          Icons.cloud_done,
          'All records synced',
          AppTheme.accent,
        ),
    };

    return Material(
      color: AppTheme.surface,
      child: InkWell(
        onTap: pendingCount > 0 ? onRetry : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text, style: TextStyle(color: color, fontSize: 13)),
              ),
              if (pendingCount > 0)
                const Icon(Icons.refresh, size: 16, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
