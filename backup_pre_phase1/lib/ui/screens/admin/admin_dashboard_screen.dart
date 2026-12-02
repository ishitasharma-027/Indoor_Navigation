import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/building_repository.dart';
import '../../../services/supabase_service.dart';
import '../../../services/sync_service.dart';
import '../building_setup_screen.dart';
import '../floor_map_editor_screen.dart';
import 'destination_manager_screen.dart';
import 'floor_map_upload_screen.dart';
import 'landmark_manager_screen.dart';
import 'opencv_diagnostics_screen.dart';
import 'publish_screen.dart';
import 'route_manager_screen.dart';

/// Screen 1A: Primary Admin / Developer Dashboard.
///
/// Provides complete administration for floors, maps, landmarks, destinations,
/// walkable corridors, multi-floor transitions, OpenCV diagnostics, and version publishing.
class AdminDashboardScreen extends StatefulWidget {
  final bool isLocalSandbox;

  const AdminDashboardScreen({super.key, this.isLocalSandbox = false});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;
  final SupabaseService _supabase = SupabaseService.instance;
  final SyncService _sync = SyncService.instance;

  Building? _building;
  List<Building> _allBuildings = [];
  bool _isLoading = true;
  String? _activeFloorId;

  @override
  void initState() {
    super.initState();
    final fallback = _repo.createFallbackBuilding();
    _building = fallback;
    _allBuildings = [fallback];
    _activeFloorId = fallback.floors.isNotEmpty ? fallback.floors.first.id : 'floor_g';
    _isLoading = false;
    _loadData();
    _sync.addListener(_onSyncUpdated);
  }

  @override
  void dispose() {
    _sync.removeListener(_onSyncUpdated);
    super.dispose();
  }

  void _onSyncUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _loadData() async {
    try {
      final list = await _repo.loadAllBuildings();
      final current = list.isNotEmpty ? list.first : (_building ?? _repo.createFallbackBuilding());
      if (mounted) {
        setState(() {
          _building = current;
          _allBuildings = list;
          _activeFloorId = current.floors.isNotEmpty ? current.floors.first.id : 'floor_g';
          _isLoading = false;
        });
      }

      await _sync.initForBuilding(current.id);
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _switchBuilding(Building b) async {
    setState(() {
      _building = b;
      _activeFloorId = b.floors.isNotEmpty ? b.floors.first.id : null;
    });
    await _sync.initForBuilding(b.id);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading || _building == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F172A),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF3B82F6)),
        ),
      );
    }

    final bld = _building!;
    final floorsCount = bld.floors.length;
    final totalLandmarks = bld.floors.fold<int>(0, (acc, f) => acc + f.landmarks.length);
    final totalDestinations = bld.floors.fold<int>(0, (acc, f) => acc + f.destinations.length);

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        title: const Text('Admin Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          // Switch to Visitor Mode
          TextButton.icon(
            icon: const Icon(Icons.person_pin_circle_rounded, color: Color(0xFF38BDF8), size: 18),
            label: const Text('Visitor View', style: TextStyle(color: Color(0xFF38BDF8))),
            onPressed: () => Navigator.pop(context),
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: Colors.white70),
            tooltip: 'Sign Out Admin',
            onPressed: () async {
              await _supabase.signOut();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Building Overview & Version Synchronization Card
              Card(
                color: const Color(0xFF1E293B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      bld.name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF2563EB),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'v${bld.publishedVersion}',
                                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${bld.code} • $floorsCount Floors • $totalDestinations POIs • $totalLandmarks Landmarks',
                                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          // Building Switcher
                          PopupMenuButton<Building>(
                            icon: const Icon(Icons.swap_horiz_rounded, color: Color(0xFF38BDF8)),
                            tooltip: 'Switch Building',
                            onSelected: _switchBuilding,
                            itemBuilder: (ctx) => _allBuildings.map((b) {
                              return PopupMenuItem(
                                value: b,
                                child: Text(b.name),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Sync status pill
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.sync_rounded, color: Color(0xFF34D399), size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _sync.message,
                                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                              ),
                            ),
                            if (widget.isLocalSandbox)
                              const Text(
                                'Local Sandbox',
                                style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // 2. Admin Management Modules Section
              const Text(
                'BUILDING & MAP MANAGEMENT',
                style: TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 10),

              // Module Cards Grid
              _buildAdminModuleTile(
                icon: Icons.layers_rounded,
                iconColor: const Color(0xFF3B82F6),
                title: 'Building & Floor Setup',
                subtitle: 'Configure building metadata, add floors, levels, and metric scale',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => BuildingSetupScreen(building: bld)),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.image_rounded,
                iconColor: const Color(0xFF10B981),
                title: '2D Floor Map Upload & Replacement',
                subtitle: 'Upload blueprint image, replace floor plans, calibrate metric coordinates',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FloorMapUploadScreen(
                        building: bld,
                        floorId: _activeFloorId ?? bld.floors.first.id,
                      ),
                    ),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.center_focus_strong_rounded,
                iconColor: const Color(0xFFF59E0B),
                title: 'Landmarks & OpenCV Reference Images',
                subtitle: 'Add, edit, move, delete visual landmarks, view keypoints & ORB features',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LandmarkManagerScreen(
                        building: bld,
                        floorId: _activeFloorId ?? bld.floors.first.id,
                      ),
                    ),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.place_rounded,
                iconColor: const Color(0xFFEC4899),
                title: 'Destinations & POI Manager',
                subtitle: 'Rooms, offices, labs, auditoriums, entrances, lifts, and stairwells',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DestinationManagerScreen(
                        building: bld,
                        floorId: _activeFloorId ?? bld.floors.first.id,
                      ),
                    ),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.alt_route_rounded,
                iconColor: const Color(0xFF8B5CF6),
                title: 'Walkable Corridors & Multi-Floor Transitions',
                subtitle: 'Corridor waypoints, edges, multi-floor transitions, and connectivity validation',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => RouteManagerScreen(building: bld)),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.edit_road_rounded,
                iconColor: const Color(0xFF06B6D4),
                title: 'Interactive 2D Map & Corridor Editor',
                subtitle: 'Graphically place walls, doors, corridor waypoints, and draw walkable paths',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FloorMapEditorScreen(
                        building: bld,
                        initialFloorId: _activeFloorId ?? bld.floors.first.id,
                      ),
                    ),
                  );
                  _loadData();
                },
              ),
              const SizedBox(height: 20),

              // 3. Testing & Publishing Section
              const Text(
                'DIAGNOSTICS & PUBLISHING',
                style: TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.biotech_rounded,
                iconColor: const Color(0xFFEAB308),
                title: 'OpenCV Landmark Matching Diagnostics',
                subtitle: 'Test camera against registered landmarks, inspect Lowe\'s ratio test and SLAM status',
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => OpenCvDiagnosticsScreen(
                        building: bld,
                        floorId: _activeFloorId ?? bld.floors.first.id,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),

              _buildAdminModuleTile(
                icon: Icons.publish_rounded,
                iconColor: const Color(0xFF22C55E),
                title: 'Save Drafts & Publish Map Version',
                subtitle: 'Increment published version, push atomic snapshot, and trigger Realtime updates',
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => PublishScreen(building: bld)),
                  );
                  _loadData();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdminModuleTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      color: const Color(0xFF1E293B),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: iconColor.withValues(alpha: 0.18),
                child: Icon(icon, color: iconColor, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF475569)),
            ],
          ),
        ),
      ),
    );
  }
}
