import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../models/building.dart';
import '../../models/nav_route.dart';
import '../../models/visual_slam_state.dart';
import 'floor_map_painter.dart';

/// Interactive 2D floor map widget supporting smooth zoom, pan, and coordinate inspection.
class InteractiveMapView extends StatefulWidget {
  final Floor floor;
  final NavRoute? route;
  final UserPose? userPose;
  final dynamic currentPose;
  final Destination? startDestination;
  final Destination? targetDestination;
  final String? matchedLandmarkId;
  final bool showLandmarks;
  final bool showCorridorNetwork;
  final bool showLidarOverlay;
  final Function(Room room)? onRoomTap;
  final Function(VisualLandmark landmark)? onLandmarkTap;
  final Function(Offset coordinate)? onTapCoordinate;

  const InteractiveMapView({
    super.key,
    required this.floor,
    this.route,
    this.userPose,
    this.currentPose,
    this.startDestination,
    this.targetDestination,
    this.matchedLandmarkId,
    this.showLandmarks = true,
    this.showCorridorNetwork = false,
    this.showLidarOverlay = false,
    this.onRoomTap,
    this.onLandmarkTap,
    this.onTapCoordinate,
  });

  @override
  State<InteractiveMapView> createState() => _InteractiveMapViewState();
}

class _InteractiveMapViewState extends State<InteractiveMapView> {
  final TransformationController _transformController =
      TransformationController();

  ui.Image? _floorImage;
  String? _loadedImagePath;
  String? _loadedImageUrl;

  @override
  void initState() {
    super.initState();
    _loadFloorImage();
  }

  @override
  void didUpdateWidget(covariant InteractiveMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.floor.mapImagePath != widget.floor.mapImagePath ||
        oldWidget.floor.mapImageUrl != widget.floor.mapImageUrl ||
        oldWidget.floor.id != widget.floor.id) {
      _loadFloorImage();
    }
  }

  Future<void> _loadFloorImage() async {
    final path = widget.floor.mapImagePath;
    final url = widget.floor.mapImageUrl;

    if (path == null && url == null) {
      if (_floorImage != null && mounted) {
        setState(() => _floorImage = null);
      }
      return;
    }

    if (path != null && path == _loadedImagePath && _floorImage != null) return;
    if (url != null && url == _loadedImageUrl && _floorImage != null) return;

    try {
      Uint8List? bytes;
      if (path != null) {
        final f = File(path);
        if (await f.exists()) {
          bytes = await f.readAsBytes();
        }
      }
      if (bytes == null && url != null && url.isNotEmpty) {
        final res = await http.get(Uri.parse(url));
        if (res.statusCode == 200) {
          bytes = res.bodyBytes;
        }
      }
      if (bytes != null && mounted) {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        if (mounted) {
          setState(() {
            _floorImage = frame.image;
            _loadedImagePath = path;
            _loadedImageUrl = url;
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  void _zoomIn() {
    final matrix = _transformController.value.clone();
    matrix.scaleByDouble(1.25, 1.25, 1.0, 1.0);
    _transformController.value = matrix;
  }

  void _zoomOut() {
    final matrix = _transformController.value.clone();
    matrix.scaleByDouble(0.8, 0.8, 1.0, 1.0);
    _transformController.value = matrix;
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  void _handleTapUp(TapUpDetails details) {
    final invertedMatrix = Matrix4.tryInvert(_transformController.value);
    if (invertedMatrix == null) return;

    final transformed =
        MatrixUtils.transformPoint(invertedMatrix, details.localPosition);

    // 1. Notify coordinate tap (for map editor)
    if (widget.onTapCoordinate != null) {
      widget.onTapCoordinate!(transformed);
    }

    // 2. Check tap on landmark
    if (widget.onLandmarkTap != null) {
      for (final lm in widget.floor.landmarks) {
        if ((Offset(lm.x, lm.y) - transformed).distance < 16.0) {
          widget.onLandmarkTap!(lm);
          return;
        }
      }
    }

    // 3. Check tap on room
    if (widget.onRoomTap != null) {
      for (final room in widget.floor.rooms) {
        if (room.rect.contains(transformed)) {
          widget.onRoomTap!(room);
          return;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    UserPose? effectivePose = widget.userPose;
    if (effectivePose == null && widget.currentPose != null) {
      try {
        effectivePose = UserPose(
          x: (widget.currentPose.x as num).toDouble(),
          y: (widget.currentPose.y as num).toDouble(),
          headingRad: (widget.currentPose.theta as num).toDouble(),
          floorId: widget.currentPose.floorId as String,
          timestamp: DateTime.now(),
        );
      } catch (_) {}
    }

    return Stack(
      children: [
        // Interactive map canvas
        Positioned.fill(
          child: GestureDetector(
            onTapUp: _handleTapUp,
            child: InteractiveViewer(
              transformationController: _transformController,
              boundaryMargin: const EdgeInsets.all(120),
              minScale: 0.4,
              maxScale: 4.0,
              constrained: false,
              child: SizedBox(
                width: widget.floor.width,
                height: widget.floor.height,
                child: CustomPaint(
                  size: Size(widget.floor.width, widget.floor.height),
                  painter: FloorMapPainter(
                    floor: widget.floor,
                    route: widget.route,
                    userPose: effectivePose,
                    startDestination: widget.startDestination,
                    targetDestination: widget.targetDestination,
                    matchedLandmarkId: widget.matchedLandmarkId,
                    showLandmarks: widget.showLandmarks,
                    showCorridorNetwork: widget.showCorridorNetwork,
                    backgroundImage: _floorImage,
                  ),
                ),
              ),
            ),
          ),
        ),

        // Floating Zoom and Reset Controls
        Positioned(
          right: 16,
          bottom: 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildControlBtn(
                icon: Icons.add_rounded,
                tooltip: 'Zoom In',
                onPressed: _zoomIn,
              ),
              const SizedBox(height: 8),
              _buildControlBtn(
                icon: Icons.remove_rounded,
                tooltip: 'Zoom Out',
                onPressed: _zoomOut,
              ),
              const SizedBox(height: 8),
              _buildControlBtn(
                icon: Icons.center_focus_strong_rounded,
                tooltip: 'Reset View',
                onPressed: _resetZoom,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildControlBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black26,
      child: IconButton(
        icon: Icon(icon, color: const Color(0xFF1E293B), size: 20),
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 42, height: 42),
        padding: EdgeInsets.zero,
      ),
    );
  }
}
