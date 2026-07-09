import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/triage_provider.dart';
import 'screens/triage_form_screen.dart';
import 'services/connectivity_service.dart';
import 'services/database_service.dart';
import 'services/mock_api_service.dart';
import 'services/sync_service.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const ParamedicTriageApp());
}

class ParamedicTriageApp extends StatefulWidget {
  const ParamedicTriageApp({super.key});

  @override
  State<ParamedicTriageApp> createState() => _ParamedicTriageAppState();
}

class _ParamedicTriageAppState extends State<ParamedicTriageApp>
    with WidgetsBindingObserver {
  late final TriageProvider _triageProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Composition root: this is the only place concrete service
    // implementations are wired together. Every other file depends on
    // abstractions (TriageApi) or the provider, never on this wiring.
    final database = DatabaseService.instance;
    final api = MockTriageApiService(
      artificialDelay: const Duration(seconds: 2),
      failureRate: 0.3,
    );
    final connectivity = ConnectivityService();
    final syncService = SyncService(
      database: database,
      api: api,
      connectivity: connectivity,
    );

    _triageProvider = TriageProvider(
      database: database,
      syncService: syncService,
    )..initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Requirement C: predictable sync behaviour when the app is minimized
    // and brought back to the foreground — re-check the queue on resume in
    // case a connectivity-change event was missed while backgrounded.
    if (state == AppLifecycleState.resumed) {
      _triageProvider.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _triageProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _triageProvider,
      child: MaterialApp(
        title: 'Paramedic Triage Intake',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.themeData,
        home: const TriageFormScreen(),
      ),
    );
  }
}
