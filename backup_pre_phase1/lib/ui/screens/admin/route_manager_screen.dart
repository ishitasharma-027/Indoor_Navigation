import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../services/a_star_router.dart';
import '../../../services/building_repository.dart';
import '../floor_map_editor_screen.dart';

/// Screen for managing walkable paths, corridor networks, inter-floor connections, and validating graph connectivity.
class RouteManagerScreen extends StatefulWidget {
  final Building building;

  const RouteManagerScreen({super.key, required this.building});

  @override
  State<RouteManagerScreen> createState() => _RouteManagerScreenState();
}

class _RouteManagerScreenState extends State<RouteManagerScreen> with SingleTickerProviderStateMixin {
  final BuildingRepository _repo = BuildingRepository.instance;
  late TabController _tabController;
  late Building _building;

  // Connectivity validation results
  bool _isValidating = false;
  List<String> _validationIssues = [];
  bool _hasValidated = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _building = widget.building;
    _runConnectivityValidation();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _runConnectivityValidation() {
    setState(() {
      _isValidating = true;
      _validationIssues = [];
    });

    final issues = <String>[];
    final graph = NavGraph.fromBuilding(_building);

    // 1. Check for disconnected / orphaned corridor nodes
    for (final floor in _building.floors) {
      if (floor.nodes.isEmpty) {
        issues.add('Floor "${floor.name}" has no corridor waypoint nodes.');
      }
      for (final node in floor.nodes) {
        final edges = graph.getEdgesFrom(node.id);
        if (edges.isEmpty) {
          issues.add('Node "${node.name.isNotEmpty ? node.name : node.id}" on ${floor.name} is isolated (0 edges).');
        }
      }
    }

    // 2. Check for destinations pointing to non-existent nodes
    for (final floor in _building.floors) {
      for (final dest in floor.destinations) {
        final hasNode = floor.nodes.any((n) => n.id == dest.nodeId);
        if (!hasNode) {
          issues.add('Destination "${dest.name}" references missing corridor node "${dest.nodeId}".');
        }
      }
    }

    // 3. Check inter-floor connection validity
    if (_building.floors.length > 1 && _building.interFloorConnections.isEmpty) {
      issues.add('Building has multiple floors but no inter-floor connections (stairs/lifts).');
    }

    for (final conn in _building.interFloorConnections) {
      final fromFloor = _building.getFloorById(conn.fromFloorId);
      final toFloor = _building.getFloorById(conn.toFloorId);
      if (fromFloor == null || toFloor == null) {
        issues.add('Inter-floor connection "${conn.name}" points to invalid floor IDs.');
      }
    }

    // 4. Test route finding between all pairs of destinations
    final allDests = <Destination>[];
    for (final f in _building.floors) {
      allDests.addAll(f.destinations);
    }

    if (allDests.length >= 2) {
      for (int i = 0; i < allDests.length; i++) {
        for (int j = i + 1; j < allDests.length; j++) {
          final d1 = allDests[i];
          final d2 = allDests[j];
          try {
            AStarRouter.findRoute(
              graph: graph,
              building: _building,
              startNodeId: d1.nodeId,
              targetNodeId: d2.nodeId,
              startName: d1.name,
              destName: d2.name,
            );
          } catch (_) {
            issues.add('Unreachable path between "${d1.name}" and "${d2.name}".');
          }
        }
      }
    }

    setState(() {
      _isValidating = false;
      _validationIssues = issues;
      _hasValidated = true;
    });
  }

  void _showAddInterFloorConnectionDialog([InterFloorConnection? existing]) {
    final nameCtrl = TextEditingController(text: existing?.name ?? 'Stairwell Connection');
    String type = existing?.type ?? 'staircase';
    String fromFloorId = existing?.fromFloorId ?? _building.floors.first.id;
    String toFloorId = existing?.toFloorId ?? (_building.floors.length > 1 ? _building.floors[1].id : _building.floors.first.id);
    final instructionCtrl = TextEditingController(text: existing?.instruction ?? 'Take the stairs to next floor');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Multi-Floor Transition' : 'Edit Multi-Floor Transition'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Connection Name'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: const [
                    DropdownMenuItem(value: 'staircase', child: Text('Staircase (Stairs)')),
                    DropdownMenuItem(value: 'lift', child: Text('Elevator (Lift)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setDialogState(() => type = val);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: fromFloorId,
                  decoration: const InputDecoration(labelText: 'From Floor'),
                  items: _building.floors.map((f) {
                    return DropdownMenuItem(value: f.id, child: Text(f.name));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => fromFloorId = val);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: toFloorId,
                  decoration: const InputDecoration(labelText: 'To Floor'),
                  items: _building.floors.map((f) {
                    return DropdownMenuItem(value: f.id, child: Text(f.name));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => toFloorId = val);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: instructionCtrl,
                  decoration: const InputDecoration(labelText: 'Turn-by-turn Instruction'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final fromFloor = _building.getFloorById(fromFloorId);
                final toFloor = _building.getFloorById(toFloorId);
                final fromNode = fromFloor?.nodes.firstWhere((n) => n.type == type, orElse: () => fromFloor.nodes.first);
                final toNode = toFloor?.nodes.firstWhere((n) => n.type == type, orElse: () => toFloor.nodes.first);

                final id = existing?.id ?? 'conn_${type}_${DateTime.now().millisecondsSinceEpoch % 10000}';
                final newConn = InterFloorConnection(
                  id: id,
                  name: nameCtrl.text.trim(),
                  type: type,
                  fromFloorId: fromFloorId,
                  toFloorId: toFloorId,
                  fromNodeId: fromNode?.id ?? 'node_start',
                  toNodeId: toNode?.id ?? 'node_end',
                  bidirectional: true,
                  travelCost: type == 'lift' ? 8.0 : 12.0,
                  instruction: instructionCtrl.text.trim(),
                );

                final updatedConns = List<InterFloorConnection>.from(_building.interFloorConnections);
                if (existing != null) {
                  final idx = updatedConns.indexWhere((c) => c.id == existing.id);
                  if (idx >= 0) updatedConns[idx] = newConn;
                } else {
                  updatedConns.add(newConn);
                }

                final updatedBuilding = _building.copyWith(
                  interFloorConnections: updatedConns,
                  isDraft: true,
                );

                await _repo.saveBuilding(updatedBuilding);
                if (!mounted) return;
                setState(() => _building = updatedBuilding);
                _runConnectivityValidation();

                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save Transition'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('Walkable Paths & Multi-Floor Routes'),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF3B82F6),
          labelColor: Colors.white,
          unselectedLabelColor: const Color(0xFF94A3B8),
          tabs: const [
            Tab(text: 'Connectivity Validation', icon: Icon(Icons.check_circle_outline_rounded)),
            Tab(text: 'Multi-Floor Transitions', icon: Icon(Icons.stairs_rounded)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_road_rounded),
            tooltip: 'Open Graphical Map & Corridor Editor',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => FloorMapEditorScreen(
                    building: _building,
                    initialFloorId: _building.floors.first.id,
                  ),
                ),
              );
              final fresh = await _repo.loadBuilding(buildingId: _building.id);
              setState(() => _building = fresh);
              _runConnectivityValidation();
            },
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // 1. Connectivity Validation Tab
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Status Card
                Card(
                  color: _validationIssues.isEmpty ? const Color(0xFF064E3B) : const Color(0xFF7F1D1D),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        Icon(
                          _validationIssues.isEmpty ? Icons.verified_rounded : Icons.warning_amber_rounded,
                          color: _validationIssues.isEmpty ? const Color(0xFF34D399) : const Color(0xFFF87171),
                          size: 36,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _validationIssues.isEmpty
                                    ? 'Map Connectivity Validated!'
                                    : '${_validationIssues.length} Connectivity Issues Found',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _validationIssues.isEmpty
                                    ? 'All destinations and stairs are reachable without disconnected nodes.'
                                    : 'Some locations cannot be reached or contain disconnected waypoints.',
                                style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                Row(
                  children: [
                    ElevatedButton.icon(
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Re-validate Connectivity'),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                      onPressed: _runConnectivityValidation,
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.map_rounded),
                      label: const Text('Visual Map Editor'),
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF38BDF8)),
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FloorMapEditorScreen(
                              building: _building,
                              initialFloorId: _building.floors.first.id,
                            ),
                          ),
                        );
                        final fresh = await _repo.loadBuilding(buildingId: _building.id);
                        setState(() => _building = fresh);
                        _runConnectivityValidation();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                Expanded(
                  child: _isValidating
                      ? const Center(child: CircularProgressIndicator())
                      : _validationIssues.isEmpty
                          ? Center(
                              child: Text(
                                _hasValidated
                                    ? 'No routing errors found. Ready for visitor navigation!'
                                    : 'Tap "Run Diagnostic Validation" to check map graph.',
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _validationIssues.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 8),
                              itemBuilder: (ctx, i) {
                                return Card(
                                  color: const Color(0xFF1E293B),
                                  child: ListTile(
                                    leading: const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent),
                                    title: Text(
                                      _validationIssues[i],
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),

          // 2. Multi-Floor Transitions Tab
          ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: _building.interFloorConnections.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (ctx, idx) {
              final conn = _building.interFloorConnections[idx];
              final isLift = conn.type == 'lift';
              return Card(
                color: const Color(0xFF1E293B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: isLift ? Colors.purple.withValues(alpha: 0.2) : Colors.amber.withValues(alpha: 0.2),
                    child: Icon(isLift ? Icons.elevator_rounded : Icons.stairs_rounded, color: Colors.white),
                  ),
                  title: Text(conn.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${conn.fromFloorId} ➔ ${conn.toFloorId}\nInstruction: ${conn.instruction}',
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_rounded, color: Color(0xFF38BDF8)),
                    onPressed: () => _showAddInterFloorConnectionDialog(conn),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_road_rounded),
        label: const Text('Add Floor Transition'),
        backgroundColor: const Color(0xFF3B82F6),
        onPressed: () => _showAddInterFloorConnectionDialog(),
      ),
    );
  }
}
