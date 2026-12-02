import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../services/building_repository.dart';
import '../widgets/interactive_map_view.dart';

enum EditorMode {
  inspect,
  addRoom,
  addCorridorNode,
  connectNodes,
  addWall,
  addDoor,
  addStairsLift,
}

/// Screen 5: Interactive 2D floor map viewer and graphical editor.
///
/// Enables adding rooms, corridors, architectural walls, doors, staircases, and lifts.
class FloorMapEditorScreen extends StatefulWidget {
  final Building building;
  final String initialFloorId;

  const FloorMapEditorScreen({
    super.key,
    required this.building,
    required this.initialFloorId,
  });

  @override
  State<FloorMapEditorScreen> createState() => _FloorMapEditorScreenState();
}

class _FloorMapEditorScreenState extends State<FloorMapEditorScreen> {
  final BuildingRepository _repo = BuildingRepository.instance;

  late Building _building;
  late String _activeFloorId;
  EditorMode _mode = EditorMode.inspect;

  // Multi-step creation states
  Offset? _firstPoint;
  String? _firstSelectedNodeId;
  bool _hasUnsavedChanges = false;

  @override
  void initState() {
    super.initState();
    _building = widget.building;
    _activeFloorId = widget.initialFloorId;
  }

  Floor get _currentFloor {
    return _building.getFloorById(_activeFloorId) ?? _building.floors.first;
  }

  void _onCoordinateTapped(Offset coord) {
    switch (_mode) {
      case EditorMode.inspect:
        break;

      case EditorMode.addRoom:
        if (_firstPoint == null) {
          setState(() => _firstPoint = coord);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('First corner placed. Now tap the opposite corner.'),
              duration: Duration(seconds: 2),
            ),
          );
        } else {
          final p1 = _firstPoint!;
          final p2 = coord;
          _firstPoint = null;
          _showAddRoomDialog(p1, p2);
        }
        break;

      case EditorMode.addCorridorNode:
        _addCorridorNode(coord);
        break;

      case EditorMode.connectNodes:
        _handleNodeConnectTap(coord);
        break;

      case EditorMode.addWall:
        if (_firstPoint == null) {
          setState(() => _firstPoint = coord);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Wall start point set. Tap the wall end point.'),
              duration: Duration(seconds: 2),
            ),
          );
        } else {
          final p1 = _firstPoint!;
          final p2 = coord;
          _firstPoint = null;
          _addWall(p1, p2);
        }
        break;

      case EditorMode.addDoor:
        _showAddDoorDialog(coord);
        break;

      case EditorMode.addStairsLift:
        _showAddStairsLiftDialog(coord);
        break;
    }
  }

  void _addCorridorNode(Offset pos) {
    final floor = _currentFloor;
    final nodeId = 'node_${floor.id}_${DateTime.now().millisecondsSinceEpoch % 10000}';
    final newNode = RawNavNode(
      id: nodeId,
      x: pos.dx,
      y: pos.dy,
      floorId: floor.id,
      name: 'Corridor Point',
      type: 'corridor',
    );

    final updatedNodes = List<RawNavNode>.from(floor.nodes)..add(newNode);
    final updatedFloor = floor.copyWith(nodes: updatedNodes);
    _updateFloorState(updatedFloor);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Corridor waypoint placed at (${pos.dx.toInt()}, ${pos.dy.toInt()})'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _handleNodeConnectTap(Offset coord) {
    final floor = _currentFloor;
    // Find closest node within 20 pixels
    RawNavNode? closest;
    double minD = 24.0;
    for (final node in floor.nodes) {
      final d = (Offset(node.x, node.y) - coord).distance;
      if (d < minD) {
        minD = d;
        closest = node;
      }
    }

    if (closest == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tap closer to a corridor waypoint node.')),
      );
      return;
    }

    if (_firstSelectedNodeId == null) {
      setState(() => _firstSelectedNodeId = closest!.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Node "${closest.name}" selected. Now tap the second node to connect.'),
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      final fromId = _firstSelectedNodeId!;
      final toId = closest.id;
      _firstSelectedNodeId = null;

      if (fromId == toId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cannot connect a node to itself.')),
        );
        return;
      }

      final newEdge = RawNavEdge(from: fromId, to: toId, walkable: true);
      final updatedEdges = List<RawNavEdge>.from(floor.edges)..add(newEdge);
      final updatedFloor = floor.copyWith(edges: updatedEdges);
      _updateFloorState(updatedFloor);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Walkable corridor path connected between nodes!'),
          backgroundColor: Color(0xFF10B981),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _addWall(Offset p1, Offset p2) {
    final floor = _currentFloor;
    final wall = WallSegment(x1: p1.dx, y1: p1.dy, x2: p2.dx, y2: p2.dy);
    final updatedWalls = List<WallSegment>.from(floor.walls)..add(wall);
    final updatedFloor = floor.copyWith(walls: updatedWalls);
    _updateFloorState(updatedFloor);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Architectural wall added.'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  void _showAddRoomDialog(Offset p1, Offset p2) {
    final left = math.min(p1.dx, p2.dx);
    final top = math.min(p1.dy, p2.dy);
    final width = (p1.dx - p2.dx).abs();
    final height = (p1.dy - p2.dy).abs();

    if (width < 20 || height < 20) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Room dimensions too small. Try again.')),
      );
      return;
    }

    final nameCtrl = TextEditingController(text: 'Room ${(DateTime.now().millisecondsSinceEpoch % 1000)}');
    final codeCtrl = TextEditingController(text: 'RM-${(DateTime.now().millisecondsSinceEpoch % 1000)}');
    String category = 'classroom';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add Room to Floor Map'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Room Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(labelText: 'Room Code'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'classroom', child: Text('Classroom')),
                    DropdownMenuItem(value: 'laboratory', child: Text('Laboratory')),
                    DropdownMenuItem(value: 'library', child: Text('Library')),
                    DropdownMenuItem(value: 'office', child: Text('Office')),
                    DropdownMenuItem(value: 'auditorium', child: Text('Auditorium')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => category = val);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final floor = _currentFloor;
                final roomId = 'room_${floor.id}_${DateTime.now().millisecondsSinceEpoch % 10000}';
                final doorX = left + width / 2;
                final doorY = top + height;

                final newRoom = Room(
                  id: roomId,
                  name: nameCtrl.text.trim(),
                  code: codeCtrl.text.trim(),
                  category: category,
                  x: left,
                  y: top,
                  width: width,
                  height: height,
                  doorX: doorX,
                  doorY: doorY,
                  color: const Color(0xFFE0F2FE),
                );

                // Add destination for this room
                final dest = Destination(
                  id: 'dest_$roomId',
                  name: newRoom.name,
                  category: category,
                  floorId: floor.id,
                  nodeId: 'node_$roomId',
                  x: doorX,
                  y: doorY,
                  description: newRoom.code,
                );

                // Add walkable nav node inside room and at door
                final insideNode = RawNavNode(
                  id: 'node_$roomId',
                  x: left + width / 2,
                  y: top + height / 2,
                  floorId: floor.id,
                  name: newRoom.name,
                  type: 'room',
                );

                final doorNode = RawNavNode(
                  id: 'door_$roomId',
                  x: doorX,
                  y: doorY,
                  floorId: floor.id,
                  name: '${newRoom.name} Door',
                  type: 'door',
                );

                final edge = RawNavEdge(
                  from: insideNode.id,
                  to: doorNode.id,
                  walkable: true,
                );

                final updatedRooms = List<Room>.from(floor.rooms)..add(newRoom);
                final updatedDestinations = List<Destination>.from(floor.destinations)..add(dest);
                final updatedNodes = List<RawNavNode>.from(floor.nodes)..addAll([insideNode, doorNode]);
                final updatedEdges = List<RawNavEdge>.from(floor.edges)..add(edge);

                final updatedFloor = floor.copyWith(
                  rooms: updatedRooms,
                  destinations: updatedDestinations,
                  nodes: updatedNodes,
                  edges: updatedEdges,
                );

                _updateFloorState(updatedFloor);
                Navigator.pop(ctx);
              },
              child: const Text('Add Room'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddDoorDialog(Offset pos) {
    final floor = _currentFloor;
    final nameCtrl = TextEditingController(text: 'Door ${(DateTime.now().millisecondsSinceEpoch % 1000)}');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Door / Entrance Point'),
        content: TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(labelText: 'Entrance Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final id = 'door_${floor.id}_${DateTime.now().millisecondsSinceEpoch % 10000}';
              final node = RawNavNode(
                id: id,
                x: pos.dx,
                y: pos.dy,
                floorId: floor.id,
                name: nameCtrl.text.trim(),
                type: 'door',
              );
              final dest = Destination(
                id: 'dest_$id',
                name: nameCtrl.text.trim(),
                category: 'entrance',
                floorId: floor.id,
                nodeId: id,
                x: pos.dx,
                y: pos.dy,
                description: 'Door entrance',
              );

              final updatedNodes = List<RawNavNode>.from(floor.nodes)..add(node);
              final updatedDests = List<Destination>.from(floor.destinations)..add(dest);
              final updatedFloor = floor.copyWith(nodes: updatedNodes, destinations: updatedDests);
              _updateFloorState(updatedFloor);
              Navigator.pop(ctx);
            },
            child: const Text('Add Door'),
          ),
        ],
      ),
    );
  }

  void _showAddStairsLiftDialog(Offset pos) {
    final floor = _currentFloor;
    String type = 'staircase';
    final nameCtrl = TextEditingController(text: 'Staircase Connection');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDState) => AlertDialog(
          title: const Text('Add Vertical Transition Point'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Transition Type'),
                items: const [
                  DropdownMenuItem(value: 'staircase', child: Text('Staircase')),
                  DropdownMenuItem(value: 'lift', child: Text('Elevator / Lift')),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setDState(() {
                      type = val;
                      nameCtrl.text = type == 'staircase' ? 'Staircase Connection' : 'Elevator / Lift Lobby';
                    });
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                final id = '${type}_${floor.id}_${DateTime.now().millisecondsSinceEpoch % 10000}';
                final node = RawNavNode(
                  id: id,
                  x: pos.dx,
                  y: pos.dy,
                  floorId: floor.id,
                  name: nameCtrl.text.trim(),
                  type: type,
                );
                final dest = Destination(
                  id: 'dest_$id',
                  name: nameCtrl.text.trim(),
                  category: type,
                  floorId: floor.id,
                  nodeId: id,
                  x: pos.dx,
                  y: pos.dy,
                  description: 'Vertical connection',
                );

                final updatedNodes = List<RawNavNode>.from(floor.nodes)..add(node);
                final updatedDests = List<Destination>.from(floor.destinations)..add(dest);
                final updatedFloor = floor.copyWith(nodes: updatedNodes, destinations: updatedDests);
                _updateFloorState(updatedFloor);
                Navigator.pop(ctx);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  void _updateFloorState(Floor updatedFloor) {
    final updatedFloors = _building.floors.map((f) {
      return f.id == updatedFloor.id ? updatedFloor : f;
    }).toList();

    setState(() {
      _building = _building.copyWith(floors: updatedFloors);
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _saveChanges() async {
    await _repo.saveBuilding(_building);
    setState(() => _hasUnsavedChanges = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Floor map changes saved successfully!'),
          backgroundColor: Color(0xFF10B981),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final floor = _currentFloor;

    return Scaffold(
      appBar: AppBar(
        title: const Text('2D Floor Map Editor'),
        actions: [
          if (_hasUnsavedChanges)
            IconButton(
              icon: const Icon(Icons.save_rounded, color: Colors.white),
              tooltip: 'Save Map Changes',
              onPressed: _saveChanges,
            ),
        ],
      ),
      body: Column(
        children: [
          // 1. Floor Selector & Mode Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: const Color(0xFF0F172A),
            child: Row(
              children: [
                DropdownButton<String>(
                  value: _activeFloorId,
                  dropdownColor: const Color(0xFF1E293B),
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
                        _firstPoint = null;
                        _firstSelectedNodeId = null;
                      });
                    }
                  },
                ),
                const Spacer(),
                if (_hasUnsavedChanges)
                  const Chip(
                    label: Text('Unsaved Edits', style: TextStyle(color: Colors.white, fontSize: 11)),
                    backgroundColor: Colors.amber,
                  ),
              ],
            ),
          ),

          // 2. Editor Mode Selection Buttons
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                _buildModeChip(EditorMode.inspect, 'Inspect', Icons.visibility_rounded),
                _buildModeChip(EditorMode.addRoom, 'Add Room', Icons.crop_square_rounded),
                _buildModeChip(EditorMode.addCorridorNode, 'Add Node', Icons.scatter_plot_rounded),
                _buildModeChip(EditorMode.connectNodes, 'Connect Path', Icons.timeline_rounded),
                _buildModeChip(EditorMode.addWall, 'Add Wall', Icons.border_all_rounded),
                _buildModeChip(EditorMode.addDoor, 'Add Door', Icons.meeting_room_rounded),
                _buildModeChip(EditorMode.addStairsLift, 'Add Stairs/Lift', Icons.stairs_rounded),
              ],
            ),
          ),

          // 3. Instruction Status Bar
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            color: const Color(0xFFF1F5F9),
            child: Text(
              _getModeInstructions(),
              style: const TextStyle(fontSize: 12, color: Color(0xFF334155), fontWeight: FontWeight.w500),
            ),
          ),

          // 4. Interactive Map Viewer
          Expanded(
            child: InteractiveMapView(
              floor: floor,
              showCorridorNetwork: true,
              onTapCoordinate: _onCoordinateTapped,
              onRoomTap: (room) {
                if (_mode == EditorMode.inspect) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Room: ${room.name} (${room.code}) - Category: ${room.category}'),
                      duration: const Duration(seconds: 2),
                    ),
                  );
                }
              },
              onLandmarkTap: (lm) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Landmark: ${lm.name} (${lm.keypointCount} OpenCV keypoints)'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeChip(EditorMode mode, String label, IconData icon) {
    final isSelected = _mode == mode;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FilterChip(
        selected: isSelected,
        avatar: Icon(icon, size: 16, color: isSelected ? Colors.white : const Color(0xFF1E3A8A)),
        label: Text(label),
        selectedColor: const Color(0xFF1E3A8A),
        labelStyle: TextStyle(
          color: isSelected ? Colors.white : const Color(0xFF1E293B),
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          fontSize: 12,
        ),
        onSelected: (val) {
          setState(() {
            _mode = mode;
            _firstPoint = null;
            _firstSelectedNodeId = null;
          });
        },
      ),
    );
  }

  String _getModeInstructions() {
    switch (_mode) {
      case EditorMode.inspect:
        return 'Inspect Mode: Tap any room or visual landmark to inspect details.';
      case EditorMode.addRoom:
        return _firstPoint == null
            ? 'Add Room: Tap on map for first corner of rectangular room.'
            : 'Add Room: First corner set! Now tap opposite corner.';
      case EditorMode.addCorridorNode:
        return 'Add Node: Tap on the corridor floor to place a walkable waypoint.';
      case EditorMode.connectNodes:
        return _firstSelectedNodeId == null
            ? 'Connect Path: Tap the starting corridor waypoint node.'
            : 'Connect Path: Now tap the destination corridor waypoint node.';
      case EditorMode.addWall:
        return _firstPoint == null
            ? 'Add Wall: Tap start position of the architectural wall.'
            : 'Add Wall: Now tap the end position of the wall.';
      case EditorMode.addDoor:
        return 'Add Door: Tap on room edge or entrance to place a door point.';
      case EditorMode.addStairsLift:
        return 'Add Stairs/Lift: Tap where staircase or elevator connects.';
    }
  }
}
