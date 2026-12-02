import 'dart:async';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/nav_graph.dart';
import '../../../models/nav_route.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/a_star_router.dart';
import '../../../services/slam_service.dart';
import '../../widgets/interactive_map_view.dart';
import '../../widgets/turn_by_turn_banner.dart';

enum NavViewLayout { split, mapOnly, cameraOnly }

/// Screen 4B: Live Visitor Indoor Navigation Screen.
///
/// Implements:
/// - Step-by-step turn-by-turn guidance along calculated A* route
/// - OpenCV camera landmark recognition & visual odometry
/// - Live tracking confidence indicator (Confirmed, Estimated, Searching, Lost & Relocalizing)
/// - Multi-floor guidance for staircases and elevators
/// - Distinct simulated walk testing clearly separated from camera localization
class UserNavigationScreen extends StatefulWidget {
  final Building building;
  final String initialFloorId;
  final NavRoute route;
  final Destination? startDestination;
  final Destination? targetDestination;

  const UserNavigationScreen({
    super.key,
    required this.building,
    required this.initialFloorId,
    required this.route,
    this.startDestination,
    this.targetDestination,
  });

  @override
  State<UserNavigationScreen> createState() => _UserNavigationScreenState();
}

class _UserNavigationScreenState extends State<UserNavigationScreen> {
  final SlamService _slam = SlamService.instance;

  CameraController? _cameraController;
  bool _isCameraReady = false;
  String? _cameraNotice;

  Timer? _frameSamplingTimer;
  bool _isCapturingFrame = false;
  NavViewLayout _layout = NavViewLayout.split;

  late String _activeFloorId;
  late NavRoute _activeRoute;
  int _currentStepIndex = 0;
  bool _hasArrived = false;

  // Off-route detection & dynamic rerouting state
  String? _rerouteNotice;
  Timer? _rerouteNoticeTimer;
  int _consecutiveOffRouteCount = 0;
  bool _isReroutingInProgress = false;

  @override
  void initState() {
    super.initState();
    _activeFloorId = widget.initialFloorId;
    _activeRoute = widget.route;
    _slam.addListener(_onSlamStateUpdated);

    // Set initial user pose at route start node
    if (widget.route.nodes.isNotEmpty) {
      final start = widget.route.nodes.first;
      _slam.setInitialPose(
        UserPose(
          x: start.x,
          y: start.y,
          floorId: widget.route.startFloorId,
          confidence: 0.9,
          timestamp: DateTime.now(),
        ),
      );
    }

    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isNotEmpty) {
        final backCam = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );

        _cameraController = CameraController(
          backCam,
          ResolutionPreset.low,
          enableAudio: false,
        );

        await _cameraController!.initialize();
        if (mounted) {
          setState(() => _isCameraReady = true);
          _startCameraSampling();
        }
      } else {
        setState(() => _cameraNotice = 'No camera hardware detected. Visual odometry will run in standby.');
      }
    } catch (e) {
      setState(() => _cameraNotice = 'Camera standby: $e');
    }
  }

  void _startCameraSampling() {
    _frameSamplingTimer?.cancel();
    // Continuous camera frame sampling with safe async lock and throttled interval
    _frameSamplingTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!mounted || _isCapturingFrame || !_isCameraReady || _cameraController == null) return;
      if (_slam.isSimulationActive) return;

      _isCapturingFrame = true;
      try {
        final photo = await _cameraController!.takePicture();
        final bytes = await photo.readAsBytes();

        final currentFloor = widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;
        final allBuildingLandmarks = <VisualLandmark>[];
        for (final f in widget.building.floors) {
          allBuildingLandmarks.addAll(f.landmarks);
        }

        await _slam.processCameraFrame(
          frameBytes: bytes,
          landmarksOnFloor: currentFloor.landmarks,
          activeFloorId: _activeFloorId,
          allBuildingLandmarks: allBuildingLandmarks,
        );
      } catch (e) {
        // Silently tolerate transient camera-busy frame drops without crashing preview
        debugPrint('[CameraSampling] frame drop: $e');
      } finally {
        if (mounted) _isCapturingFrame = false;
      }
    });
  }

  @override
  void dispose() {
    _rerouteNoticeTimer?.cancel();
    _frameSamplingTimer?.cancel();
    _cameraController?.dispose();
    _slam.removeListener(_onSlamStateUpdated);
    _slam.stopDemoWalk();
    super.dispose();
  }

  void _onSlamStateUpdated() {
    if (!mounted) return;

    final pose = _slam.currentPose;
    if (pose != null) {
      // Auto-switch floor when visual landmark or transition is confirmed on another floor
      if (pose.floorId != _activeFloorId) {
        _activeFloorId = pose.floorId;
      }

      // 1. Off-Route & Wrong Path Detection with Real-Time Rerouting
      _checkRouteDeviation(pose);

      // 2. Advance turn-by-turn guidance based on current pose proximity to route nodes
      _updateRouteStep();
    }

    setState(() {});
  }

  void _checkRouteDeviation(UserPose pose) {
    if (_hasArrived || _isReroutingInProgress || _slam.isSimulationActive) return;
    if (widget.targetDestination == null) return;

    final dist = SlamService.distanceToRoute(pose, _activeRoute);
    // If visitor is more than 55.0 map units (approx 5.5 meters) off the calculated route
    if (dist > 55.0 && dist != double.infinity) {
      _consecutiveOffRouteCount++;
      if (_consecutiveOffRouteCount >= 2) {
        _triggerDynamicReroute(pose);
      }
    } else {
      _consecutiveOffRouteCount = 0;
    }
  }

  void _triggerDynamicReroute(UserPose pose) {
    if (_isReroutingInProgress || widget.targetDestination == null) return;
    _isReroutingInProgress = true;
    _consecutiveOffRouteCount = 0;

    final floor = _currentFloor;
    if (floor.nodes.isEmpty) {
      _isReroutingInProgress = false;
      return;
    }

    // Find nearest walkable corridor / navigation node on the current floor to visitor's current coordinates
    RawNavNode closestNode = floor.nodes.first;
    double minD = double.infinity;
    for (final node in floor.nodes) {
      final d = math.sqrt(math.pow(pose.x - node.x, 2) + math.pow(pose.y - node.y, 2));
      if (d < minD) {
        minD = d;
        closestNode = node;
      }
    }

    try {
      final graph = NavGraph.fromBuilding(widget.building);
      final newRoute = AStarRouter.findRoute(
        graph: graph,
        building: widget.building,
        startNodeId: closestNode.id,
        targetNodeId: widget.targetDestination!.nodeId,
        startName: 'Current Position (${closestNode.name})',
        destName: widget.targetDestination!.name,
      );

      setState(() {
        _activeRoute = newRoute;
        _currentStepIndex = 0;
        _rerouteNotice = '⚠️ Off route! Redirecting you to ${widget.targetDestination!.name}';
      });

      _rerouteNoticeTimer?.cancel();
      _rerouteNoticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _rerouteNotice = null);
      });
    } catch (e) {
      debugPrint('[DynamicReroute] A* recalculation notice: $e');
    } finally {
      _isReroutingInProgress = false;
    }
  }

  void _updateRouteStep() {
    if (_hasArrived || _activeRoute.steps.isEmpty) return;
    final pose = _slam.currentPose;
    if (pose == null) return;

    final targetNode = _activeRoute.nodes.last;
    final distToTarget = math.sqrt(
      math.pow(pose.x - targetNode.x, 2) + math.pow(pose.y - targetNode.y, 2),
    );

    // If within 2.5 meters of target
    if (distToTarget < 25.0 && pose.floorId == _activeRoute.destinationFloorId) {
      _hasArrived = true;
      _showArrivalDialog();
      return;
    }

    // Check step advancement
    if (_currentStepIndex < _activeRoute.steps.length - 1) {
      final step = _activeRoute.steps[_currentStepIndex];
      final distToStepEnd = math.sqrt(
        math.pow(pose.x - step.endNode.x, 2) + math.pow(pose.y - step.endNode.y, 2),
      );
      if (distToStepEnd < 30.0) {
        _currentStepIndex++;
      }
    }
  }

  void _showArrivalDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 28),
            SizedBox(width: 10),
            Text('You Have Arrived!'),
          ],
        ),
        content: Text(
          'You have reached ${widget.targetDestination?.name ?? "your destination"}.\n\nThank you for using Indoor Navigation!',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: const Text('Finish Navigation'),
          ),
        ],
      ),
    );
  }

  RouteStep? get _currentStep {
    if (_activeRoute.steps.isEmpty) return null;
    if (_currentStepIndex >= _activeRoute.steps.length) return _activeRoute.steps.last;
    return _activeRoute.steps[_currentStepIndex];
  }

  Floor get _currentFloor =>
      widget.building.getFloorById(_activeFloorId) ?? widget.building.floors.first;

  bool get _isMultiFloorTransitionNeeded {
    return _activeRoute.crossesFloors && _activeFloorId != _activeRoute.destinationFloorId;
  }

  void _showRelocalizeSheet() {
    final floor = _currentFloor;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131D33),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.camera_alt_rounded, color: Color(0xFF38BDF8), size: 22),
                  const SizedBox(width: 8),
                  const Text(
                    'Calibrate / Relocalize via Landmark',
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Text(
                'Point camera at a door, sign, or select below to simulate visual camera matching:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: floor.landmarks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final lm = floor.landmarks[idx];
                    return ListTile(
                      tileColor: const Color(0xFF0A0F1D),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: const BorderSide(color: Color(0xFF1E293B)),
                      ),
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFF065F46),
                        child: Icon(Icons.location_on_rounded, color: Color(0xFF34D399), size: 20),
                      ),
                      title: Text(lm.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      subtitle: Text('${lm.category.toUpperCase()} • ${lm.keypointCount} ORB Keypoints', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                      trailing: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white),
                        child: const Text('Match', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _slam.relocalizeWithLandmark(lm);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: const Color(0xFF065F46),
                              content: Text('📍 Position calibrated to "${lm.name}" via OpenCV'),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _simulateWrongTurn() {
    _slam.deviatePose(70.0, 45.0);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Color(0xFF991B1B),
        content: Text('⚠️ Displaced 7.0m away from route (Simulating wrong turn)'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final floor = _currentFloor;
    final step = _currentStep;
    final pose = _slam.currentPose;
    final isSimulation = _slam.isSimulationActive;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        title: Text(
          widget.targetDestination?.name ?? 'Live Navigation',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        actions: [
          // View Layout Switcher
          IconButton(
            icon: Icon(
              _layout == NavViewLayout.split
                  ? Icons.vertical_split_rounded
                  : (_layout == NavViewLayout.mapOnly ? Icons.map_rounded : Icons.camera_alt_rounded),
              color: Colors.white,
            ),
            tooltip: 'Toggle View Layout',
            onPressed: () {
              setState(() {
                if (_layout == NavViewLayout.split) {
                  _layout = NavViewLayout.mapOnly;
                } else if (_layout == NavViewLayout.mapOnly) {
                  _layout = NavViewLayout.cameraOnly;
                } else {
                  _layout = NavViewLayout.split;
                }
              });
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Simulation Warning Banner (when Demo Walk is active)
            if (isSimulation) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                color: const Color(0xFFD97706),
                child: Row(
                  children: [
                    const Icon(Icons.warning_rounded, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'SIMULATION MODE: Simulated route movement. This is NOT real camera localization.',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: Colors.white24,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                      ),
                      onPressed: () => _slam.stopDemoWalk(),
                      child: const Text('Exit Demo', style: TextStyle(color: Colors.white, fontSize: 11)),
                    ),
                  ],
                ),
              ),
            ],

            // 1b. Dynamic Off-Route / Wrong Path Rerouting Banner
            if (_rerouteNotice != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFDC2626),
                  boxShadow: [
                    BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 3)),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(Icons.alt_route_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'WRONG PATH DETECTED',
                            style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                          ),
                          Text(
                            _rerouteNotice!,
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(6)),
                      child: const Text('REROUTED', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
            ],

            // 2. Turn-by-Turn Instruction Banner
            if (step != null) ...[
              TurnByTurnBanner(
                currentStep: step,
                remainingDistanceMeters: _activeRoute.totalDistanceMeters,
                progress: 0.0,
                activeFloorName: floor.name,
              ),
            ],

            // 3. Localization Confidence & Status Badge
            _buildLocalizationStatusBar(),

            // 4. Floor Change Guidance Card (for stairs / lifts)
            if (_isMultiFloorTransitionNeeded) ...[
              _buildFloorTransitionGuidanceCard(),
            ],

            // 5. Navigation Views (Map & Camera)
            Expanded(
              child: Stack(
                children: [
                  _buildNavigationBody(floor, pose),

                  // Floating controls: Floor indicator, Relocalize, Wrong Turn simulation & Demo Walk
                  Positioned(
                    bottom: 16,
                    left: 12,
                    right: 12,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          // Floor chip
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E293B),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: const Color(0xFF334155)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.layers_rounded, color: Color(0xFF38BDF8), size: 15),
                                const SizedBox(width: 5),
                                Text(
                                  floor.name,
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),

                          // ⚡ Relocalize Landmark Scanner Button
                          ElevatedButton.icon(
                            icon: const Icon(Icons.center_focus_strong_rounded, size: 15),
                            label: const Text('Relocalize'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0284C7),
                              foregroundColor: Colors.white,
                              textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            ),
                            onPressed: _showRelocalizeSheet,
                          ),
                          const SizedBox(width: 8),

                          // ⚠️ Simulate Wrong Turn Button (Tests live rerouting)
                          ElevatedButton.icon(
                            icon: const Icon(Icons.turn_sharp_right_rounded, size: 15),
                            label: const Text('Test Wrong Path'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF7F1D1D),
                              foregroundColor: Colors.white,
                              textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            ),
                            onPressed: _simulateWrongTurn,
                          ),
                          const SizedBox(width: 8),

                          // Demo walk simulation button
                          if (!isSimulation)
                            ElevatedButton.icon(
                              icon: const Icon(Icons.play_circle_outline_rounded, size: 15),
                              label: const Text('Simulate Walk'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFD97706),
                                foregroundColor: Colors.white,
                                textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                minimumSize: Size.zero,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              ),
                              onPressed: () => _slam.startDemoWalk(_activeRoute, speedMultiplier: 1.5),
                            ),
                        ],
                      ),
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

  Widget _buildLocalizationStatusBar() {
    final conf = _slam.confidenceLevel;
    Color bgColor;
    Color iconColor;
    IconData iconData;

    switch (conf) {
      case LocalizationConfidenceLevel.confirmed:
        bgColor = const Color(0xFF064E3B);
        iconColor = const Color(0xFF34D399);
        iconData = Icons.verified_rounded;
        break;
      case LocalizationConfidenceLevel.estimated:
        bgColor = const Color(0xFF0C4A6E);
        iconColor = const Color(0xFF38BDF8);
        iconData = Icons.explore_rounded;
        break;
      case LocalizationConfidenceLevel.searching:
        bgColor = const Color(0xFF78350F);
        iconColor = const Color(0xFFFBBF24);
        iconData = Icons.center_focus_weak_rounded;
        break;
      case LocalizationConfidenceLevel.lost:
        bgColor = const Color(0xFF7F1D1D);
        iconColor = const Color(0xFFF87171);
        iconData = Icons.warning_amber_rounded;
        break;
      case LocalizationConfidenceLevel.simulation:
        bgColor = const Color(0xFF78350F);
        iconColor = const Color(0xFFFBBF24);
        iconData = Icons.smart_toy_rounded;
        break;
      case LocalizationConfidenceLevel.unavailable:
        bgColor = const Color(0xFF334155);
        iconColor = const Color(0xFF94A3B8);
        iconData = Icons.videocam_off_rounded;
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: bgColor,
      child: Row(
        children: [
          Icon(iconData, color: iconColor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  conf.label,
                  style: TextStyle(color: iconColor, fontSize: 11, fontWeight: FontWeight.bold),
                ),
                Text(
                  _slam.statusMessage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ],
            ),
          ),
          if (conf == LocalizationConfidenceLevel.confirmed)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${(_slam.confidenceValue * 100).toStringAsFixed(0)}%',
                style: TextStyle(color: iconColor, fontSize: 10, fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFloorTransitionGuidanceCard() {
    final targetFloor = widget.building.getFloorById(widget.route.destinationFloorId);
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF581C87),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA855F7)),
      ),
      child: Row(
        children: [
          const Icon(Icons.stairs_rounded, color: Colors.white, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Multi-Floor Transition',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                Text(
                  'Follow path to stairs or lift to reach ${targetFloor?.name ?? "destination floor"}.',
                  style: const TextStyle(color: Color(0xFFE9D5FF), fontSize: 11),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFA855F7),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
            ),
            onPressed: () {
              setState(() => _activeFloorId = widget.route.destinationFloorId);
            },
            child: const Text('View Next Floor', style: TextStyle(fontSize: 11)),
          ),
        ],
      ),
    );
  }

  Widget _buildNavigationBody(Floor floor, UserPose? pose) {
    switch (_layout) {
      case NavViewLayout.mapOnly:
        return _buildMapView(floor, pose);
      case NavViewLayout.cameraOnly:
        return _buildCameraView();
      case NavViewLayout.split:
        return Column(
          children: [
            Expanded(flex: 3, child: _buildCameraView()),
            Expanded(flex: 4, child: _buildMapView(floor, pose)),
          ],
        );
    }
  }

  Widget _buildCameraView() {
    if (_isCameraReady && _cameraController != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_cameraController!),

          // Top Vision Status Overlay Bar
          Positioned(
            top: 10,
            left: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Live OpenCV Frame Stream • Frames: ${_slam.framesProcessed} • Landmark Matcher Active',
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Crosshair / target reticle for visual landmark scanning
          Center(
            child: Container(
              width: 190,
              height: 190,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _slam.confidenceLevel == LocalizationConfidenceLevel.confirmed
                      ? const Color(0xFF10B981)
                      : const Color(0xFF38BDF8).withValues(alpha: 0.8),
                  width: 2.5,
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'SCANNING CORRIDORS & DOORS',
                      style: TextStyle(color: Color(0xFF38BDF8), fontSize: 9, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _slam.confidenceLevel == LocalizationConfidenceLevel.confirmed
                          ? '✓ Landmark Matched'
                          : 'Point at door signs, posters, elevators',
                      style: const TextStyle(color: Colors.white, fontSize: 10),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      color: const Color(0xFF0F172A),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.videocam_off_rounded, size: 40, color: Color(0xFF64748B)),
            const SizedBox(height: 8),
            Text(
              _cameraNotice ?? 'Camera standby mode',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
            const SizedBox(height: 10),
            ElevatedButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry Camera'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1E293B),
                foregroundColor: Colors.white,
                textStyle: const TextStyle(fontSize: 12),
              ),
              onPressed: _initCamera,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapView(Floor floor, UserPose? pose) {
    return Container(
      color: const Color(0xFF0F172A),
      child: InteractiveMapView(
        floor: floor,
        route: _activeRoute,
        userPose: pose,
        startDestination: widget.startDestination,
        targetDestination: widget.targetDestination,
        matchedLandmarkId: _slam.lastConfirmedLandmark?.id,
        showLandmarks: true,
      ),
    );
  }
}
