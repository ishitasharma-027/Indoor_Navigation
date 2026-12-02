import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../models/building.dart';

/// Centralized Service for Supabase Authentication, Database, and Storage.
class SupabaseService {
  static SupabaseService? _instance;
  static SupabaseService get instance => _instance ??= SupabaseService._();

  SupabaseService._();

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  bool get isConfigured => SupabaseConfig.isConfigured;

  SupabaseClient? get client => _isInitialized ? Supabase.instance.client : null;

  User? get currentUser => client?.auth.currentUser;
  bool get isAuthenticated => currentUser != null;

  /// Initializes Supabase if credentials are provided.
  Future<void> init() async {
    if (_isInitialized) return;
    if (!SupabaseConfig.isConfigured) {
      debugPrint('[SupabaseService] Running in Offline / Local Mode. SupabaseConfig has placeholder credentials.');
      return;
    }

    try {
      await Supabase.initialize(
        url: SupabaseConfig.supabaseUrl,
        publishableKey: SupabaseConfig.supabaseAnonKey,
      );
      _isInitialized = true;
      debugPrint('[SupabaseService] Initialized successfully.');
    } catch (e) {
      debugPrint('[SupabaseService] Initialization notice: $e');
      _isInitialized = false;
    }
  }

  /// Admin authentication via email and password.
  Future<AuthResponse?> signInAdmin(String email, String password) async {
    if (!_isInitialized || client == null) {
      throw Exception('Supabase is not configured with valid backend credentials.');
    }
    try {
      final response = await client!.auth.signInWithPassword(
        email: email,
        password: password,
      );
      return response;
    } catch (e) {
      debugPrint('[SupabaseService] Admin sign in error: $e');
      rethrow;
    }
  }

  /// Sign out current admin.
  Future<void> signOut() async {
    if (_isInitialized && client != null) {
      await client!.auth.signOut();
    }
  }

  /// Checks if current session has admin privileges.
  Future<bool> checkIsAdmin() async {
    if (!_isInitialized || client == null || currentUser == null) return false;
    try {
      // Check user metadata first
      final metaRole = currentUser!.userMetadata?['role'];
      if (metaRole == 'admin') return true;

      // Check admin_profiles table
      final res = await client!
          .from('admin_profiles')
          .select('role')
          .eq('user_id', currentUser!.id)
          .maybeSingle();

      return res != null && res['role'] == 'admin';
    } catch (e) {
      debugPrint('[SupabaseService] checkIsAdmin error: $e');
      return false;
    }
  }

  /// Uploads floor-map 2D image to Supabase Storage bucket 'floor_maps'.
  Future<String?> uploadFloorMapImage({
    required String floorId,
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (!_isInitialized || client == null) return null;
    try {
      final path = '$floorId/$fileName';
      await client!.storage.from('floor_maps').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      final publicUrl = client!.storage.from('floor_maps').getPublicUrl(path);
      return publicUrl;
    } catch (e) {
      debugPrint('[SupabaseService] uploadFloorMapImage error: $e');
      rethrow;
    }
  }

  /// Uploads landmark reference picture to Supabase Storage bucket 'landmark_images'.
  Future<String?> uploadLandmarkImage({
    required String landmarkId,
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (!_isInitialized || client == null) return null;
    try {
      final path = '$landmarkId/$fileName';
      await client!.storage.from('landmark_images').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      final publicUrl = client!.storage.from('landmark_images').getPublicUrl(path);
      return publicUrl;
    } catch (e) {
      debugPrint('[SupabaseService] uploadLandmarkImage error: $e');
      rethrow;
    }
  }

  /// Fetches the latest published map version number for a building.
  Future<int?> getLatestPublishedVersion(String buildingId) async {
    if (!_isInitialized || client == null) return null;
    try {
      final res = await client!
          .from('published_map_versions')
          .select('version')
          .eq('building_id', buildingId)
          .order('version', ascending: false)
          .limit(1)
          .maybeSingle();

      if (res != null) {
        return (res['version'] as num?)?.toInt();
      }
      return null;
    } catch (e) {
      debugPrint('[SupabaseService] getLatestPublishedVersion error: $e');
      return null;
    }
  }

  /// Fetches the complete published map snapshot for visitors.
  Future<Building?> downloadPublishedBuilding(String buildingId) async {
    if (!_isInitialized || client == null) return null;
    try {
      final res = await client!
          .from('published_map_versions')
          .select('*')
          .eq('building_id', buildingId)
          .order('version', ascending: false)
          .limit(1)
          .maybeSingle();

      if (res != null && res['snapshot_json'] != null) {
        final snapshot = res['snapshot_json'] as Map<String, dynamic>;
        final building = Building.fromJson(snapshot);
        return building;
      }
      return null;
    } catch (e) {
      debugPrint('[SupabaseService] downloadPublishedBuilding error: $e');
      return null;
    }
  }

  /// Saves building updates as draft in the database.
  Future<void> saveDraftBuilding(Building building) async {
    if (!_isInitialized || client == null) return;
    try {
      // Upsert building record
      await client!.from('buildings').upsert({
        'id': building.id,
        'name': building.name,
        'code': building.code,
        'description': building.description,
        'scale_pixels_per_meter': building.scalePixelsPerMeter,
        'updated_at': DateTime.now().toIso8601String(),
      });

      // Upsert floors
      for (final floor in building.floors) {
        await client!.from('floors').upsert({
          'id': floor.id,
          'building_id': building.id,
          'name': floor.name,
          'short_name': floor.shortName,
          'level': floor.level,
          'width': floor.width,
          'height': floor.height,
          'map_image_url': floor.mapImageUrl,
          'rooms_json': floor.rooms.map((r) => r.toJson()).toList(),
          'walls_json': floor.walls.map((w) => w.toJson()).toList(),
          'is_draft': true,
          'updated_at': DateTime.now().toIso8601String(),
        });

        // Upsert destinations
        for (final dest in floor.destinations) {
          await client!.from('destinations').upsert({
            'id': dest.id,
            'building_id': building.id,
            'floor_id': floor.id,
            'name': dest.name,
            'category': dest.category,
            'node_id': dest.nodeId,
            'x': dest.x,
            'y': dest.y,
            'description': dest.description,
            'is_draft': true,
            'updated_at': DateTime.now().toIso8601String(),
          });
        }

        // Upsert landmarks
        for (final lm in floor.landmarks) {
          await client!.from('landmarks').upsert({
            'id': lm.id,
            'building_id': building.id,
            'floor_id': floor.id,
            'name': lm.name,
            'category': lm.category,
            'x': lm.x,
            'y': lm.y,
            'facing_angle_deg': lm.facingAngleDeg,
            'image_url': lm.imageUrl,
            'descriptor_base64': lm.descriptorBase64,
            'descriptor_rows': lm.descriptorRows,
            'descriptor_cols': lm.descriptorCols,
            'keypoint_count': lm.keypointCount,
            'keypoints_json': lm.keypoints.map((k) => k.toJson()).toList(),
            'associated_node_id': lm.associatedNodeId,
            'is_draft': true,
            'updated_at': DateTime.now().toIso8601String(),
          });
        }

        // Upsert corridor nodes
        for (final node in floor.nodes) {
          await client!.from('nav_nodes').upsert({
            'id': node.id,
            'building_id': building.id,
            'floor_id': floor.id,
            'name': node.name,
            'type': node.type,
            'x': node.x,
            'y': node.y,
            'is_draft': true,
          });
        }

        // Upsert corridor edges
        for (final edge in floor.edges) {
          final edgeId = 'edge_${edge.from}_${edge.to}';
          await client!.from('nav_edges').upsert({
            'id': edgeId,
            'floor_id': floor.id,
            'from_node_id': edge.from,
            'to_node_id': edge.to,
            'walkable': edge.walkable,
            'is_draft': true,
          });
        }
      }

      // Upsert inter-floor connections
      for (final conn in building.interFloorConnections) {
        await client!.from('inter_floor_connections').upsert({
          'id': conn.id,
          'building_id': building.id,
          'name': conn.name,
          'type': conn.type,
          'from_floor_id': conn.fromFloorId,
          'to_floor_id': conn.toFloorId,
          'from_node_id': conn.fromNodeId,
          'to_node_id': conn.toNodeId,
          'bidirectional': conn.bidirectional,
          'travel_cost': conn.travelCost,
          'instruction': conn.instruction,
          'is_draft': true,
        });
      }

      debugPrint('[SupabaseService] Saved draft building ${building.id}');
    } catch (e) {
      debugPrint('[SupabaseService] saveDraftBuilding error: $e');
      rethrow;
    }
  }

  /// Publishes updated building configuration, incrementing published version.
  Future<int> publishBuilding({
    required Building building,
    String changeSummary = 'Published floor map updates',
  }) async {
    if (!_isInitialized || client == null) {
      throw Exception('Supabase is not connected.');
    }

    try {
      final currentVer = await getLatestPublishedVersion(building.id) ?? 0;
      final newVersion = currentVer + 1;
      final publishedAt = DateTime.now();

      final publishedBuilding = building.copyWith(
        publishedVersion: newVersion,
        publishedAt: publishedAt,
        isDraft: false,
      );

      // 1. Insert snapshot into published_map_versions
      await client!.from('published_map_versions').insert({
        'building_id': building.id,
        'version': newVersion,
        'snapshot_json': publishedBuilding.toJson(),
        'change_summary': changeSummary,
        'published_by': currentUser?.id,
        'published_at': publishedAt.toIso8601String(),
      });

      // 2. Update building table published_version
      await client!.from('buildings').update({
        'published_version': newVersion,
        'published_at': publishedAt.toIso8601String(),
      }).eq('id', building.id);

      debugPrint('[SupabaseService] Published building ${building.id} version $newVersion');
      return newVersion;
    } catch (e) {
      debugPrint('[SupabaseService] publishBuilding error: $e');
      rethrow;
    }
  }
}
