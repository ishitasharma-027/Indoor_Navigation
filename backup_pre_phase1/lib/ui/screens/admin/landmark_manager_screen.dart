import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/building_repository.dart';
import '../landmark_capture_screen.dart';

/// Screen for managing visual landmarks on the floor map (add, edit, move, delete).
class LandmarkManagerScreen extends StatefulWidget {
  final Building building;
  final String floorId;

  const LandmarkManagerScreen({
    super.key,
    required this.building,
    required this.floorId,
  });

  @override
  State<LandmarkManagerScreen> createState() => _LandmarkManagerScreenState();
}

class _LandmarkManagerScreenState extends State<LandmarkManagerScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;
  late Building _building;
  late String _activeFloorId;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _activeFloorId = widget.floorId;
  }

  Floor get _currentFloor =>
      _building.getFloorById(_activeFloorId) ?? _building.floors.first;

  Future<void> _deleteLandmark(VisualLandmark lm) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Landmark'),
        content: Text('Are you sure you want to delete visual landmark "${lm.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final updatedLandmarks = _currentFloor.landmarks.where((l) => l.id != lm.id).toList();
      final updatedFloor = _currentFloor.copyWith(landmarks: updatedLandmarks, isDraft: true);
      final updatedFloors = _building.floors.map((f) => f.id == updatedFloor.id ? updatedFloor : f).toList();
      final updatedBuilding = _building.copyWith(floors: updatedFloors, isDraft: true);

      await _repo.saveBuilding(updatedBuilding);
      setState(() => _building = updatedBuilding);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Landmark "${lm.name}" deleted.')),
        );
      }
    }
  }

  void _showEditLandmarkDialog(VisualLandmark lm) {
    final nameCtrl = TextEditingController(text: lm.name);
    final xCtrl = TextEditingController(text: lm.x.toStringAsFixed(1));
    final yCtrl = TextEditingController(text: lm.y.toStringAsFixed(1));
    final angleCtrl = TextEditingController(text: lm.facingAngleDeg.toStringAsFixed(0));
    String category = lm.category;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Edit Visual Landmark'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Landmark Name'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: xCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'X (px)'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: yCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Y (px)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: angleCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Facing Angle (degrees)'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'door', child: Text('Door Plate / Frame')),
                    DropdownMenuItem(value: 'signboard', child: Text('Directory / Signboard')),
                    DropdownMenuItem(value: 'entrance', child: Text('Entrance Arch')),
                    DropdownMenuItem(value: 'staircase', child: Text('Staircase Sign')),
                    DropdownMenuItem(value: 'lift', child: Text('Elevator Button Panel')),
                    DropdownMenuItem(value: 'general', child: Text('General Facility')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => category = val);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final newName = nameCtrl.text.trim();
                final newX = double.tryParse(xCtrl.text) ?? lm.x;
                final newY = double.tryParse(yCtrl.text) ?? lm.y;
                final newAngle = double.tryParse(angleCtrl.text) ?? lm.facingAngleDeg;

                final updatedLm = lm.copyWith(
                  name: newName,
                  x: newX,
                  y: newY,
                  facingAngleDeg: newAngle,
                  category: category,
                  isDraft: true,
                );

                final updatedLandmarks =
                    _currentFloor.landmarks.map((l) => l.id == lm.id ? updatedLm : l).toList();
                final updatedFloor = _currentFloor.copyWith(landmarks: updatedLandmarks, isDraft: true);
                final updatedFloors =
                    _building.floors.map((f) => f.id == updatedFloor.id ? updatedFloor : f).toList();
                final updatedBuilding = _building.copyWith(floors: updatedFloors, isDraft: true);

                await _repo.saveBuilding(updatedBuilding);
                if (!mounted) return;
                setState(() => _building = updatedBuilding);

                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final landmarks = _currentFloor.landmarks;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('Visual Landmarks Manager'),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.add_a_photo_rounded),
            tooltip: 'Capture New Landmark via Camera',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => LandmarkCaptureScreen(
                    building: _building,
                    floorId: _activeFloorId,
                  ),
                ),
              );
              final fresh = await _repo.loadBuilding(buildingId: _building.id);
              setState(() => _building = fresh);
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Floor filter bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: const Color(0xFF1E293B),
            child: Row(
              children: [
                DropdownButton<String>(
                  value: _activeFloorId,
                  dropdownColor: const Color(0xFF0F172A),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  underline: const SizedBox(),
                  items: _building.floors.map((f) {
                    return DropdownMenuItem(
                      value: f.id,
                      child: Text('${f.name} (${f.landmarks.length} landmarks)'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _activeFloorId = val);
                  },
                ),
                const Spacer(),
                Text(
                  '${landmarks.length} registered',
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
              ],
            ),
          ),

          // Landmarks List
          Expanded(
            child: landmarks.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.photo_camera_back_rounded, size: 64, color: Color(0xFF475569)),
                        const SizedBox(height: 12),
                        const Text(
                          'No visual landmarks on this floor yet.',
                          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Capture reference images of doors or signs using OpenCV.',
                          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.camera_alt_rounded),
                          label: const Text('Capture First Landmark'),
                          onPressed: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => LandmarkCaptureScreen(
                                  building: _building,
                                  floorId: _activeFloorId,
                                ),
                              ),
                            );
                            final fresh = await _repo.loadBuilding(buildingId: _building.id);
                            setState(() => _building = fresh);
                          },
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: landmarks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (ctx, index) {
                      final lm = landmarks[index];
                      return Card(
                        color: const Color(0xFF1E293B),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: const Color(0xFF3B82F6).withValues(alpha: 0.2),
                            child: const Icon(Icons.camera_rounded, color: Color(0xFF60A5FA)),
                          ),
                          title: Text(
                            lm.name,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Coordinates: (${lm.x.toInt()}, ${lm.y.toInt()}) • Category: ${lm.category}\n'
                            'ORB Keypoints: ${lm.keypointCount} • Angle: ${lm.facingAngleDeg.toInt()}°',
                            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                          ),
                          isThreeLine: true,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_rounded, color: Color(0xFF38BDF8), size: 20),
                                onPressed: () => _showEditLandmarkDialog(lm),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 20),
                                onPressed: () => _deleteLandmark(lm),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.camera_alt_rounded),
        label: const Text('Capture Landmark'),
        backgroundColor: const Color(0xFF2563EB),
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => LandmarkCaptureScreen(
                building: _building,
                floorId: _activeFloorId,
              ),
            ),
          );
          final fresh = await _repo.loadBuilding(buildingId: _building.id);
          setState(() => _building = fresh);
        },
      ),
    );
  }
}
