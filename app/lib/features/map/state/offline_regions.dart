import 'package:flutter/foundation.dart';

import '../models/offline_region.dart';
import '../services/offline_region_store.dart';
import 'download_manager.dart';

/// The saved areas on this device, reconciled with what is on the disk.
///
/// Written for the field review app in place of TriTrack's
/// `offlineRegionsProvider` (`lib/features/map/providers/
/// offline_regions_provider.dart` at commit 90967b6), which is a Riverpod
/// provider. It does what that one does: it reloads, after a reconcile with
/// the disk, whenever a download starts, finishes, fails or is cancelled
/// (not on every progress tick), and a screen calls [refresh] after a rename
/// or a delete.
class OfflineRegions extends ValueNotifier<List<OfflineRegion>> {
  OfflineRegions._(this._manager) : super(const []) {
    _manager.addListener(_onJobs);
  }

  static final OfflineRegions instance =
      OfflineRegions._(DownloadManager.instance);

  final DownloadManager _manager;
  String _lastStates = '';

  /// The store read and written. Replaced only by tests.
  @visibleForTesting
  OfflineRegionStore Function() storeFactory = OfflineRegionStore.new;

  void _onJobs() {
    final states = [
      for (final j in _manager.jobs) '${j.id}:${j.status.name}',
    ].join(',');
    if (states == _lastStates) return;
    _lastStates = states;
    refresh();
  }

  /// Reconciles the saved-areas list with the disk and reloads it.
  Future<void> refresh() async {
    final store = storeFactory();
    try {
      await store.reconcileWithDisk(tileCounter: const TileCacheCounter());
      value = await store.loadAll();
    } catch (_) {
      // A list that cannot be read leaves the last one showing.
    }
  }
}
