import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../services/building_repository.dart';
import '../../services/opencv_service.dart';
import '../theme/app_colors.dart';
import '../widgets/interactive_map_view.dart';

/// Screen for capturing building photos via camera, running OpenCV feature extraction,
/// and associating visual landmarks with coordinates on the 2D floor map.
class LandmarkCaptureScreen extends StatefulWidget {
  final Building building;
  final String floorId;

  const LandmarkCaptureScreen({
    super.key,
    required this.building,
    required this.floorId,
  });

  @override
  State<LandmarkCaptureScreen> createState() => _LandmarkCaptureScreenState();
}

class _LandmarkCaptureScreenState extends State<LandmarkCaptureScreen> {
  final OpenCvService _openCvService = OpenCvService.instance;
  final BuildingRepository _repo = BuildingRepository.instance;

  CameraController? _cameraController;
  List<CameraDescription> _availableCameras = [];
  bool _isCameraReady = false;
  bool _isCapturing = false;
  String? _cameraErrorMessage;

  // Captured state
  Uint8List? _capturedImageBytes;
  FeatureExtractionResult? _extractionResult;
  Offset? _selectedMapPosition;
  double _facingAngleDeg = 0.0;
  String _selectedCategory = 'door';
  final TextEditingController _nameController = TextEditingController();

  final List<String> _categories = [
    'door',
    'signboard',
    'entrance',
    'staircase',
    'lift',
    'general',
  ];

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    try {
      _availableCameras = await availableCameras();
      if (_availableCameras.isNotEmpty) {
        final backCamera = _availableCameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => _availableCameras.first,
        );

        _cameraController = CameraController(
          backCamera,
          ResolutionPreset.medium,
          enableAudio: false,
        );

        await _cameraController!.initialize();
        if (mounted) {
          setState(() {
            _isCameraReady = true;
          });
        }
      } else {
        setState(() {
          _cameraErrorMessage = 'No cameras found on this device.';
        });
      }
    } catch (e) {
      setState(() {
        _cameraErrorMessage = 'Camera initialization notice: $e';
      });
    }
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _capturePhoto() async {
    if (_isCapturing) return;
    setState(() => _isCapturing = true);

    try {
      Uint8List imageBytes;
      if (_cameraController != null && _cameraController!.value.isInitialized) {
        final XFile file = await _cameraController!.takePicture();
        imageBytes = await file.readAsBytes();
      } else {
        // Fallback synthetic frame for testing without physical camera
        imageBytes = _generateSyntheticFrame();
      }

      // Run OpenCV feature extraction
      final extraction = await _openCvService.extractFeatures(imageBytes);

      setState(() {
        _capturedImageBytes = imageBytes;
        _extractionResult = extraction;
        _isCapturing = false;
        if (_nameController.text.isEmpty) {
          _nameController.text =
              'Landmark ${_selectedCategory.toUpperCase()} ${(DateTime.now().millisecondsSinceEpoch % 1000)}';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _isCapturing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to capture photo: $e')),
        );
      }
    }
  }

  Uint8List _generateSyntheticFrame() {
    final buffer = Uint8List(320 * 240);
    final rnd = math.Random();
    for (int i = 0; i < buffer.length; i++) {
      buffer[i] = (i % 256) ^ rnd.nextInt(50);
    }
    return buffer;
  }

  void _retakePhoto() {
    setState(() {
      _capturedImageBytes = null;
      _extractionResult = null;
      _selectedMapPosition = null;
    });
  }

  Future<void> _saveLandmark() async {
    if (_extractionResult == null || _selectedMapPosition == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please tap the 2D floor map to set landmark position.'),
          backgroundColor: Colors.amber,
        ),
      );
      return;
    }

    final landmarkId =
        'lm_${widget.floorId}_${DateTime.now().millisecondsSinceEpoch}';
    final landmark = VisualLandmark(
      id: landmarkId,
      name: _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : 'Visual Landmark',
      floorId: widget.floorId,
      x: _selectedMapPosition!.dx,
      y: _selectedMapPosition!.dy,
      facingAngleDeg: _facingAngleDeg,
      descriptorBase64: _extractionResult!.descriptorBase64,
      descriptorRows: _extractionResult!.descriptorRows,
      descriptorCols: _extractionResult!.descriptorCols,
      keypointCount: _extractionResult!.keypointsCount,
      keypoints: _extractionResult!.keypoints,
      category: _selectedCategory,
    );

    await _repo.addVisualLandmark(
      widget.building.id,
      widget.floorId,
      landmark,
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Landmark "${landmark.name}" (${landmark.keypointCount} OpenCV keypoints) saved!'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final floor = widget.building.getFloorById(widget.floorId) ??
        widget.building.floors.first;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Capture Visual Landmark'),
        actions: [
          if (_capturedImageBytes != null && _selectedMapPosition != null)
            TextButton.icon(
              onPressed: _saveLandmark,
              icon: const Icon(Icons.check, color: Colors.white),
              label: const Text('Save', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      body: _capturedImageBytes == null
          ? _buildCameraCaptureView()
          : _buildFeatureAndLocationAssociateView(floor),
    );
  }

  Widget _buildCameraCaptureView() {
    return Stack(
      children: [
        Positioned.fill(
          child: _isCameraReady && _cameraController != null
              ? CameraPreview(_cameraController!)
              : Container(
                  color: const Color(0xFF0F172A),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.camera_alt_outlined,
                              size: 64, color: Colors.blueGrey),
                          const SizedBox(height: 16),
                          Text(
                            _cameraErrorMessage ?? 'Preparing Camera Feed...',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 14),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _capturePhoto,
                            icon: const Icon(Icons.flash_on_rounded),
                            label: const Text('Simulate Landmark Photo'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),

        // Targeting reticle overlay
        Center(
          child: Container(
            width: 220,
            height: 220,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white.withValues(alpha: 0.6), width: 2),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Center(
              child: Icon(Icons.crop_free, size: 48, color: Colors.white70),
            ),
          ),
        ),

        // Bottom control bar
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            color: Colors.black54,
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back, color: Colors.white),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                FloatingActionButton.large(
                  onPressed: _isCapturing ? null : _capturePhoto,
                  backgroundColor: AppColors.primary,
                  child: _isCapturing
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Icon(Icons.camera_alt_rounded, size: 36),
                ),
                IconButton(
                  icon: const Icon(Icons.help_outline_rounded,
                      color: Colors.white),
                  tooltip: 'Mapping Guide',
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Landmark Preparation Guide'),
                        content: const Text(
                          'Point your camera at distinctive indoor visual landmarks: door signs, room entrances, posters, or staircase entrances.\n\nOpenCV will extract ORB keypoints used for real-time localization.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('OK'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeatureAndLocationAssociateView(Floor floor) {
    final extraction = _extractionResult;
    final kpCount = extraction?.keypointsCount ?? 0;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Image preview with OpenCV Feature Keypoints overlay
          Container(
            height: 200,
            width: double.infinity,
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  _capturedImageBytes!,
                  fit: BoxFit.cover,
                ),
                // Feature keypoint overlay visualization
                CustomPaint(
                  painter: _KeypointOverlayPainter(
                    keypoints: extraction?.keypoints ?? const [],
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF10B981)),
                    ),
                    child: Text(
                      'OpenCV: $kpCount keypoints',
                      style: const TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 12,
                  left: 12,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.black54,
                    ),
                    onPressed: _retakePhoto,
                    icon: const Icon(Icons.replay_rounded, size: 16),
                    label: const Text('Retake'),
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Landmark Form Fields
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Landmark Name',
                    hintText: 'e.g. Computer Lab Entrance Door',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.label_rounded),
                  ),
                ),
                const SizedBox(height: 12),

                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _selectedCategory,
                        decoration: const InputDecoration(
                          labelText: 'Category',
                          border: OutlineInputBorder(),
                        ),
                        items: _categories.map((c) {
                          return DropdownMenuItem(
                            value: c,
                            child: Text(c.toUpperCase()),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedCategory = val);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Facing: ${_facingAngleDeg.toStringAsFixed(0)}°',
                              style: const TextStyle(fontSize: 12)),
                          Slider(
                            value: _facingAngleDeg,
                            min: 0,
                            max: 360,
                            divisions: 24,
                            label: '${_facingAngleDeg.toStringAsFixed(0)}°',
                            onChanged: (v) => setState(() => _facingAngleDeg = v),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Floor Map Position Picker
                const Text(
                  'Tap on the 2D Floor Map to Link Position:',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: Color(0xFF1E293B),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _selectedMapPosition == null
                      ? 'No location selected yet. Tap anywhere inside corridors or room doors.'
                      : 'Selected metric point: (${_selectedMapPosition!.dx.toStringAsFixed(1)}, ${_selectedMapPosition!.dy.toStringAsFixed(1)})',
                  style: TextStyle(
                    color: _selectedMapPosition == null
                        ? Colors.red.shade700
                        : const Color(0xFF10B981),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),

                // Mini Map Viewer
                Container(
                  height: 280,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.blueGrey.shade200),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InteractiveMapView(
                    floor: floor,
                    onTapCoordinate: (coord) {
                      setState(() {
                        _selectedMapPosition = coord;
                      });
                    },
                  ),
                ),

                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1E3A8A),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _selectedMapPosition != null ? _saveLandmark : null,
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Save Landmark to Database'),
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

/// Custom painter rendering extracted OpenCV keypoints onto camera preview.
class _KeypointOverlayPainter extends CustomPainter {
  final List<LandmarkKeypoint> keypoints;

  _KeypointOverlayPainter({required this.keypoints});

  @override
  void paint(Canvas canvas, Size size) {
    final kpPaint = Paint()
      ..color = const Color(0xFF10B981).withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final centerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    for (final kp in keypoints) {
      final pos = Offset(
        kp.x.clamp(0.0, size.width),
        kp.y.clamp(0.0, size.height),
      );
      canvas.drawCircle(pos, (kp.size / 3.0).clamp(3.0, 10.0), kpPaint);
      canvas.drawCircle(pos, 1.5, centerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _KeypointOverlayPainter oldDelegate) => true;
}
