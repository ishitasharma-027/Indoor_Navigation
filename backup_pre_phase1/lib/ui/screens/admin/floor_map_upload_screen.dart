import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/building_repository.dart';
import '../../widgets/interactive_map_view.dart';

/// Screen for uploading, replacing, and previewing 2D floor maps with metric scale calibration.
class FloorMapUploadScreen extends StatefulWidget {
  final Building building;
  final String floorId;

  const FloorMapUploadScreen({
    super.key,
    required this.building,
    required this.floorId,
  });

  @override
  State<FloorMapUploadScreen> createState() => _FloorMapUploadScreenState();
}

class _FloorMapUploadScreenState extends State<FloorMapUploadScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;

  late Building _building;
  late String _activeFloorId;
  final TextEditingController _widthCtrl = TextEditingController();
  final TextEditingController _heightCtrl = TextEditingController();
  final TextEditingController _scaleCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();

  bool _isSaving = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _activeFloorId = widget.floorId;
    _loadFloorForm();
  }

  Floor get _currentFloor =>
      _building.getFloorById(_activeFloorId) ?? _building.floors.first;

  void _loadFloorForm() {
    final floor = _currentFloor;
    _widthCtrl.text = floor.width.toStringAsFixed(0);
    _heightCtrl.text = floor.height.toStringAsFixed(0);
    _scaleCtrl.text = _building.scalePixelsPerMeter.toStringAsFixed(1);
    _urlCtrl.text = floor.mapImageUrl ?? floor.mapImagePath ?? '';
  }

  @override
  void dispose() {
    _widthCtrl.dispose();
    _heightCtrl.dispose();
    _scaleCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyMapImage(String imageSource) async {
    setState(() {
      _isSaving = true;
      _statusMessage = 'Applying floor map image...';
    });

    try {
      final isUrl = imageSource.startsWith('http://') || imageSource.startsWith('https://');
      final updatedFloor = _currentFloor.copyWith(
        mapImageUrl: isUrl ? imageSource : null,
        mapImagePath: !isUrl ? imageSource : null,
        isDraft: true,
      );

      final updatedFloors = _building.floors.map((f) {
        return f.id == updatedFloor.id ? updatedFloor : f;
      }).toList();

      final updatedBuilding = _building.copyWith(
        floors: updatedFloors,
        isDraft: true,
      );

      await _repo.saveBuilding(updatedBuilding);

      setState(() {
        _building = updatedBuilding;
        _isSaving = false;
        _statusMessage = '2D floor map image successfully set!';
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Floor map image updated successfully!')),
        );
      }
    } catch (e) {
      setState(() {
        _isSaving = false;
        _statusMessage = 'Error updating floor map: $e';
      });
    }
  }

  void _showSampleFloorBlueprintsDialog() {
    final sampleMaps = [
      {
        'title': 'Modern Campus Floorplan (Sample 1)',
        'url': 'https://images.unsplash.com/photo-1574958269340-fa927503f3dd?w=1000&q=80',
      },
      {
        'title': 'Architectural CAD Blueprint (Sample 2)',
        'url': 'https://images.unsplash.com/photo-1503387762-592deb58ef4e?w=1000&q=80',
      },
      {
        'title': 'Clear Vector Grid Map (Procedural)',
        'url': '',
      },
    ];

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select Sample Architectural Map',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ...sampleMaps.map((sample) {
              return ListTile(
                leading: const Icon(Icons.map_rounded, color: Color(0xFF2563EB)),
                title: Text(sample['title']!),
                subtitle: Text(sample['url']!.isEmpty ? 'Reset to default vector blueprint' : sample['url']!),
                onTap: () {
                  Navigator.pop(ctx);
                  _urlCtrl.text = sample['url']!;
                  _applyMapImage(sample['url']!);
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final floor = _currentFloor;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('2D Floor Map Image Manager'),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
      ),
      body: Column(
        children: [
          // Floor switcher & settings panel
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                      child: Text('${f.name} (${f.shortName})'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _activeFloorId = val;
                        _loadFloorForm();
                      });
                    }
                  },
                ),
                const Spacer(),
                ElevatedButton.icon(
                  icon: const Icon(Icons.collections_rounded, size: 16),
                  label: const Text('Sample Blueprints'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3B82F6),
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  onPressed: _showSampleFloorBlueprintsDialog,
                ),
              ],
            ),
          ),

          if (_statusMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: const Color(0xFF0F766E).withValues(alpha: 0.3),
              width: double.infinity,
              child: Text(
                _statusMessage!,
                style: const TextStyle(color: Color(0xFF5EEAD4), fontSize: 12),
              ),
            ),

          // Map Image URL / File path input
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: const Color(0xFF1E293B).withValues(alpha: 0.8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Enter 2D floor-map image URL or local storage path',
                      hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isSaving ? null : () => _applyMapImage(_urlCtrl.text.trim()),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                  child: const Text('Apply Map', style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),

          // Live Interactive Map Preview
          Expanded(
            child: Stack(
              children: [
                InteractiveMapView(
                  floor: floor,
                  showCorridorNetwork: true,
                  showLandmarks: true,
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Dimensions: ${floor.width.toInt()} x ${floor.height.toInt()} px '
                      '(${_building.scalePixelsPerMeter} px/m)',
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
