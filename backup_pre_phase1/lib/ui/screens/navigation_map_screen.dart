import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/nav_route.dart';
import '../../models/robot_state.dart';
import '../../services/navigation_simulator.dart';
import '../../services/robotics_api_client.dart';
import '../widgets/interactive_map_view.dart';
import '../widgets/navigation_dock.dart';
import '../widgets/turn_by_turn_banner.dart';
import 'completion_dialog.dart';
import 'destination_selection_screen.dart';

/// Screen 4: Interactive 2D Indoor Navigation & SLAM Map.
class NavigationMapScreen extends StatefulWidget {
  final Building building;
  final String initialFloorId;
  final NavRoute? initialRoute;
  final Destination? startDestination;
  final Destination? targetDestination;

  const NavigationMapScreen({
    super.key,
    required this.building,
    required this.initialFloorId,
    this.initialRoute,
    this.startDestination,
    this.targetDestination,
  });

  @override
  State<NavigationMapScreen> createState() => _NavigationMapScreenState();
}

class _NavigationMapScreenState extends State<NavigationMapScreen> {
  late final NavigationSimulator _simulator;
  final RoboticsApiClient _roboticsClient = RoboticsApiClient.instance;

  late String _activeFloorId;
  NavRoute? _currentRoute;
  Destination? _startDestination;
  Destination? _targetDestination;
  bool _showLidarOverlay = true;
  bool _hasShownCompletionModal = false;

  @override
  void initState() {
    super.initState();
    _activeFloorId = widget.initialFloorId;
    _currentRoute = widget.initialRoute;
    _startDestination = widget.startDestination;
    _targetDestination = widget.targetDestination;

    _simulator = NavigationSimulator();
    _simulator.addListener(_onSimulatorUpdated);

    if (_currentRoute != null) {
      _simulator.prepareRoute(_currentRoute!, widget.building);
    } else {
      // Default initial position at main entrance or center of floor
      final floor = widget.building.getFloorById(_activeFloorId);
      final firstDest = floor?.destinations.firstOrNull;
      if (firstDest != null) {
        _simulator.setActiveFloor(_activeFloorId);
      }
    }
  }

  @override
  void dispose() {
    _simulator.removeListener(_onSimulatorUpdated);
    _simulator.dispose();
    super.dispose();
  }

  void _onSimulatorUpdated() {
    if (!mounted) return;

    // Follow simulator's floor transition automatically
    if (_simulator.activeFloorId != _activeFloorId) {
      setState(() {
        _activeFloorId = _simulator.activeFloorId;
      });
    }

    // Show completion dialog upon reaching destination
    if (_simulator.status == NavigationStatus.completed &&
        !_hasShownCompletionModal &&
        _currentRoute != null) {
      _hasShownCompletionModal = true;
      _showCompletionDialog();
    } else if (_simulator.status == NavigationStatus.navigating) {
      _hasShownCompletionModal = false;
    }

    setState(() {});
  }

  void _showCompletionDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => CompletionDialog(
        route: _currentRoute!,
        onNavigateAgain: () {
          _simulator.start();
        },
        onSelectNewDestination: () async {
          final result = await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (context) => DestinationSelectionScreen(
                building: widget.building,
                currentFloorId: _activeFloorId,
              ),
            ),
          );
          if (result is Map<String, dynamic>) {
            _updateRoute(
              route: result['route'] as NavRoute,
              start: result['start'] as Destination,
              target: result['destination'] as Destination,
            );
          }
        },
        onReturnHome: () {
          Navigator.of(context).popUntil((route) => route.isFirst);
        },
      ),
    );
  }

  void _updateRoute({
    required NavRoute route,
    required Destination start,
    required Destination target,
  }) {
    setState(() {
      _currentRoute = route;
      _startDestination = start;
      _targetDestination = target;
      _activeFloorId = route.startFloorId;
      _hasShownCompletionModal = false;
    });
    _simulator.prepareRoute(route, widget.building);
  }

  void _onRoomTapped(Room room) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              room.category == 'staircase'
                  ? Icons.stairs_rounded
                  : room.category == 'lift'
                      ? Icons.elevator_rounded
                      : Icons.meeting_room_rounded,
              color: Colors.white,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    room.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  if (room.code.isNotEmpty)
                    Text(
                      'Code: ${room.code} • Category: ${room.category}',
                      style: const TextStyle(fontSize: 11, color: Colors.white70),
                    ),
                ],
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentFloor = widget.building.getFloorById(_activeFloorId) ??
        widget.building.floors.first;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _currentRoute != null
                  ? 'Navigating to ${_currentRoute!.targetDestinationName}'
                  : widget.building.name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${currentFloor.name} (${currentFloor.shortName})',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
        ),
        actions: [
          // Mode chip (Demo Mode or Robot)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _roboticsClient.isDemoMode
                  ? Colors.amber.shade100
                  : Colors.green.shade100,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _roboticsClient.isDemoMode
                    ? Colors.amber.shade700
                    : Colors.green.shade700,
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _roboticsClient.isDemoMode ? Icons.smart_toy_outlined : Icons.wifi_rounded,
                  size: 14,
                  color: _roboticsClient.isDemoMode
                      ? Colors.amber.shade900
                      : Colors.green.shade900,
                ),
                const SizedBox(width: 4),
                Text(
                  _roboticsClient.isDemoMode ? 'Demo Mode' : 'Connected',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _roboticsClient.isDemoMode
                        ? Colors.amber.shade900
                        : Colors.green.shade900,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.alt_route_rounded),
            tooltip: 'Change Destination',
            onPressed: () async {
              final result = await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => DestinationSelectionScreen(
                    building: widget.building,
                    currentFloorId: _activeFloorId,
                  ),
                ),
              );
              if (result is Map<String, dynamic>) {
                _updateRoute(
                  route: result['route'] as NavRoute,
                  start: result['start'] as Destination,
                  target: result['destination'] as Destination,
                );
              }
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          // 2D Indoor Map with zoom/pan
          Positioned.fill(
            child: InteractiveMapView(
              floor: currentFloor,
              route: _currentRoute,
              currentPose: _simulator.currentPose,
              startDestination: _startDestination,
              targetDestination: _targetDestination,
              showLidarOverlay: _showLidarOverlay,
              onRoomTap: _onRoomTapped,
            ),
          ),

          // Top Turn-by-Turn Guidance Banner
          if (_currentRoute != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: TurnByTurnBanner(
                  currentStep: _simulator.currentStep,
                  remainingDistanceMeters: _simulator.remainingDistanceMeters,
                  progress: _simulator.progress,
                  activeFloorName: currentFloor.name,
                  transitionNotice: _simulator.floorTransitionMessage,
                ),
              ),
            ),

          // Bottom Navigation Dock
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: NavigationDock(
              status: _simulator.status,
              building: widget.building,
              activeFloorId: _activeFloorId,
              currentSpeed: _simulator.speedMultiplier,
              showLidarOverlay: _showLidarOverlay,
              onStart: _simulator.start,
              onPause: _simulator.pause,
              onResume: _simulator.resume,
              onStop: _simulator.stop,
              onSpeedChanged: _simulator.setSpeedMultiplier,
              onFloorChanged: (floorId) {
                setState(() {
                  _activeFloorId = floorId;
                });
              },
              onToggleLidar: () {
                setState(() {
                  _showLidarOverlay = !_showLidarOverlay;
                });
              },
            ),
          ),
        ],
      ),
    );
  }
}
