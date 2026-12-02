import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/nav_route.dart';
import '../../models/visual_slam_state.dart';
import '../../services/slam_engine.dart';
import '../widgets/interactive_map_view.dart';
import '../widgets/turn_by_turn_banner.dart';
import 'destination_selection_screen.dart';

enum ViewLayout { split, cameraOnly, mapOnly }

/// Screen 4: Live Camera Navigation using Visual SLAM, OpenCV Feature Matching, and 2D Route Tracking.
class LiveNavigationScreen extends StatefulWidget {
  final Building building;
  final String initialFloorId;
  final NavRoute route;
  final Destination? startDestination;
  final Destination? targetDestination;
  final bool initialDemoMode;

  const LiveNavigationScreen({
    super.key,
    required this.building,
    required this.initialFloorId,
    required this.route,
    this.startDestination,
    this.targetDestination,
    this.initialDemoMode = false,
  });

  @override
  State<LiveNavigationScreen> createState() => _LiveNavigationScreenState();
}

class _LiveNavigationScreenState extends State<LiveNavigationScreen> {
  late final SlamEngine _slamEngine;

  CameraController? _cameraController;
  List<CameraDescription> _availableCameras = [];
  bool _isCameraReady = false;
  String? _cameraNotice;

  Timer? _cameraFrameTimer;
  bool _isCapturingFrame = false;
  DateTime? _lastStreamFrameTime;
  bool _isStreaming = false;
  ViewLayout _layout = ViewLayout.split;
  bool _hasShownArrivalDialog = false;

  @override
  void initState() {
    super.initState();
    _slamEngine = SlamEngine();
    _slamEngine.addListener(_onSlamUpdated);
    _slamEngine.prepareRoute(widget.route, widget.building);

    _initCamera();

    if (widget.initialDemoMode) {
      _slamEngine.startDemoWalk(speedMultiplier: 1.5);
    }
  }

  Future<void> _initCamera() async {
    try {
      _availableCameras = await availableCameras();
      if (_availableCameras.isNotEmpty) {
        final backCam = _availableCameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => _availableCameras.first,
        );

        _cameraController = CameraController(
          backCam,
          ResolutionPreset.high,
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420,
        );

        await _cameraController!.initialize();
        if (mounted) {
          setState(() {
            _isCameraReady = true;
          });
          _startFrameSampling();
        }
      } else {
        setState(() {
          _cameraNotice = 'No physical camera detected. Simulated frame feed active.';
        });
        _startSimulatedFrameSampling();
      }
    } catch (e) {
      setState(() {
        _cameraNotice = 'Camera unavailable ($e). Fallback sensor feed active.';
      });
      _startSimulatedFrameSampling();
    }
  }

  /// Continuous frame stream from camera to process through OpenCV visual SLAM
  void _startFrameSampling() {
    _cameraFrameTimer?.cancel();
    if (_cameraController == null || !_isCameraReady) return;

    try {
      _cameraController!.startImageStream((CameraImage image) {
        if (!mounted || _isCapturingFrame || !_isCameraReady || _cameraController == null) return;
        if (_slamEngine.isPaused || !_slamEngine.isNavigating) return;
        if (_slamEngine.trackingState == VisualTrackingState.demoMode) return;

        final now = DateTime.now();
        if (_lastStreamFrameTime != null &&
            now.difference(_lastStreamFrameTime!).inMilliseconds < 160) {
          return;
        }

        _isCapturingFrame = true;
        _lastStreamFrameTime = now;

        _processLiveImageStream(image);
      });
      _isStreaming = true;
    } catch (e) {
      debugPrint('[LiveNav] startImageStream fallback: $e');
      _startFallbackPeriodicSampling();
    }
  }

  Future<void> _processLiveImageStream(CameraImage image) async {
    try {
      final plane = image.planes[0];
      await _slamEngine.processLiveFrame(plane.bytes);
    } catch (_) {
    } finally {
      if (mounted) _isCapturingFrame = false;
    }
  }

  void _startFallbackPeriodicSampling() {
    _cameraFrameTimer?.cancel();
    _cameraFrameTimer =
        Timer.periodic(const Duration(milliseconds: 500), (timer) async {
      if (!mounted ||
          _isCapturingFrame ||
          !_isCameraReady ||
          _cameraController == null) {
        return;
      }
      if (_slamEngine.isPaused || !_slamEngine.isNavigating) return;
      if (_slamEngine.trackingState == VisualTrackingState.demoMode) return;

      _isCapturingFrame = true;
      try {
        final XFile photo = await _cameraController!.takePicture();
        final bytes = await photo.readAsBytes();
        await _slamEngine.processLiveFrame(bytes);
      } catch (_) {
      } finally {
        if (mounted) _isCapturingFrame = false;
      }
    });
  }

  void _startSimulatedFrameSampling() {
    _cameraFrameTimer?.cancel();
    _cameraFrameTimer =
        Timer.periodic(const Duration(milliseconds: 600), (timer) async {
      if (!mounted || _isCapturingFrame) return;
      if (_slamEngine.isPaused || !_slamEngine.isNavigating) return;
      if (_slamEngine.trackingState == VisualTrackingState.demoMode) return;

      _isCapturingFrame = true;
      try {
        final bytes = Uint8List(320 * 240);
        final rnd = math.Random();
        for (int i = 0; i < bytes.length; i++) {
          bytes[i] = (i % 256) ^ rnd.nextInt(60);
        }
        await _slamEngine.processLiveFrame(bytes);
      } catch (_) {
      } finally {
        _isCapturingFrame = false;
      }
    });
  }

  @override
  void dispose() {
    _cameraFrameTimer?.cancel();
    if (_isStreaming && _cameraController != null) {
      try {
        _cameraController!.stopImageStream();
      } catch (_) {}
    }
    _cameraController?.dispose();
    _slamEngine.removeListener(_onSlamUpdated);
    _slamEngine.dispose();
    super.dispose();
  }

  void _onSlamUpdated() {
    if (!mounted) return;

    // Check arrival
    if (_slamEngine.hasArrived && !_hasShownArrivalDialog) {
      _hasShownArrivalDialog = true;
      _showArrivalDialog();
    }

    setState(() {});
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
            Text('Destination Reached!'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You have successfully arrived at ${widget.targetDestination?.name ?? "your destination"}.',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  _buildSummaryRow(
                      'Route Path', '${widget.route.nodes.length} waypoints'),
                  const SizedBox(height: 6),
                  _buildSummaryRow('Floors Traversed',
                      '${widget.route.involvedFloors.length} Floor(s)'),
                  const SizedBox(height: 6),
                  _buildSummaryRow(
                      'Tracking Mode',
                      _slamEngine.trackingState == VisualTrackingState.demoMode
                          ? 'Demo Mode'
                          : 'Live Camera SLAM'),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).pop();
            },
            child: const Text('Back to Home'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                  builder: (context) => DestinationSelectionScreen(
                    building: widget.building,
                    currentFloorId: _slamEngine.activeFloorId,
                  ),
                ),
              );
            },
            child: const Text('Select Another Destination'),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Color(0xFF64748B), fontSize: 12)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeFloor = widget.building.getFloorById(_slamEngine.activeFloorId) ??
        widget.building.floors.first;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Navigating to ${widget.targetDestination?.name ?? "Destination"}',
              style: const TextStyle(fontSize: 15),
            ),
            Text(
              '${activeFloor.name} • Guided Path Active',
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          // Layout switchers
          IconButton(
            icon: Icon(
              _layout == ViewLayout.split
                  ? Icons.vertical_split_rounded
                  : (_layout == ViewLayout.cameraOnly
                      ? Icons.videocam_rounded
                      : Icons.map_rounded),
            ),
            tooltip: 'Toggle View Layout (Split / Camera / Map)',
            onPressed: () {
              setState(() {
                if (_layout == ViewLayout.split) {
                  _layout = ViewLayout.cameraOnly;
                } else if (_layout == ViewLayout.cameraOnly) {
                  _layout = ViewLayout.mapOnly;
                } else {
                  _layout = ViewLayout.split;
                }
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'End Navigation',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // 1. Camera Section
              if (_layout != ViewLayout.mapOnly)
                Expanded(
                  flex: _layout == ViewLayout.cameraOnly ? 10 : 4,
                  child: _buildCameraFeedSection(),
                ),

              // 2. 2D Map Section
              if (_layout != ViewLayout.cameraOnly)
                Expanded(
                  flex: _layout == ViewLayout.mapOnly ? 10 : 6,
                  child: Stack(
                    children: [
                      InteractiveMapView(
                        floor: activeFloor,
                        route: widget.route,
                        userPose: _slamEngine.currentPose,
                        startDestination: widget.startDestination,
                        targetDestination: widget.targetDestination,
                        matchedLandmarkId:
                            _slamEngine.lastLocalizationResult?.matchedLandmark?.id,
                        showLandmarks: true,
                      ),

                      // Turn-by-Turn Instruction Banner
                      Positioned(
                        top: 8,
                        left: 0,
                        right: 0,
                        child: TurnByTurnBanner(
                          currentStep: _slamEngine.currentStep,
                          remainingDistanceMeters: _slamEngine.remainingDistanceMeters,
                          progress: _slamEngine.progress,
                          activeFloorName: activeFloor.shortName,
                          transitionNotice: _slamEngine.waitingForFloorConfirmation
                              ? _slamEngine.transitionInstruction
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          // 3. Floor Transition Confirmation Overlay (Stairs / Lift)
          if (_slamEngine.waitingForFloorConfirmation)
            _buildFloorTransitionModal(),

          // 4. Bottom Controls Bar
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomControls(),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraFeedSection() {
    final trackingState = _slamEngine.trackingState;
    final isDemo = trackingState == VisualTrackingState.demoMode;

    return Stack(
      fit: StackFit.expand,
      children: [
        _isCameraReady && _cameraController != null
            ? ClipRect(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final previewSize = _cameraController!.value.previewSize;
                    if (previewSize == null) return const SizedBox.expand();
                    final isPortrait = MediaQuery.of(context).orientation == Orientation.portrait;
                    final camW = isPortrait ? previewSize.height : previewSize.width;
                    final camH = isPortrait ? previewSize.width : previewSize.height;
                    return SizedBox(
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      child: FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: camW,
                          height: camH,
                          child: CameraPreview(_cameraController!),
                        ),
                      ),
                    );
                  },
                ),
              )
            : Container(
                color: const Color(0xFF0F172A),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.camera_alt_outlined, color: Colors.blueGrey, size: 40),
                      const SizedBox(height: 8),
                      Text(
                        _cameraNotice ?? 'Live Camera SLAM Active',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),

        // Live SLAM Status HUD Card
        Positioned(
          top: 12,
          left: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDemo
                    ? Colors.blueAccent
                    : (trackingState == VisualTrackingState.trackingGood
                        ? const Color(0xFF10B981)
                        : Colors.amber),
                width: 1.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isDemo
                      ? Icons.directions_walk_rounded
                      : (trackingState == VisualTrackingState.trackingGood
                          ? Icons.check_circle_rounded
                          : Icons.search_rounded),
                  size: 16,
                  color: isDemo
                      ? Colors.blueAccent
                      : (trackingState == VisualTrackingState.trackingGood
                          ? const Color(0xFF10B981)
                          : Colors.amber),
                ),
                const SizedBox(width: 6),
                Text(
                  isDemo ? 'DEMO MODE (Simulated)' : trackingState.label,
                  style: TextStyle(
                    color: isDemo
                        ? Colors.blueAccent
                        : (trackingState == VisualTrackingState.trackingGood
                            ? const Color(0xFF10B981)
                            : Colors.amber),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Matched Landmark Info Badge
        if (_slamEngine.lastLocalizationResult?.matchedLandmark != null)
          Positioned(
            top: 12,
            right: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Matched: ${_slamEngine.lastLocalizationResult!.matchedLandmark!.name}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),

        // Status Message Bottom Overlay
        Positioned(
          bottom: 8,
          left: 12,
          right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _slamEngine.statusMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 11),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFloorTransitionModal() {
    return Positioned(
      top: 100,
      left: 20,
      right: 20,
      child: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xFF1E293B),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.stairs_rounded, color: Colors.amber, size: 36),
              const SizedBox(height: 10),
              const Text(
                'Floor Transition Detected',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                _slamEngine.transitionInstruction ?? 'Proceed to the next floor.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                ),
                onPressed: () => _slamEngine.confirmFloorTransition(),
                icon: const Icon(Icons.check_rounded),
                label: const Text('Confirm Reached New Floor'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomControls() {
    final isDemo = _slamEngine.trackingState == VisualTrackingState.demoMode;

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Progress Bar
            LinearProgressIndicator(
              value: _slamEngine.progress,
              backgroundColor: Colors.grey.shade200,
              color: isDemo ? Colors.blueAccent : const Color(0xFF10B981),
              minHeight: 4,
            ),
            const SizedBox(height: 8),

            Row(
              children: [
                // Floor indicators
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: widget.building.floors.map((f) {
                        final isCur = f.id == _slamEngine.activeFloorId;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(f.shortName),
                            selected: isCur,
                            selectedColor: const Color(0xFF1E3A8A),
                            labelStyle: TextStyle(
                              color: isCur ? Colors.white : const Color(0xFF1E293B),
                              fontSize: 11,
                              fontWeight: isCur ? FontWeight.bold : FontWeight.normal,
                            ),
                            onSelected: (val) {
                              if (val) _slamEngine.setActiveFloor(f.id);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                // Demo Walk mode toggle
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDemo ? Colors.blueAccent : const Color(0xFF64748B),
                    side: BorderSide(
                        color: isDemo ? Colors.blueAccent : Colors.grey.shade300),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onPressed: () {
                    if (isDemo) {
                      _slamEngine.stop();
                    } else {
                      _slamEngine.startDemoWalk(speedMultiplier: 1.5);
                    }
                  },
                  icon: Icon(
                    isDemo ? Icons.stop_rounded : Icons.directions_walk_rounded,
                    size: 16,
                  ),
                  label: Text(
                    isDemo ? 'Stop Demo' : 'Demo Walk',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                const SizedBox(width: 8),

                // Pause / Resume
                IconButton(
                  icon: Icon(
                    _slamEngine.isPaused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                    color: const Color(0xFF1E3A8A),
                  ),
                  tooltip: _slamEngine.isPaused ? 'Resume' : 'Pause',
                  onPressed: () {
                    if (_slamEngine.isPaused) {
                      _slamEngine.resume();
                    } else {
                      _slamEngine.pause();
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
