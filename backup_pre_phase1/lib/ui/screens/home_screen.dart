import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../services/building_repository.dart';
import '../../services/opencv_service.dart';
import 'building_setup_screen.dart';
import 'destination_selection_screen.dart';
import 'floor_map_editor_screen.dart';

/// Screen 1: Home Dashboard for Indoor Navigation & SLAM System.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;
  final OpenCvService _openCvService = OpenCvService.instance;

  Building? _currentBuilding;
  List<Building> _allBuildings = [];
  bool _isLoading = false;
  bool _isOpenCvNative = false;

  @override
  void initState() {
    super.initState();
    final fallback = _repo.currentBuilding ?? _repo.createFallbackBuilding();
    _currentBuilding = fallback;
    _allBuildings = [fallback];
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      final buildings = await _repo.loadAllBuildings();
      final isOpenCv = await _openCvService.isOpenCvAvailable();

      if (mounted) {
        setState(() {
          _allBuildings = buildings;
          _currentBuilding = buildings.isNotEmpty ? buildings.first : _currentBuilding;
          _isOpenCvNative = isOpenCv;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _switchBuilding(Building building) async {
    setState(() {
      _currentBuilding = building;
    });
  }

  void _showCreateBuildingDialog() {
    final nameCtrl = TextEditingController(text: 'Science & Arts Block');
    final codeCtrl = TextEditingController(text: 'SAB-02');
    final descCtrl = TextEditingController(text: 'Academic facility with lecture rooms and labs.');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create New Building Profile'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Building Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(labelText: 'Building Code'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(labelText: 'Description (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              final newBld = await _repo.createBuilding(
                name: nameCtrl.text.trim(),
                code: codeCtrl.text.trim(),
                description: descCtrl.text.trim(),
              );
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadData();
              if (mounted) {
                setState(() {
                  _currentBuilding = newBld;
                });
              }
            },
            child: const Text('Create Building'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading || _currentBuilding == null) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text(
                'Loading Indoor Navigation System...',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    final building = _currentBuilding!;
    final totalLandmarks = building.floors.fold<int>(
      0,
      (sum, f) => sum + f.landmarks.length,
    );
    final totalRooms = building.floors.fold<int>(
      0,
      (sum, f) => sum + f.rooms.length,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Indoor Navigation & SLAM'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_business_rounded),
            tooltip: 'Create New Building',
            onPressed: _showCreateBuildingDialog,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. System Status & CV Engine Card
            _buildSystemStatusCard(),
            const SizedBox(height: 16),

            // 2. Selected Building Overview
            _buildBuildingOverviewCard(building, totalRooms, totalLandmarks),
            const SizedBox(height: 20),

            // 3. Primary Navigation Action Card
            _buildNavigationCard(building),
            const SizedBox(height: 16),

            // 4. Building Setup & Mapping Action Cards
            _buildMappingActionCards(building),
            const SizedBox(height: 24),

            // 5. Saved Buildings List
            _buildSavedBuildingsSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildSystemStatusCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _isOpenCvNative
                      ? const Color(0xFF10B981)
                      : const Color(0xFF38BDF8),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _isOpenCvNative
                    ? 'OpenCV 4.5.3 Native Acceleration Active'
                    : 'OpenCV Computer Vision Engine Active',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Demo Mode Available',
                  style: TextStyle(color: Colors.white70, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Visual SLAM localization operates strictly via camera frames and ORB feature descriptors, independent of GPS, LiDAR, or motion sensors.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildBuildingOverviewCard(
      Building building, int totalRooms, int totalLandmarks) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        building.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Code: ${building.code} • Scale: ${building.scalePixelsPerMeter.toInt()} px/m',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_allBuildings.length > 1)
                  PopupMenuButton<Building>(
                    icon: const Icon(Icons.swap_horiz_rounded,
                        color: Color(0xFF1E3A8A)),
                    tooltip: 'Switch Building',
                    onSelected: _switchBuilding,
                    itemBuilder: (context) {
                      return _allBuildings.map((b) {
                        return PopupMenuItem(
                          value: b,
                          child: Text('${b.name} (${b.code})'),
                        );
                      }).toList();
                    },
                  ),
              ],
            ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildCountStat(
                    '${building.floors.length}', 'Floors', Icons.layers_rounded),
                _buildCountStat('$totalRooms', 'Rooms/Labs',
                    Icons.meeting_room_rounded),
                _buildCountStat('$totalLandmarks', 'Landmarks',
                    Icons.camera_alt_rounded),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountStat(String count, String label, IconData icon) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: const Color(0xFF1E3A8A)),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(count,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 15)),
            Text(label,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
          ],
        ),
      ],
    );
  }

  Widget _buildNavigationCard(Building building) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E3A8A), Color(0xFF1E40AF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x331E3A8A),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.explore_rounded,
                    color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Live Camera Navigation',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      'Point phone camera, match landmarks, and follow routes',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF1E3A8A),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => DestinationSelectionScreen(
                          building: building,
                          currentFloorId: building.floors.first.id,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.navigation_rounded),
                  label: const Text('Start Navigation'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white70),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  // Direct navigation to 2D building map viewer
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => FloorMapEditorScreen(
                        building: building,
                        initialFloorId: building.floors.first.id,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.map_rounded),
                label: const Text('View Building Map'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMappingActionCards(Building building) {
    return Row(
      children: [
        // Building Setup & Landmarks Card
        Expanded(
          child: Card(
            elevation: 2,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) =>
                        BuildingSetupScreen(building: building),
                  ),
                );
                _loadData();
              },
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.add_a_photo_rounded,
                          color: Color(0xFF10B981), size: 22),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Visual Landmarks',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Capture & extract OpenCV features',
                      style:
                          TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),

        // 2D Map Editor Card
        Expanded(
          child: Card(
            elevation: 2,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => FloorMapEditorScreen(
                      building: building,
                      initialFloorId: building.floors.first.id,
                    ),
                  ),
                );
                _loadData();
              },
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.edit_road_rounded,
                          color: Color(0xFF6366F1), size: 22),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Edit Floor Map',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Add rooms, walls & stairs',
                      style:
                          TextStyle(color: Color(0xFF64748B), fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSavedBuildingsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Saved Buildings',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1E293B),
              ),
            ),
            TextButton.icon(
              onPressed: _showCreateBuildingDialog,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Building'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _allBuildings.length,
          itemBuilder: (context, index) {
            final bld = _allBuildings[index];
            final isCurrent = bld.id == _currentBuilding?.id;

            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: isCurrent ? const Color(0xFF1E3A8A) : Colors.transparent,
                  width: 1.5,
                ),
              ),
              elevation: 1,
              child: ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: isCurrent
                        ? const Color(0xFF1E3A8A).withValues(alpha: 0.1)
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.apartment_rounded,
                    color: isCurrent
                        ? const Color(0xFF1E3A8A)
                        : Colors.grey.shade600,
                  ),
                ),
                title: Text(
                  bld.name,
                  style: TextStyle(
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Code: ${bld.code} • ${bld.floors.length} floors',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: isCurrent
                    ? const Chip(
                        label: Text('Active', style: TextStyle(fontSize: 11)),
                        backgroundColor: Color(0xFFE0F2FE),
                      )
                    : TextButton(
                        onPressed: () => _switchBuilding(bld),
                        child: const Text('Select'),
                      ),
              ),
            );
          },
        ),
      ],
    );
  }
}
