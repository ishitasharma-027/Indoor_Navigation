import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../models/visual_slam_state.dart';
import '../../../services/building_repository.dart';
import '../../../services/opencv_service.dart';
import '../../../services/slam_service.dart';
import '../../../services/vision_service.dart';

/// Screen for testing OpenCV landmark matching, camera feature extraction, and SLAM relocalization.
class OpenCvDiagnosticsScreen extends StatefulWidget {
  final Building building;
  final String floorId;

  const OpenCvDiagnosticsScreen({
    super.key,
    required this.building,
    required this.floorId,
  });

  @override
  State<OpenCvDiagnosticsScreen> createState() => _OpenCvDiagnosticsScreenState();
}

class _OpenCvDiagnosticsScreenState extends State<OpenCvDiagnosticsScreen> {
  final OpenCvService _openCv = OpenCvService.instance;
  final VisionService _vision = VisionService.instance;
  final SlamService _slam = SlamService.instance;

  CameraController? _cameraCtrl;
  bool _isCameraReady = false;
  bool _isOpenCvNative = false;

  Timer? _testTimer;
  bool _isProcessing = false;
  late String _currentFloorId;

  // Diagnostic telemetry
  int _lastExtractionKeypoints = 0;
  int _lastMatchedCount = 0;
  double _lastConfidence = 0.0;
  String? _lastMatchedName;
  String _diagnosticLog = 'Ready to begin OpenCV visual testing. Point camera at a landmark or tap a quick-test button below.';

  @override
  void initState() {
    super.initState();
    _currentFloorId = widget.floorId;
    _initOpenCvAndCamera();
  }

  Future<void> _initOpenCvAndCamera() async {
    final nativeReady = await _openCv.isOpenCvAvailable();
    if (mounted) setState(() => _isOpenCvNative = nativeReady);

    try {
      final cameras = await availableCameras();
      if (cameras.isNotEmpty) {
        final backCam = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );

        _cameraCtrl = CameraController(
          backCam,
          ResolutionPreset.low,
          enableAudio: false,
        );

        await _cameraCtrl!.initialize();
        if (mounted) {
          setState(() => _isCameraReady = true);
          _startDiagnosticLoop();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _diagnosticLog = 'Live camera feed not available ($e).\nUse the interactive sample landmark buttons below to test matching!';
        });
      }
    }
  }

  void _startDiagnosticLoop() {
    _testTimer?.cancel();
    _testTimer = Timer.periodic(const Duration(milliseconds: 600), (_) async {
      if (!mounted || _isProcessing || !_isCameraReady || _cameraCtrl == null) return;
      _isProcessing = true;

      try {
        final photo = await _cameraCtrl!.takePicture();
        final bytes = await photo.readAsBytes();

        // 1. Test ORB Feature Extraction
        final extraction = await _openCv.extractFeatures(bytes);

        // 2. Test Landmark Matching on floor
        final floor = widget.building.getFloorById(_currentFloorId) ?? widget.building.floors.first;
        final matchResult = await _vision.matchLandmarks(
          frameBytes: bytes,
          landmarksOnFloor: floor.landmarks,
        );

        if (matchResult.isMatched && matchResult.matchedLandmark != null) {
          final lm = matchResult.matchedLandmark!;
          _slam.setInitialPose(UserPose(
            x: lm.x,
            y: lm.y,
            headingRad: lm.facingAngleDeg * 3.14159 / 180.0,
            floorId: lm.floorId,
            confidence: matchResult.confidence,
            timestamp: DateTime.now(),
          ));
        }

        if (mounted) {
          setState(() {
            _lastExtractionKeypoints = extraction.keypointsCount;
            _lastMatchedCount = matchResult.goodMatches;
            _lastConfidence = matchResult.confidence;
            _lastMatchedName = matchResult.matchedLandmark?.name;
            _diagnosticLog = matchResult.statusMessage;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() => _diagnosticLog = 'Frame processing error: $e');
        }
      } finally {
        _isProcessing = false;
      }
    });
  }

  Future<void> _testSyntheticLandmark(int seed, String landmarkLabel) async {
    setState(() {
      _isProcessing = true;
      _diagnosticLog = 'Extracting ORB features & querying descriptors for "$landmarkLabel"...';
    });

    try {
      final frameBytes = BuildingRepository.createSampleLandmarkFrame(seed);
      final extraction = await _openCv.extractFeatures(frameBytes);

      final floor = widget.building.getFloorById(_currentFloorId) ?? widget.building.floors.first;
      final matchResult = await _vision.matchLandmarks(
        frameBytes: frameBytes,
        landmarksOnFloor: floor.landmarks,
      );

      if (matchResult.isMatched && matchResult.matchedLandmark != null) {
        final lm = matchResult.matchedLandmark!;
        _slam.setInitialPose(UserPose(
          x: lm.x,
          y: lm.y,
          headingRad: lm.facingAngleDeg * 3.14159 / 180.0,
          floorId: lm.floorId,
          confidence: matchResult.confidence,
          timestamp: DateTime.now(),
        ));
      }

      if (mounted) {
        setState(() {
          _lastExtractionKeypoints = extraction.keypointsCount;
          _lastMatchedCount = matchResult.goodMatches;
          _lastConfidence = matchResult.confidence;
          _lastMatchedName = matchResult.matchedLandmark?.name;
          _diagnosticLog = matchResult.statusMessage;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _diagnosticLog = 'Synthetic test error: $e');
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  @override
  void dispose() {
    _testTimer?.cancel();
    _cameraCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diagnostics = _slam.diagnostics;
    final currentFloor = widget.building.getFloorById(_currentFloorId) ?? widget.building.floors.first;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        title: const Text('OpenCV Landmark Matching & SLAM', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        backgroundColor: const Color(0xFF131D33),
        elevation: 0,
        actions: [
          DropdownButton<String>(
            value: _currentFloorId,
            dropdownColor: const Color(0xFF131D33),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
            underline: const SizedBox(),
            items: widget.building.floors.map((f) {
              return DropdownMenuItem(value: f.id, child: Text(f.name));
            }).toList(),
            onChanged: (val) {
              if (val != null) setState(() => _currentFloorId = val);
            },
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Backend Status Banner
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: _isOpenCvNative
                      ? [const Color(0xFF065F46), const Color(0xFF047857)]
                      : [const Color(0xFF1E3A8A), const Color(0xFF1E40AF)],
                ),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 8, offset: const Offset(0, 4)),
                ],
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: Colors.white.withValues(alpha: 0.2),
                    child: Icon(
                      _isOpenCvNative ? Icons.speed_rounded : Icons.memory_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isOpenCvNative ? 'Native OpenCV 4.x NDK Active' : 'OpenCV Pure Dart Engine Active',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'ORB Feature Extractor • Hamming Distance • Lowe\'s Ratio Test (< 0.75)',
                          style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Live Camera View or Fallback Box
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _isCameraReady && _cameraCtrl != null
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          CameraPreview(_cameraCtrl!),
                          Center(
                            child: Container(
                              width: 160,
                              height: 160,
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: _lastConfidence >= 0.30 ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
                                  width: 2,
                                ),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  margin: const EdgeInsets.only(bottom: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    _lastConfidence >= 0.30 ? 'LANDMARK MATCHED' : 'SCANNING FOR LANDMARK',
                                    style: TextStyle(
                                      color: _lastConfidence >= 0.30 ? const Color(0xFF34D399) : Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Container(
                        color: const Color(0xFF131D33),
                        child: const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.camera_alt_outlined, size: 44, color: Color(0xFF64748B)),
                              SizedBox(height: 8),
                              Text('Live Camera Feed', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold)),
                              SizedBox(height: 4),
                              Text('Use the instant landmark test buttons below', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 16),

            // Telemetry Grid
            Row(
              children: [
                Expanded(
                  child: _buildTelemetryCard(
                    title: 'ORB Keypoints',
                    value: '$_lastExtractionKeypoints',
                    subtitle: 'in current frame',
                    color: const Color(0xFF38BDF8),
                    icon: Icons.grain_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildTelemetryCard(
                    title: 'Good Inliers',
                    value: '$_lastMatchedCount',
                    subtitle: 'Passing Lowe\'s ratio',
                    color: const Color(0xFF34D399),
                    icon: Icons.join_inner_rounded,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildTelemetryCard(
                    title: 'Confidence',
                    value: '${(_lastConfidence * 100).toStringAsFixed(0)}%',
                    subtitle: _lastMatchedName ?? 'Searching',
                    color: _lastConfidence >= 0.30 ? const Color(0xFF10B981) : Colors.amber,
                    icon: Icons.verified_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Interactive Instant Landmark Matcher Tests
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF131D33),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF1E293B)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.touch_app_rounded, color: Color(0xFF38BDF8), size: 18),
                      const SizedBox(width: 8),
                      Text(
                        '1-Tap Landmark Matching (${currentFloor.name})',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Simulates viewing registered landmarks to test OpenCV matching & pose relocalization instantly:',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (_currentFloorId == 'floor_g') ...[
                        _buildTestChip(101, 'Entrance Arch', Icons.door_front_door_rounded, const Color(0xFF3B82F6)),
                        _buildTestChip(102, 'Computer Lab Door', Icons.computer_rounded, const Color(0xFF10B981)),
                        _buildTestChip(103, 'Robotics Lab Board', Icons.precision_manufacturing_rounded, const Color(0xFF8B5CF6)),
                        _buildTestChip(104, 'Staircase Portal', Icons.stairs_rounded, const Color(0xFFF59E0B)),
                        _buildTestChip(105, 'Lift Lobby', Icons.elevator_rounded, const Color(0xFFEC4899)),
                      ] else ...[
                        _buildTestChip(201, 'Library Doors', Icons.local_library_rounded, const Color(0xFF3B82F6)),
                        _buildTestChip(202, 'First Floor Stairs', Icons.stairs_rounded, const Color(0xFFF59E0B)),
                        _buildTestChip(203, 'Elevator Wall', Icons.elevator_rounded, const Color(0xFFEC4899)),
                      ],
                      _buildTestChip(9999, 'Unregistered Scene (Negative Test)', Icons.block_rounded, const Color(0xFFEF4444)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Live Matcher Log
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF131D33),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF1E293B)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Realtime Matcher & Localization Telemetry',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _diagnosticLog,
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontFamily: 'monospace', height: 1.4),
                  ),
                  if (_slam.currentPose != null) ...[
                    const Divider(color: Color(0xFF334155), height: 16),
                    Row(
                      children: [
                        const Icon(Icons.my_location_rounded, color: Color(0xFF34D399), size: 16),
                        const SizedBox(width: 8),
                        Text(
                          'Relocalized Pose: (${_slam.currentPose!.x.toStringAsFixed(1)}, ${_slam.currentPose!.y.toStringAsFixed(1)}) on ${_slam.currentPose!.floorId} • Heading: ${_slam.currentPose!.headingDegrees.toStringAsFixed(0)}°',
                          style: const TextStyle(color: Color(0xFF34D399), fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // SLAM Architecture Notice Card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF0284C7)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.architecture_rounded, color: Color(0xFF38BDF8), size: 18),
                      SizedBox(width: 8),
                      Text(
                        'Visual SLAM Engine Architecture Status',
                        style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    diagnostics.slamEngineStatus,
                    style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTestChip(int seed, String label, IconData icon, Color color) {
    return ActionChip(
      avatar: Icon(icon, color: Colors.white, size: 14),
      label: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
      backgroundColor: color.withValues(alpha: 0.8),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onPressed: _isProcessing ? null : () => _testSyntheticLandmark(seed, label),
    );
  }

  Widget _buildTelemetryCard({
    required String title,
    required String value,
    required String subtitle,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF131D33),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 14),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 9),
          ),
        ],
      ),
    );
  }
}
