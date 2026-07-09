import 'package:connectivity_plus/connectivity_plus.dart';

/// Thin wrapper around connectivity_plus so the rest of the app depends on
/// a simple `bool` notion of "online" rather than the plugin's raw result
/// types. Kept separate from [SyncService] so connectivity detection can be
/// unit-tested (or swapped) independently of sync/retry logic.
class ConnectivityService {
  final Connectivity _connectivity;

  ConnectivityService({Connectivity? connectivity})
      : _connectivity = connectivity ?? Connectivity();

  Future<bool> isOnline() async {
    final results = await _connectivity.checkConnectivity();
    return _hasConnection(results);
  }

  /// Emits `true` the moment the device regains connectivity, and `false`
  /// when it's lost. This is what lets the sync engine react to
  /// connectivity restoration automatically, with no user action needed.
  Stream<bool> get onConnectivityChanged {
    return _connectivity.onConnectivityChanged.map(_hasConnection);
  }

  bool _hasConnection(List<ConnectivityResult> results) {
    return results.any((r) => r != ConnectivityResult.none);
  }
}
