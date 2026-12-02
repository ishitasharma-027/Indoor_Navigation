import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/nav_route.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/a_star_router.dart';
import '../../../services/slam_service.dart';
import '../../widgets/interactive_map_view.dart';

/// Visitor Interface Tab: Demo Walk (Route Simulation Preview).
///
/// Strictly consumer-facing:
/// - Prominently labeled as simulation (not real camera localization)
/// - Allows visitors to pick a destination and preview the walking route
/// - Visualizes the animated user cursor along the corridor network
/// - Play, Pause, Reset, and Speed controls
class VisitorDemoWalkTab extends StatefulWidget {
  final Building building;
  final String initialFloorId;

  const VisitorDemoWalkTab({
    super.key,
    required this.building,
    required this.initialFloorId,
  });

  @override
  State<VisitorDemoWalkTab> createState() => _VisitorDemoWalkTabState();
}

class _VisitorDemoWalkTabState extends State<VisitorDemoWalkTab> {
  final SlamService _slam = SlamService.instance;

  late String _activeFloorId;
  Destination? _startDestination;
  Destination? _targetDestination;
  NavRoute? _simulatedRoute;
  double _speedMultiplier = 1.0;

  @override
  void initState() {
    super.initState();
    _activeFloorId = widget.initialFloorId;
    _slam.addListener(_onSlamUpdate);
    _initDefaultRoute();
  }

  @override
  void dispose() {
    _slam.removeListener(_onSlamUpdate);
    _slam.stopDemoWalk();
    super.dispose();
  }

  void _onSlamUpdate() {
    if (!mounted) return;
    final pose = _slam.currentPose;
    if (pose != null && pose.floorId != _activeFloorId) {
      _activeFloorId = pose.floorId;
    }
    setState(() {});
  }

  void _initDefaultRoute() {
    final allDests = <Destination>[];
    for (final f in widget.building.floors) {
      allDests.addAll(f.destinations);
    }
    if (allDests.isEmpty) return;

    _startDestination = allDests.firstWhere(
      (d) => d.category == 'entrance',
      orElse: () => allDests.first,
    );
    _targetDestination = allDests.firstWhere(
      (d) => d.category == 'laboratory' || d.category == 'classroom',
      orElse: () => allDests.last,
    );

    _calculateSimulatedRoute();
  }

  void _calculateSimulatedRoute() {
    if (_startDestination == null || _targetDestination == null) return;
    if (_startDestination!.id == _targetDestination!.id) return;

    try {
      final graph = NavGraph.fromBuilding(widget.building);
      final route = AStarRouter.findRoute(
        graph: graph,
        building: widget.building,
        startNodeId: _startDestination!.nodeId,
        targetNodeId: _targetDestination!.nodeId,
        startName: _startDestination!.name,
        destName: _targetDestination!.name,
      );

      setState(() {
        _simulatedRoute = route;
        _activeFloorId = route.startFloorId;
      });
    } catch (_) {}
  }

  void _toggleSimulation() {
    if (_simulatedRoute == null) return;
    if (_slam.isSimulationActive) {
      _slam.stopDemoWalk();
    } else {
      _slam.startDemoWalk(_simulatedRoute!, speedMultiplier: _speedMultiplier);
    }
  }

  void _resetSimulation() {
    _slam.stopDemoWalk();
    if (_simulatedRoute != null && _simulatedRoute!.nodes.isNotEmpty) {
      final start = _simulatedRoute!.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: start.x,
          y: start.y,
          floorId: start.floorId,
          confidence: 1.0,
          timestamp: DateTime.now(),
        ),
      );
      setState(() => _activeFloorId = start.floorId);
    }
  }

  Floor get _currentFloor =>
      widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;

  @override
  Widget build(BuildContext context) {
    final allDests = <Destination>[];
    for (final f in widget.building.floors) {
      allDests.addAll(f.destinations);
    }

    final isSimActive = _slam.isSimulationActive;
    final floor = _currentFloor;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10172A),
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Demo Walk (Simulation)', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            Text('Preview animated route navigation along walkable paths', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Prominent Simulation Warning Banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: const Color(0xFFD97706),
              child: const Row(
                children: [
                  Icon(Icons.smart_toy_rounded, color: Colors.white, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'SIMULATION MODE: Simulated route movement. This is a path preview, not real camera localization.',
                      style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),

            // 2. Route Configuration Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFF131D33),
              child: Row(
                children: [
                  // Start selector
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('START', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.bold)),
                        DropdownButton<Destination>(
                          value: _startDestination,
                          isExpanded: true,
                          isDense: true,
                          underline: const SizedBox(),
                          dropdownColor: const Color(0xFF131D33),
                          items: allDests.map((d) {
                            return DropdownMenuItem(
                              value: d,
                              child: Text(d.name, style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                          onChanged: isSimActive
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setState(() => _startDestination = val);
                                    _calculateSimulatedRoute();
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward_rounded, color: Color(0xFF64748B), size: 16),
                  ),
                  // Destination selector
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('DESTINATION', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 9, fontWeight: FontWeight.bold)),
                        DropdownButton<Destination>(
                          value: _targetDestination,
                          isExpanded: true,
                          isDense: true,
                          underline: const SizedBox(),
                          dropdownColor: const Color(0xFF131D33),
                          items: allDests.map((d) {
                            return DropdownMenuItem(
                              value: d,
                              child: Text(d.name, style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                          onChanged: isSimActive
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setState(() => _targetDestination = val);
                                    _calculateSimulatedRoute();
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 3. 2D Map with Live Moving Cursor
            Expanded(
              child: Stack(
                children: [
                  InteractiveMapView(
                    floor: floor,
                    route: _simulatedRoute,
                    userPose: _slam.currentPose,
                    startDestination: _startDestination,
                    targetDestination: _targetDestination,
                    showLandmarks: true,
                  ),

                  // Floor indicator overlay
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF334155)),
                      ),
                      child: Text(
                        '${floor.name} • ${_simulatedRoute != null ? "${_simulatedRoute!.totalDistanceMeters.toStringAsFixed(1)}m total" : ""}',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 4. Playback Controls Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF10172A),
                border: Border(top: BorderSide(color: Color(0xFF1E293B))),
              ),
              child: Row(
                children: [
                  // Play / Pause Simulation
                  ElevatedButton.icon(
                    icon: Icon(isSimActive ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20),
                    label: Text(isSimActive ? 'Pause Demo' : 'Start Demo Walk'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isSimActive ? const Color(0xFFDC2626) : const Color(0xFFD97706),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _simulatedRoute != null ? _toggleSimulation : null,
                  ),
                  const SizedBox(width: 8),

                  // Reset Button
                  IconButton(
                    icon: const Icon(Icons.replay_rounded, color: Colors.white70),
                    tooltip: 'Reset to Start',
                    onPressed: _resetSimulation,
                  ),
                  const Spacer(),

                  // Speed Multiplier toggle (1x / 2x)
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        _buildSpeedBtn(1.0, '1x'),
                        _buildSpeedBtn(2.0, '2x'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeedBtn(double speed, String label) {
    final isSelected = _speedMultiplier == speed;
    return InkWell(
      onTap: () {
        setState(() => _speedMultiplier = speed);
        if (_slam.isSimulationActive && _simulatedRoute != null) {
          _slam.startDemoWalk(_simulatedRoute!, speedMultiplier: speed);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
