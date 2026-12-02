import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../../models/building.dart';
import '../../../services/slam_service.dart';

/// Visitor Interface Tab: Camera Landmark Matching ONLY for finding visitor location.
///
/// Strictly consumer-facing:
/// - Real-time camera viewfinder with scanning reticle
/// - Compares live camera frames against registered visual landmarks
/// - Displays detected location on confirmation
/// - Provides "Plan Route from Here" action
/// - Does NOT allow adding, modifying, or deleting landmarks or descriptors
class VisitorLocateMeTab extends StatefulWidget {
  final Building building;
  final String activeFloorId;
  final Function(VisualLandmark matchedLandmark) onNavigateFromLandmark;

  const VisitorLocateMeTab({
    super.key,
    required this.building,
    required this.activeFloorId,
    required this.onNavigateFromLandmark,
  });

  @override
  State<VisitorLocateMeTab> createState() => _VisitorLocateMeTabState();
}

class _VisitorLocateMeTabState extends State<VisitorLocateMeTab> {
  final SlamService _slam = SlamService.instance;

  CameraController? _cameraController;
  bool _isCameraReady = false;
  String? _cameraNotice;

  Timer? _samplingTimer;
  bool _isProcessingFrame = false;
  DateTime? _lastProcessedFrameTime;
  bool _isStreaming = false;

  @override
  void initState() {
    super.initState();
    _slam.addListener(_onSlamUpdate);
    _initCamera();
  }

  @override
  void dispose() {
    _samplingTimer?.cancel();
    if (_isStreaming && _cameraController != null) {
      try {
        _cameraController!.stopImageStream();
      } catch (_) {}
    }
    _cameraController?.dispose();
    _slam.removeListener(_onSlamUpdate);
    super.dispose();
  }

  void _onSlamUpdate() {
    if (mounted) setState(() {});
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
          _startContinuousSampling();
        }
      } else {
        setState(() => _cameraNotice = 'No camera hardware detected. Use simulated sighting below to test localization.');
      }
    } catch (e) {
      setState(() => _cameraNotice = 'Camera standby: $e. You can use simulated sighting below to locate yourself.');
    }
  }

  void _startContinuousSampling() {
    _samplingTimer?.cancel();
    if (_cameraController == null || !_isCameraReady) return;

    try {
      _cameraController!.startImageStream((CameraImage image) {
        if (!mounted || _isProcessingFrame || !_isCameraReady || _cameraController == null) return;
        if (_slam.isSimulationActive) return;

        final now = DateTime.now();
        if (_lastProcessedFrameTime != null &&
            now.difference(_lastProcessedFrameTime!).inMilliseconds < 160) {
          return;
        }

        _isProcessingFrame = true;
        _lastProcessedFrameTime = now;

        _processStreamFrame(image);
      });
      _isStreaming = true;
    } catch (e) {
      debugPrint('[VisitorLocateMe] Image stream fallback: $e');
      _startFallbackPeriodicSampling();
    }
  }

  Future<void> _processStreamFrame(CameraImage image) async {
    try {
      final plane = image.planes[0];
      final currentFloor = widget.building.getFloorById(widget.activeFloorId) ?? widget.building.floors.first;
      final allLandmarks = <VisualLandmark>[];
      for (final f in widget.building.floors) {
        allLandmarks.addAll(f.landmarks);
      }

      await _slam.processCameraFrameStream(
        yBytes: plane.bytes,
        width: image.width,
        height: image.height,
        bytesPerRow: plane.bytesPerRow,
        landmarksOnFloor: currentFloor.landmarks,
        activeFloorId: widget.activeFloorId,
        allBuildingLandmarks: allLandmarks,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      debugPrint('[VisitorLocateMe] stream frame drop: $e');
    } finally {
      if (mounted) _isProcessingFrame = false;
    }
  }

  void _startFallbackPeriodicSampling() {
    _samplingTimer?.cancel();
    _samplingTimer = Timer.periodic(const Duration(milliseconds: 550), (_) async {
      if (!mounted || _isProcessingFrame || !_isCameraReady || _cameraController == null) return;
      if (_slam.isSimulationActive) return;

      _isProcessingFrame = true;
      try {
        final photo = await _cameraController!.takePicture();
        final bytes = await photo.readAsBytes();

        final currentFloor = widget.building.getFloorById(widget.activeFloorId) ?? widget.building.floors.first;
        final allLandmarks = <VisualLandmark>[];
        for (final f in widget.building.floors) {
          allLandmarks.addAll(f.landmarks);
        }

        await _slam.processCameraFrame(
          frameBytes: bytes,
          landmarksOnFloor: currentFloor.landmarks,
          activeFloorId: widget.activeFloorId,
          allBuildingLandmarks: allLandmarks,
        );
      } catch (e) {
        debugPrint('[VisitorLocateMe] frame drop: $e');
      } finally {
        if (mounted) _isProcessingFrame = false;
      }
    });
  }

  void _simulateSighting(VisualLandmark landmark) {
    _slam.relocalizeWithLandmark(landmark);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF065F46),
        content: Text('📍 Position calibrated to "${landmark.name}" via OpenCV'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final conf = _slam.confidenceLevel;
    final lastLm = _slam.lastConfirmedLandmark;
    final floorName = lastLm != null ? (widget.building.getFloorById(lastLm.floorId)?.name ?? lastLm.floorId) : null;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF10172A),
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Locate Me via Camera', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            Text('Point camera at door signs or elevators to find your location', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 1. Camera Viewfinder with Target Reticle
            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_isCameraReady && _cameraController != null)
                    CameraPreview(_cameraController!)
                  else
                    Container(
                      color: const Color(0xFF131D33),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.camera_alt_outlined, size: 48, color: Color(0xFF64748B)),
                              const SizedBox(height: 12),
                              Text(
                                _cameraNotice ?? 'Camera standby mode',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('Retry Camera'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _initCamera,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Top Scanning Indicator
                  Positioned(
                    top: 12,
                    left: 14,
                    right: 14,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: conf.isConfirmed ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              conf.isConfirmed
                                  ? '✓ Landmark Recognized (${(_slam.confidenceValue * 100).toStringAsFixed(0)}% confidence)'
                                  : 'Scanning live frames with OpenCV...',
                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Scanning Reticle Box
                  Center(
                    child: Container(
                      width: 200,
                      height: 200,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: conf.isConfirmed ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
                          width: 2.5,
                        ),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: (conf.isConfirmed ? const Color(0xFF10B981) : const Color(0xFF38BDF8)).withValues(alpha: 0.2),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Align door plate or sign inside box',
                            style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 2. Localization Status & Action Card
            Expanded(
              flex: 4,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  color: Color(0xFF10172A),
                  border: Border(top: BorderSide(color: Color(0xFF1E293B))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Result banner
                    if (conf.isConfirmed && lastLm != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF064E3B),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF10B981)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.verified_rounded, color: Color(0xFF34D399), size: 28),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Located: ${lastLm.name}',
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                  Text(
                                    '${floorName ?? "Building Floor"} • Position Confirmed',
                                    style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF10B981),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => widget.onNavigateFromLandmark(lastLm),
                              child: const Text('Navigate', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: Color(0xFF38BDF8), size: 18),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Pan camera slowly across room doors, entrance signs, or elevator walls.',
                                style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    // Quick simulated sighting options for testing in classrooms/emulators
                    const Text(
                      'Simulate Sighting (Tap to test localization):',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView(
                        children: widget.building.floors.expand((f) => f.landmarks).map((lm) {
                          final fName = widget.building.getFloorById(lm.floorId)?.name ?? lm.floorId;
                          final isSelected = lastLm?.id == lm.id;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: ListTile(
                              dense: true,
                              tileColor: isSelected ? const Color(0xFF1E3A8A) : const Color(0xFF131D33),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                                side: BorderSide(color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF1E293B)),
                              ),
                              leading: Icon(
                                isSelected ? Icons.check_circle_rounded : Icons.location_on_rounded,
                                color: isSelected ? const Color(0xFF34D399) : const Color(0xFF60A5FA),
                                size: 18,
                              ),
                              title: Text(lm.name, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                              subtitle: Text('$fName • Landmark Anchor', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                              trailing: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                onPressed: () => _simulateSighting(lm),
                                child: const Text('Test', style: TextStyle(fontSize: 10)),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
