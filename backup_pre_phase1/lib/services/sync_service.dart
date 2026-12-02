import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/building.dart';
import '../models/published_map.dart';
import 'building_repository.dart';
import 'supabase_service.dart';

/// Automatic Synchronization Service.
///
/// Listens to Supabase Realtime for published map changes, checks remote version numbers,
/// downloads updated maps, destinations, and visual landmarks, and caches them locally
/// for offline availability.
class SyncService extends ChangeNotifier {
  static SyncService? _instance;
  static SyncService get instance => _instance ??= SyncService._();

  SyncService._();

  final SupabaseService _supabase = SupabaseService.instance;
  final BuildingRepository _repo = BuildingRepository.instance;

  SyncStatus _status = SyncStatus.idle;
  int? _localVersion;
  int? _remoteVersion;
  DateTime? _lastSyncTime;
  String _message = 'Ready';
  RealtimeChannel? _realtimeChannel;
  String? _subscribedBuildingId;

  SyncStatus get status => _status;
  int? get localVersion => _localVersion;
  int? get remoteVersion => _remoteVersion;
  DateTime? get lastSyncTime => _lastSyncTime;
  String get message => _message;

  /// Initializes synchronization for a building and starts listening to Realtime updates.
  Future<void> initForBuilding(String buildingId) async {
    if (_subscribedBuildingId == buildingId) return;
    _subscribedBuildingId = buildingId;

    try {
      final localBld = await _repo.loadBuilding(buildingId: buildingId);
      _localVersion = localBld.publishedVersion;
    } catch (_) {}

    // Start Realtime subscription if Supabase is active
    _setupRealtimeSubscription(buildingId);

    // Initial check
    await checkForUpdates(buildingId);
  }

  void _setupRealtimeSubscription(String buildingId) {
    if (!_supabase.isInitialized || _supabase.client == null) return;
    if (_subscribedBuildingId == buildingId && _realtimeChannel != null) return;

    try {
      _realtimeChannel?.unsubscribe();
      _subscribedBuildingId = buildingId;

      _realtimeChannel = _supabase.client!
          .channel('public:published_map_versions:$buildingId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'published_map_versions',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'building_id',
              value: buildingId,
            ),
            callback: (payload) {
              debugPrint('[SyncService] Realtime update detected: ${payload.newRecord}');
              final newVer = payload.newRecord['version'] as int?;
              if (newVer != null && (_localVersion == null || newVer > _localVersion!)) {
                _remoteVersion = newVer;
                _message = 'New published version $newVer detected via Realtime.';
                notifyListeners();
                // Automatically fetch and apply the new published configuration
                downloadAndApplyPublishedMap(buildingId);
              }
            },
          )
          .subscribe();

      debugPrint('[SyncService] Subscribed to Realtime channel for building $buildingId');
    } catch (e) {
      debugPrint('[SyncService] Realtime subscription error: $e');
    }
  }

  /// Checks if a newer published version is available on Supabase backend.
  Future<bool> checkForUpdates(String buildingId) async {
    if (!_supabase.isInitialized || _supabase.client == null) {
      _status = SyncStatus.offlineCached;
      _message = 'Offline mode (Using local cached map)';
      notifyListeners();
      return false;
    }

    _status = SyncStatus.checking;
    _message = 'Checking for published map updates...';
    notifyListeners();

    try {
      final remoteVer = await _supabase.getLatestPublishedVersion(buildingId);
      _remoteVersion = remoteVer;

      final localBld = await _repo.loadBuilding(buildingId: buildingId);
      _localVersion = localBld.publishedVersion;

      if (remoteVer != null && remoteVer > _localVersion!) {
        _status = SyncStatus.downloading;
        _message = 'New map version $remoteVer available. Downloading...';
        notifyListeners();

        await downloadAndApplyPublishedMap(buildingId);
        return true;
      } else {
        _status = SyncStatus.upToDate;
        _message = 'Map is up to date (Version ${_localVersion ?? 1})';
        _lastSyncTime = DateTime.now();
        notifyListeners();
        return false;
      }
    } catch (e) {
      debugPrint('[SyncService] checkForUpdates error: $e');
      _status = SyncStatus.offlineCached;
      _message = 'Could not reach server. Using cached version ${_localVersion ?? 1}';
      notifyListeners();
      return false;
    }
  }

  /// Downloads published building map, caches reference images, and updates local database.
  Future<void> downloadAndApplyPublishedMap(String buildingId) async {
    _status = SyncStatus.downloading;
    _message = 'Downloading map assets & landmarks...';
    notifyListeners();

    try {
      final remoteBuilding = await _supabase.downloadPublishedBuilding(buildingId);
      if (remoteBuilding == null) {
        _status = SyncStatus.error;
        _message = 'Failed to download published building snapshot.';
        notifyListeners();
        return;
      }

      // Download floor map images if necessary and store to local cache
      final updatedFloors = <Floor>[];
      for (final floor in remoteBuilding.floors) {
        String? localImagePath = floor.mapImagePath;
        if (floor.mapImageUrl != null && floor.mapImageUrl!.isNotEmpty) {
          try {
            localImagePath = await _cacheImageLocally(
              url: floor.mapImageUrl!,
              fileName: 'floor_${floor.id}_map.png',
            );
          } catch (e) {
            debugPrint('[SyncService] Map image cache error: $e');
          }
        }
        updatedFloors.add(floor.copyWith(mapImagePath: localImagePath));
      }

      final buildingWithLocalPaths = remoteBuilding.copyWith(floors: updatedFloors);

      // Save to local cache so offline navigation works automatically
      await _repo.saveBuilding(buildingWithLocalPaths);

      _localVersion = buildingWithLocalPaths.publishedVersion;
      _remoteVersion = buildingWithLocalPaths.publishedVersion;
      _lastSyncTime = DateTime.now();
      _status = SyncStatus.updated;
      _message = 'Map successfully updated to Version ${_localVersion!}';
      notifyListeners();

      // Reset to up-to-date after short display
      Timer(const Duration(seconds: 4), () {
        if (_status == SyncStatus.updated) {
          _status = SyncStatus.upToDate;
          notifyListeners();
        }
      });
    } catch (e) {
      debugPrint('[SyncService] downloadAndApplyPublishedMap error: $e');
      _status = SyncStatus.error;
      _message = 'Download error: $e';
      notifyListeners();
    }
  }

  Future<String?> _cacheImageLocally({
    required String url,
    required String fileName,
  }) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final cacheDir = Directory('${docs.path}/cached_maps');
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final file = File('${cacheDir.path}/$fileName');
      final res = await http.get(Uri.parse(url));
      if (res.statusCode == 200) {
        await file.writeAsBytes(res.bodyBytes);
        return file.path;
      }
    } catch (e) {
      debugPrint('[SyncService] _cacheImageLocally error: $e');
    }
    return null;
  }

  @override
  void dispose() {
    _realtimeChannel?.unsubscribe();
    super.dispose();
  }
}
