import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/nav_route.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/a_star_router.dart';
import '../../../services/slam_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/interactive_map_view.dart';
import '../../widgets/turn_by_turn_banner.dart';

/// Visitor Interface Tab: Demo Walk (Route Simulation Preview).
///
/// Strictly consumer-facing:
/// - Prominently labeled as simulation (not real camera localization)
/// - Synchronized with the visitor's selected destination and route state
/// - Clears all stale route/simulation state whenever start or destination changes
/// - Automatically switches the displayed floor map at verified staircase transitions
class VisitorDemoWalkTab extends StatefulWidget {
  final Building building;
  final String initialFloorId;
  final Destination? initialStartDestination;
  final Destination? initialTargetDestination;
  final NavRoute? initialRoute;
  final void Function(Destination? start, Destination? target, NavRoute? route)?
      onSelectionChanged;

  const VisitorDemoWalkTab({
    super.key,
    required this.building,
    required this.initialFloorId,
    this.initialStartDestination,
    this.initialTargetDestination,
    this.initialRoute,
    this.onSelectionChanged,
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
  String? _routeError;
  bool _hasCompletedWalk = false;
  double _speedMultiplier = 1.0;

  @override
  void initState() {
    super.initState();
    _activeFloorId = widget.initialFloorId;
    _slam.addListener(_onSlamUpdate);
    _syncSelectionFromWidget(notifyParent: false);
  }

  @override
  void didUpdateWidget(covariant VisitorDemoWalkTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final buildingChanged = oldWidget.building.id != widget.building.id ||
        oldWidget.building.publishedVersion != widget.building.publishedVersion;
    final targetChanged =
        oldWidget.initialTargetDestination?.id != widget.initialTargetDestination?.id;
    final startChanged =
        oldWidget.initialStartDestination?.id != widget.initialStartDestination?.id;
    final routeChanged = oldWidget.initialRoute != widget.initialRoute;

    if (buildingChanged || targetChanged || startChanged || routeChanged) {
      _syncSelectionFromWidget(notifyParent: false);
    }
  }

  @override
  void dispose() {
    _slam.removeListener(_onSlamUpdate);
    _slam.stopDemoWalk(notify: false);
    super.dispose();
  }

  List<Destination> _allDestinations() {
    final allDests = <Destination>[];
    for (final f in widget.building.floors) {
      if (f.isDraft) continue;
      allDests.addAll(f.destinations);
    }
    return allDests;
  }

  Destination? _resolveDestination(Destination? candidate, List<Destination> allDests) {
    if (candidate == null) return null;
    for (final d in allDests) {
      if (d.id == candidate.id) return d;
    }
    return null;
  }

  void _syncSelectionFromWidget({bool notifyParent = false}) {
    _slam.stopDemoWalk(notify: false);
    _hasCompletedWalk = false;
    final allDests = _allDestinations();
    if (allDests.isEmpty) {
      _startDestination = null;
      _targetDestination = null;
      _simulatedRoute = null;
      _routeError = 'No destinations available in building map.';
      return;
    }

    final resolvedStart = _resolveDestination(widget.initialStartDestination, allDests) ??
        allDests.firstWhere(
          (d) => d.category == 'entrance',
          orElse: () => allDests.first,
        );

    Destination resolvedTarget =
        _resolveDestination(widget.initialTargetDestination, allDests) ??
            allDests.firstWhere(
              (d) =>
                  d.id != resolvedStart.id &&
                  (d.category == 'laboratory' || d.category == 'classroom'),
              orElse: () => allDests.lastWhere(
                (d) => d.id != resolvedStart.id,
                orElse: () => allDests.last,
              ),
            );

    if (resolvedTarget.id == resolvedStart.id && allDests.length > 1) {
      resolvedTarget = allDests.firstWhere((d) => d.id != resolvedStart.id);
    }

    _startDestination = resolvedStart;
    _targetDestination = resolvedTarget;

    if (widget.initialRoute != null &&
        widget.initialRoute!.nodes.length >= 2 &&
        widget.initialRoute!.targetDestinationName == resolvedTarget.name &&
        widget.initialRoute!.startDestinationName == resolvedStart.name) {
      _simulatedRoute = widget.initialRoute;
      _routeError = null;
      _activeFloorId = widget.initialRoute!.startFloorId;
      final startNode = widget.initialRoute!.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: startNode.x,
          y: startNode.y,
          floorId: startNode.floorId,
          confidence: 1.0,
          timestamp: DateTime.now(),
        ),
        notify: false,
      );
    } else {
      _calculateSimulatedRoute(notifyParent: notifyParent, fromLifecycle: true);
    }
  }

  void _onSlamUpdate() {
    if (!mounted) return;
    final pose = _slam.currentPose;
    if (_slam.isSimulationActive) {
      _hasCompletedWalk = false;
      // Switch floor map ONLY when simulated movement crosses a floor transition
      if (pose != null && pose.floorId != _activeFloorId) {
        _activeFloorId = pose.floorId;
      }
    } else if (_simulatedRoute != null &&
        _slam.statusMessage.startsWith('Simulation complete')) {
      _hasCompletedWalk = true;
      if (pose != null && pose.floorId != _activeFloorId) {
        _activeFloorId = pose.floorId;
      }
    }
    setState(() {});
  }

  void _calculateSimulatedRoute({bool notifyParent = true, bool fromLifecycle = false}) {
    // Always clear previous simulation, pose, and cached route BEFORE recalculating
    _slam.clearNavigationState(notify: false);
    _simulatedRoute = null;
    _routeError = null;
    _hasCompletedWalk = false;

    void applyUiState(VoidCallback fn) {
      if (fromLifecycle) {
        fn();
      } else {
        setState(fn);
      }
    }

    if (_startDestination == null || _targetDestination == null) {
      applyUiState(() => _routeError = 'Select both start and destination.');
      return;
    }

    if (_startDestination!.id == _targetDestination!.id) {
      applyUiState(() {
        _activeFloorId = _startDestination!.floorId;
        _routeError = 'Start and destination are the same. Pick a different destination.';
      });
      if (notifyParent) {
        widget.onSelectionChanged?.call(_startDestination, _targetDestination, null);
      }
      return;
    }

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

      if (route.nodes.length < 2) {
        applyUiState(() {
          _activeFloorId = _startDestination!.floorId;
          _routeError = 'Route has no walkable segments.';
        });
        return;
      }

      final startNode = route.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: startNode.x,
          y: startNode.y,
          floorId: route.startFloorId,
          confidence: 1.0,
          timestamp: DateTime.now(),
        ),
        notify: !fromLifecycle,
      );

      applyUiState(() {
        _simulatedRoute = route;
        _routeError = null;
        // Start displaying the start floor, NEVER jump prematurely to destination floor
        _activeFloorId = route.startFloorId;
      });

      if (notifyParent) {
        widget.onSelectionChanged?.call(_startDestination, _targetDestination, route);
      }
    } catch (e) {
      applyUiState(() {
        _simulatedRoute = null;
        _activeFloorId = _startDestination!.floorId;
        _routeError = 'Cannot compute route: $e';
      });
      if (notifyParent) {
        widget.onSelectionChanged?.call(_startDestination, _targetDestination, null);
      }
    }
  }

  void _toggleSimulation() {
    if (_simulatedRoute == null) return;
    if (_slam.isSimulationActive) {
      _slam.stopDemoWalk();
    } else {
      setState(() {
        _hasCompletedWalk = false;
        _activeFloorId = _simulatedRoute!.startFloorId;
      });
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
      setState(() {
        _hasCompletedWalk = false;
        _activeFloorId = start.floorId;
      });
    } else {
      setState(() => _hasCompletedWalk = false);
    }
  }

  Floor get _currentFloor =>
      widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;

  RouteStep? get _currentSimStep {
    if (_simulatedRoute == null || _simulatedRoute!.steps.isEmpty) return null;
    if (!_slam.isSimulationActive) {
      return _hasCompletedWalk ? _simulatedRoute!.steps.last : _simulatedRoute!.steps.first;
    }
    final idx = _slam.simulationStepIndex.clamp(0, _simulatedRoute!.steps.length - 1);
    return _simulatedRoute!.steps[idx];
  }

  @override
  Widget build(BuildContext context) {
    final allDests = _allDestinations();
    final isSimActive = _slam.isSimulationActive;
    final floor = _currentFloor;
    final simStep = _currentSimStep;
    final totalSteps = _simulatedRoute?.steps.length ?? 1;
    final simProgress = (_simulatedRoute != null && totalSteps > 0)
        ? (_hasCompletedWalk && !isSimActive
            ? 1.0
            : ((_slam.simulationStepIndex + 1) / totalSteps).clamp(0.0, 1.0))
        : 0.0;

    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceDark,
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Demo Walk (Simulation)',
              style: TextStyle(color: AppColors.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(
              'Preview animated route navigation along verified paths',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Prominent Simulation Banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              color: const Color(0xFFB45309),
              child: const Row(
                children: [
                  Icon(Icons.smart_toy_rounded, color: Colors.white, size: 18),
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

            // 2. Route Configuration Bar (Start & Destination)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: AppColors.surfaceDark,
                border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'START',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                        DropdownButton<Destination>(
                          value: _resolveDestination(_startDestination, allDests),
                          isExpanded: true,
                          isDense: true,
                          underline: const SizedBox(),
                          dropdownColor: AppColors.surfaceDark,
                          items: allDests.map((d) {
                            final fLabel = widget.building.getFloorById(d.floorId)?.shortName ?? d.floorId;
                            return DropdownMenuItem(
                              value: d,
                              child: Text(
                                '${d.name} ($fLabel)',
                                style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              _slam.stopDemoWalk();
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
                    child: Icon(Icons.arrow_forward_rounded, color: AppColors.emerald, size: 16),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'DESTINATION',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 9, fontWeight: FontWeight.bold),
                        ),
                        DropdownButton<Destination>(
                          value: _resolveDestination(_targetDestination, allDests),
                          isExpanded: true,
                          isDense: true,
                          underline: const SizedBox(),
                          dropdownColor: AppColors.surfaceDark,
                          items: allDests.map((d) {
                            final fLabel = widget.building.getFloorById(d.floorId)?.shortName ?? d.floorId;
                            return DropdownMenuItem(
                              value: d,
                              child: Text(
                                '${d.name} ($fLabel)',
                                style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              _slam.stopDemoWalk();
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

            // 2b. Route error or active Turn-by-Turn summary
            if (_routeError != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.errorRed.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.errorRed),
                ),
                child: Text(
                  _routeError!,
                  style: const TextStyle(color: AppColors.textPrimary, fontSize: 12),
                ),
              )
            else if (simStep != null)
              TurnByTurnBanner(
                currentStep: simStep,
                progress: simProgress,
                activeFloorName: floor.name,
              ),

            if (_slam.isSimulationTransitioningFloors)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.warningAmber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.warningAmber),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.stairs_rounded, color: AppColors.warningAmber, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _slam.statusMessage,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // 3. 2D/3D Map with Live Moving Cursor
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

                  // Floor & Multi-floor indicator overlay
                  Positioned(
                    bottom: 12,
                    left: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceDark.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Text(
                        '${floor.name} • ${_simulatedRoute != null ? (_simulatedRoute!.crossesFloors ? "Cross-floor route" : "Same-floor route") : "No route"}',
                        style: const TextStyle(color: AppColors.textPrimary, fontSize: 11, fontWeight: FontWeight.bold),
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
                color: AppColors.surfaceDark,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: Row(
                children: [
                  ElevatedButton.icon(
                    icon: Icon(isSimActive ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20),
                    label: Text(isSimActive ? 'Pause Demo' : 'Start Demo Walk'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isSimActive ? AppColors.errorRed : AppColors.emerald,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _simulatedRoute != null ? _toggleSimulation : null,
                  ),
                  const SizedBox(width: 8),

                  IconButton(
                    icon: const Icon(Icons.replay_rounded, color: AppColors.textSecondary),
                    tooltip: 'Reset to Start',
                    onPressed: _resetSimulation,
                  ),
                  const Spacer(),

                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.bgCanvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.borderSubtle),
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
          color: isSelected ? AppColors.emerald : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : AppColors.textSecondary,
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
