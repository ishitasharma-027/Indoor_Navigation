import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../services/building_repository.dart';
import 'floor_map_editor_screen.dart';
import 'landmark_capture_screen.dart';

/// Screen 2: Building setup, multi-floor management, and visual landmark preparation.
class BuildingSetupScreen extends StatefulWidget {
  final Building building;

  const BuildingSetupScreen({
    super.key,
    required this.building,
  });

  @override
  State<BuildingSetupScreen> createState() => _BuildingSetupScreenState();
}

class _BuildingSetupScreenState extends State<BuildingSetupScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;

  late Building _building;
  late String _activeFloorId;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _activeFloorId = _building.floors.first.id;
  }

  Floor get _activeFloor {
    return _building.getFloorById(_activeFloorId) ?? _building.floors.first;
  }

  Future<void> _refreshBuilding() async {
    final updated = await _repo.loadBuilding(buildingId: _building.id);
    if (mounted) {
      setState(() {
        _building = updated;
      });
    }
  }

  void _showAddFloorDialog() {
    final nameCtrl = TextEditingController(text: 'Second Floor');
    final shortNameCtrl = TextEditingController(text: 'Level 2');
    final levelCtrl = TextEditingController(text: '${_building.floors.length}');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add New Floor'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Floor Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: shortNameCtrl,
              decoration: const InputDecoration(labelText: 'Short Name (e.g. Level 2)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: levelCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Floor Level Number'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final newLevel = int.tryParse(levelCtrl.text) ?? _building.floors.length;
              final newFloorId = 'floor_${DateTime.now().millisecondsSinceEpoch % 10000}';
              final newFloor = Floor(
                id: newFloorId,
                name: nameCtrl.text.trim(),
                shortName: shortNameCtrl.text.trim(),
                level: newLevel,
                width: 700.0,
                height: 500.0,
                rooms: const [],
                walls: const [
                  WallSegment(x1: 50, y1: 50, x2: 650, y2: 50),
                  WallSegment(x1: 650, y1: 50, x2: 650, y2: 450),
                  WallSegment(x1: 650, y1: 450, x2: 50, y2: 450),
                  WallSegment(x1: 50, y1: 450, x2: 50, y2: 50),
                ],
                destinations: const [],
                nodes: [
                  RawNavNode(id: 'node_${newFloorId}_start', x: 350, y: 350, floorId: newFloorId, name: 'Landing', type: 'corridor'),
                ],
                edges: const [],
                landmarks: const [],
              );

              await _repo.addFloorToBuilding(_building.id, newFloor);
              await _refreshBuilding();
              if (mounted) setState(() => _activeFloorId = newFloorId);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add Floor'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteLandmark(VisualLandmark landmark) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Landmark'),
        content: Text('Remove "${landmark.name}" from the visual landmark database?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await _repo.deleteLandmark(_building.id, _activeFloor.id, landmark.id);
      await _refreshBuilding();
    }
  }

  @override
  Widget build(BuildContext context) {
    final floor = _activeFloor;

    return Scaffold(
      appBar: AppBar(
        title: Text('${_building.name} Setup'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_note_rounded),
            tooltip: 'Open 2D Map Editor',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => FloorMapEditorScreen(
                    building: _building,
                    initialFloorId: _activeFloorId,
                  ),
                ),
              );
              _refreshBuilding();
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Building Header Info Card
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E3A8A).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.apartment_rounded, color: Color(0xFF1E3A8A), size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _building.name,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              Text(
                                'Code: ${_building.code} • ${_building.floors.length} Floors',
                                style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_building.description.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        _building.description,
                        style: const TextStyle(color: Color(0xFF475569), fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // 2. Floor Selector Row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Building Floors',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                ),
                TextButton.icon(
                  onPressed: _showAddFloorDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Floor'),
                ),
              ],
            ),
            const SizedBox(height: 8),

            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _building.floors.map((f) {
                  final isSelected = f.id == _activeFloorId;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f.name),
                      selected: isSelected,
                      selectedColor: const Color(0xFF1E3A8A),
                      labelStyle: TextStyle(
                        color: isSelected ? Colors.white : const Color(0xFF1E293B),
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _activeFloorId = f.id);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 20),

            // 3. Active Floor Stats Grid
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              color: const Color(0xFFF8FAFC),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildStatItem('Rooms', '${floor.rooms.length}', Icons.meeting_room_outlined),
                    _buildStatItem('Waypoints', '${floor.nodes.length}', Icons.scatter_plot_outlined),
                    _buildStatItem('Corridors', '${floor.edges.length}', Icons.timeline_outlined),
                    _buildStatItem('Landmarks', '${floor.landmarks.length}', Icons.camera_alt_outlined),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Edit Floor Map Action Button
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1E3A8A),
                  side: const BorderSide(color: Color(0xFF1E3A8A), width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => FloorMapEditorScreen(
                        building: _building,
                        initialFloorId: _activeFloorId,
                      ),
                    ),
                  );
                  _refreshBuilding();
                },
                icon: const Icon(Icons.map_rounded),
                label: Text('Edit 2D Map for ${floor.name}'),
              ),
            ),
            const SizedBox(height: 24),

            // 4. Visual Landmarks Database
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Visual Landmark Database',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                    ),
                    Text(
                      '${floor.landmarks.length} landmarks for ${floor.shortName}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () async {
                    final added = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (context) => LandmarkCaptureScreen(
                          building: _building,
                          floorId: _activeFloorId,
                        ),
                      ),
                    );
                    if (added == true) _refreshBuilding();
                  },
                  icon: const Icon(Icons.add_a_photo_rounded, size: 18),
                  label: const Text('Capture Landmark'),
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (floor.landmarks.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.camera_alt_outlined, size: 48, color: Colors.blueGrey),
                    const SizedBox(height: 12),
                    const Text(
                      'No Visual Landmarks Prepared',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Capture photos of doors, signboards, or corridors to enable camera localization.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    ),
                  ],
                ),
              )
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: floor.landmarks.length,
                itemBuilder: (context, index) {
                  final lm = floor.landmarks[index];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 1,
                    child: ListTile(
                      leading: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0F2FE),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.remove_red_eye_rounded, color: Color(0xFF0284C7)),
                      ),
                      title: Text(
                        lm.name,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        'Category: ${lm.category.toUpperCase()} • ${lm.keypointCount} OpenCV keypoints\nPosition: (${lm.x.toInt()}, ${lm.y.toInt()}) • Facing: ${lm.facingAngleDeg.toInt()}°',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                        tooltip: 'Delete Landmark',
                        onPressed: () => _deleteLandmark(lm),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatItem(String label, String value, IconData icon) {
    return Column(
      children: [
        Icon(icon, size: 20, color: const Color(0xFF1E3A8A)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        Text(label, style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
      ],
    );
  }
}
