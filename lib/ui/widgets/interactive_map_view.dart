import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../models/building.dart';
import '../../models/nav_route.dart';
import '../../models/visual_slam_state.dart';
import '../theme/app_colors.dart';
import 'floor_map_painter.dart';
import 'isometric_projection.dart';

/// Interactive 2D & 2.5D Isometric floor map widget supporting smooth zoom, pan,
/// seamless 2D/3D perspective toggle, adaptive scale, and coordinate inspection.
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
  final bool? isVisitorMode;
  final Function(Room room)? onRoomTap;
  final Function(VisualLandmark landmark)? onLandmarkTap;
  final Function(Offset coordinate)? onTapCoordinate;
  final bool initial3dMode;
  final ValueChanged<bool>? onProjectionModeChanged;
  final ValueChanged<String>? onFloorChanged;
  final bool isCompactPip;
  final bool followUserPose;
  final bool isPoseStaleOrLost;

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
    this.isVisitorMode,
    this.onRoomTap,
    this.onLandmarkTap,
    this.onTapCoordinate,
    this.initial3dMode = true,
    this.onProjectionModeChanged,
    this.onFloorChanged,
    this.isCompactPip = false,
    this.followUserPose = false,
    this.isPoseStaleOrLost = false,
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
  Size? _lastViewportSize;
  bool _hasAutoFitted = false;
  late bool _is3dMode;

  @override
  void initState() {
    super.initState();
    _is3dMode = widget.initial3dMode;
    _loadFloorImage();
    _transformController.addListener(_onTransformChanged);
  }

  void _onTransformChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant InteractiveMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final floorChanged = oldWidget.floor.id != widget.floor.id;
    final imageChanged = oldWidget.floor.mapImagePath != widget.floor.mapImagePath ||
        oldWidget.floor.mapImageUrl != widget.floor.mapImageUrl ||
        floorChanged;
    if (imageChanged) {
      _loadFloorImage();
    }
    if (floorChanged || oldWidget.route != widget.route) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitToViewport();
      });
    } else if ((widget.isCompactPip || widget.followUserPose) &&
        widget.userPose != null &&
        widget.userPose!.floorId == widget.floor.id &&
        (oldWidget.userPose?.x != widget.userPose?.x ||
            oldWidget.userPose?.y != widget.userPose?.y ||
            oldWidget.userPose?.floorId != widget.userPose?.floorId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _centerOnUserPose(widget.userPose!);
      });
    }
  }

  void _toggle3dMode() {
    setState(() {
      _is3dMode = !_is3dMode;
    });
    widget.onProjectionModeChanged?.call(_is3dMode);
    _fitToViewport();
  }

  Offset _getEffectiveMapPosition(double x, double y, [double z = 0.0]) {
    if (_is3dMode) {
      final iso = IsometricProjection(
        canvasWidth: widget.floor.width,
        canvasHeight: widget.floor.height,
      );
      return iso.project(x, y, z);
    }
    return Offset(x, y);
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
        if (path.startsWith('assets/')) {
          final data = await rootBundle.load(path);
          bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        } else {
          final f = File(path);
          if (await f.exists()) {
            bytes = await f.readAsBytes();
          }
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
    _transformController.removeListener(_onTransformChanged);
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

  void _fitToViewport([Size? viewport]) {
    final vp = viewport ?? _lastViewportSize;
    if (vp == null || vp.width <= 0 || vp.height <= 0) {
      _transformController.value = Matrix4.identity();
      return;
    }
    _lastViewportSize = vp;

    // 0. If following user pose (compact PIP camera map or live follow mode), center directly on live pose
    if ((widget.isCompactPip || widget.followUserPose) &&
        widget.userPose != null &&
        widget.userPose!.floorId == widget.floor.id) {
      final pose = widget.userPose!;
      final posePt = _getEffectiveMapPosition(
        pose.x,
        pose.y,
        _is3dMode ? IsometricProjection.renderingUserElevation : 0.0,
      );
      final scale = (vp.width / (widget.isCompactPip ? 155.0 : 340.0)).clamp(0.45, 1.5);
      final dx = (vp.width / 2) - (posePt.dx * scale);
      final dy = (vp.height / 2) - (posePt.dy * scale);
      _transformController.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
      return;
    }

    // 1. If an active route is present, frame the route bounding box with padding
    if (widget.route != null && widget.route!.nodes.isNotEmpty) {
      final floorNodes = widget.route!.nodes.where((n) => n.floorId == widget.floor.id).toList();
      if (floorNodes.isNotEmpty) {
        final firstPt = _getEffectiveMapPosition(
          floorNodes.first.x,
          floorNodes.first.y,
          _is3dMode ? IsometricProjection.renderingRouteElevation : 0.0,
        );
        double minX = firstPt.dx;
        double maxX = firstPt.dx;
        double minY = firstPt.dy;
        double maxY = firstPt.dy;
        for (final n in floorNodes) {
          final pt = _getEffectiveMapPosition(
            n.x,
            n.y,
            _is3dMode ? IsometricProjection.renderingRouteElevation : 0.0,
          );
          minX = math.min(minX, pt.dx);
          maxX = math.max(maxX, pt.dx);
          minY = math.min(minY, pt.dy);
          maxY = math.max(maxY, pt.dy);
        }
        if (widget.userPose != null && widget.userPose!.floorId == widget.floor.id) {
          final uPt = _getEffectiveMapPosition(
            widget.userPose!.x,
            widget.userPose!.y,
            _is3dMode ? IsometricProjection.renderingUserElevation : 0.0,
          );
          minX = math.min(minX, uPt.dx);
          maxX = math.max(maxX, uPt.dx);
          minY = math.min(minY, uPt.dy);
          maxY = math.max(maxY, uPt.dy);
        }
        if (widget.targetDestination != null && widget.targetDestination!.floorId == widget.floor.id) {
          final tPt = _getEffectiveMapPosition(
            widget.targetDestination!.x,
            widget.targetDestination!.y,
            _is3dMode ? IsometricProjection.renderingWallExtrusion : 0.0,
          );
          minX = math.min(minX, tPt.dx);
          maxX = math.max(maxX, tPt.dx);
          minY = math.min(minY, tPt.dy);
          maxY = math.max(maxY, tPt.dy);
        }
        final pad = _is3dMode ? 85.0 : 65.0;
        final bboxW = math.max(maxX - minX + (pad * 2), 220.0);
        final bboxH = math.max(maxY - minY + (pad * 2), 260.0);
        final scale = (math.min(vp.width / bboxW, vp.height / bboxH) * 0.96).clamp(0.40, 1.8);
        final centerX = (minX + maxX) / 2;
        final centerY = (minY + maxY) / 2;
        final dx = (vp.width / 2) - (centerX * scale);
        final dy = (vp.height / 2) - (centerY * scale);
        _transformController.value = Matrix4.identity()
          ..translateByDouble(dx, dy, 0.0, 1.0)
          ..scaleByDouble(scale, scale, 1.0, 1.0);
        return;
      }
    }

    // 2. If user pose is present on this floor (without route), center on user pose FIRST
    if (widget.userPose != null && widget.userPose!.floorId == widget.floor.id) {
      final pose = widget.userPose!;
      final posePt = _getEffectiveMapPosition(
        pose.x,
        pose.y,
        _is3dMode ? IsometricProjection.renderingUserElevation : 0.0,
      );
      final scale = (vp.width / 440.0).clamp(0.55, 1.3);
      final dx = (vp.width / 2) - (posePt.dx * scale);
      final dy = (vp.height / 2) - (posePt.dy * scale);
      _transformController.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
      return;
    }

    // 3. If a target destination is selected, center on it at a comfortable zoom
    if (widget.targetDestination != null && widget.targetDestination!.floorId == widget.floor.id) {
      final dest = widget.targetDestination!;
      final destPt = _getEffectiveMapPosition(
        dest.x,
        dest.y,
        _is3dMode ? IsometricProjection.renderingWallExtrusion : 0.0,
      );
      final scale = (vp.width / 480.0).clamp(0.65, 1.2);
      final dx = (vp.width / 2) - (destPt.dx * scale);
      final dy = (vp.height / 2) - (destPt.dy * scale);
      _transformController.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
      return;
    }

    // 4. Default: Fit building to viewport
    if (_is3dMode) {
      final iso = IsometricProjection(
        canvasWidth: widget.floor.width,
        canvasHeight: widget.floor.height,
      );
      final p0 = iso.project(0, 0, 0);
      final p1 = iso.project(widget.floor.width, 0, 0);
      final p2 = iso.project(widget.floor.width, widget.floor.height, 0);
      final p3 = iso.project(0, widget.floor.height, 0);

      final minX = math.min(math.min(p0.dx, p1.dx), math.min(p2.dx, p3.dx));
      final maxX = math.max(math.max(p0.dx, p1.dx), math.max(p2.dx, p3.dx));
      final minY = math.min(math.min(p0.dy, p1.dy), math.min(p2.dy, p3.dy)) - IsometricProjection.renderingWallExtrusion;
      final maxY = math.max(math.max(p0.dy, p1.dy), math.max(p2.dy, p3.dy)) + IsometricProjection.renderingSlabThickness;

      final slabW = maxX - minX + 40.0;
      final slabH = maxY - minY + 40.0;
      final scale = (math.min(vp.width / slabW, vp.height / slabH) * 0.95).clamp(0.40, 1.5);
      final centerX = (minX + maxX) / 2.0;
      final centerY = (minY + maxY) / 2.0;
      final dx = (vp.width / 2) - (centerX * scale);
      final dy = (vp.height / 2) - (centerY * scale);
      _transformController.value = Matrix4.identity()
        ..translateByDouble(dx, dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0);
      return;
    }

    final scale = (vp.width / widget.floor.width * 0.98).clamp(0.35, 1.5);
    final dx = (vp.width - widget.floor.width * scale) / 2;
    const dy = 16.0;
    _transformController.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);
  }

  void _resetZoom() {
    _fitToViewport();
  }

  void _centerOnUserPose(UserPose pose) {
    final vp = _lastViewportSize;
    if (vp == null || vp.width <= 0 || vp.height <= 0) return;
    final minScale = widget.isCompactPip ? 0.65 : 0.45;
    final scale = _transformController.value.getMaxScaleOnAxis().clamp(minScale, 2.5);
    final targetPt = _getEffectiveMapPosition(
      pose.x,
      pose.y,
      _is3dMode ? IsometricProjection.renderingUserElevation : 0.0,
    );
    final dx = (vp.width / 2) - (targetPt.dx * scale);
    final dy = (vp.height / 2) - (targetPt.dy * scale);
    _transformController.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);
  }

  void _handleTapUp(TapUpDetails details) {
    final invertedMatrix = Matrix4.tryInvert(_transformController.value);
    if (invertedMatrix == null) return;

    final transformed =
        MatrixUtils.transformPoint(invertedMatrix, details.localPosition);

    if (!_is3dMode) {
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
      return;
    }

    // 3D Isometric Hit Testing
    final iso = IsometricProjection(
      canvasWidth: widget.floor.width,
      canvasHeight: widget.floor.height,
    );

    // Unproject to floor plane (z = 0)
    final unprojectedFloor = iso.unproject(transformed.dx, transformed.dy, 0.0);

    // 1. Notify coordinate tap (with verified 2D floor coordinates)
    if (widget.onTapCoordinate != null) {
      widget.onTapCoordinate!(unprojectedFloor);
    }

    // 2. Check tap on landmark in 3D
    if (widget.onLandmarkTap != null) {
      for (final lm in widget.floor.landmarks) {
        final lmPt = iso.project(lm.x, lm.y, 0.0);
        if ((lmPt - transformed).distance < 24.0) {
          widget.onLandmarkTap!(lm);
          return;
        }
      }
    }

    // 3. Check tap on extruded 3D room blocks
    if (widget.onRoomTap != null) {
      const wallH = IsometricProjection.renderingWallExtrusion;
      final sortedRooms = List<Room>.from(widget.floor.rooms)
        ..sort((a, b) => (b.x + b.y).compareTo(a.x + a.y));

      for (final room in sortedRooms) {
        final rx = room.x;
        final ry = room.y;
        final rw = room.width;
        final rh = room.height;

        // Top Roof Polygon
        final t0 = iso.project(rx, ry, wallH);
        final t1 = iso.project(rx + rw, ry, wallH);
        final t2 = iso.project(rx + rw, ry + rh, wallH);
        final t3 = iso.project(rx, ry + rh, wallH);
        final roof = Path()
          ..moveTo(t0.dx, t0.dy)
          ..lineTo(t1.dx, t1.dy)
          ..lineTo(t2.dx, t2.dy)
          ..lineTo(t3.dx, t3.dy)
          ..close();

        // South Wall Polygon
        final b2 = iso.project(rx + rw, ry + rh, 0);
        final b3 = iso.project(rx, ry + rh, 0);
        final southWall = Path()
          ..moveTo(b3.dx, b3.dy)
          ..lineTo(b2.dx, b2.dy)
          ..lineTo(t2.dx, t2.dy)
          ..lineTo(t3.dx, t3.dy)
          ..close();

        // East Wall Polygon
        final b1 = iso.project(rx + rw, ry, 0);
        final eastWall = Path()
          ..moveTo(b1.dx, b1.dy)
          ..lineTo(b2.dx, b2.dy)
          ..lineTo(t2.dx, t2.dy)
          ..lineTo(t1.dx, t1.dy)
          ..close();

        if (roof.contains(transformed) ||
            southWall.contains(transformed) ||
            eastWall.contains(transformed) ||
            room.rect.contains(unprojectedFloor)) {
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

    final currentScale = _transformController.value.getMaxScaleOnAxis();

    return Stack(
      children: [
        // Interactive map canvas
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth > 0 && constraints.maxHeight > 0) {
                final vp = Size(constraints.maxWidth, constraints.maxHeight);
                if (!_hasAutoFitted || _lastViewportSize != vp) {
                  _lastViewportSize = vp;
                  _hasAutoFitted = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fitToViewport(vp);
                  });
                }
              }
              return GestureDetector(
                onTapUp: _handleTapUp,
                child: InteractiveViewer(
                  transformationController: _transformController,
                  boundaryMargin: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
                  minScale: 0.1,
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
                        isVisitorMode: widget.isVisitorMode ?? !widget.showCorridorNetwork,
                        backgroundImage: _floorImage,
                        zoomScale: currentScale,
                        is3dIsometric: _is3dMode,
                        isPoseStaleOrLost: widget.isPoseStaleOrLost,
                        isCompactPip: widget.isCompactPip,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        if (widget.isCompactPip && widget.isPoseStaleOrLost)
          Positioned(
            top: 4,
            left: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xCC78350F),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFFF59E0B), width: 0.8),
              ),
              child: const Text(
                'RELOCALIZING',
                style: TextStyle(color: Color(0xFFFDE68A), fontSize: 8, fontWeight: FontWeight.bold),
              ),
            ),
          ),

        if (!widget.isCompactPip) ...[
        // Top-Left Control Row: 2D/3D ISO Toggle and Floor Selector
        Positioned(
          top: 10,
          left: 12,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Segmented 2D / 3D ISO Toggle Pill in Dark Theme
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: const Color(0xF2141D26),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF263342)),
                  boxShadow: const [
                    BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 2)),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildModeToggleSegment(
                      label: '2D',
                      icon: Icons.map_outlined,
                      isActive: !_is3dMode,
                      onTap: () {
                        if (_is3dMode) {
                          _toggle3dMode();
                        }
                      },
                    ),
                    const SizedBox(width: 2),
                    _buildModeToggleSegment(
                      label: '3D ISO',
                      icon: Icons.view_in_ar_rounded,
                      isActive: _is3dMode,
                      onTap: () {
                        if (!_is3dMode) {
                          _toggle3dMode();
                        }
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Floor Level Badge with Floor 1 Switching
              _buildFloorBadge(context),
            ],
          ),
        ),

        // North Compass Orientation Badge in Dark Theme
        Positioned(
          top: 10,
          right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xF2141D26),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF263342)),
              boxShadow: const [
                BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2)),
              ],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.navigation_rounded, color: Color(0xFFEF4444), size: 13),
                SizedBox(width: 4),
                Text(
                  'N',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),

        // Floating Zoom, Locate, and Reset Controls
        Positioned(
          right: 14,
          bottom: 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (effectivePose != null && effectivePose.floorId == widget.floor.id) ...[
                _buildControlBtn(
                  icon: Icons.my_location_rounded,
                  tooltip: 'Center on My Location',
                  iconColor: const Color(0xFF00E5FF),
                  bgColor: const Color(0xFF0F172A),
                  onPressed: () => _centerOnUserPose(effectivePose!),
                ),
                const SizedBox(height: 8),
              ],
              _buildControlBtn(
                icon: _is3dMode ? Icons.view_in_ar_rounded : Icons.map_outlined,
                tooltip: _is3dMode ? 'Switch to 2D Blueprint' : 'Switch to 3D Isometric',
                iconColor: _is3dMode ? AppColors.emerald : AppColors.textPrimary,
                bgColor: _is3dMode ? const Color(0xFF0F172A) : AppColors.surfaceElevated,
                onPressed: _toggle3dMode,
              ),
              const SizedBox(height: 8),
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
      ],
    );
  }

  Widget _buildModeToggleSegment({
    required String label,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isActive ? AppColors.emerald.withValues(alpha: 0.15) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isActive ? AppColors.emerald : Colors.transparent,
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: isActive ? AppColors.emerald : const Color(0xFF64748B),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: isActive ? AppColors.emerald : AppColors.textSecondary,
                fontSize: 11,
                fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloorBadge(BuildContext context) {
    final isFloor1 = widget.floor.id.contains('1');
    return GestureDetector(
      onTap: () => _showFloorSelectionDialog(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xF2141D26),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFF263342)),
          boxShadow: const [
            BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.layers_rounded,
              color: isFloor1 ? AppColors.teal : AppColors.emerald,
              size: 14,
            ),
            const SizedBox(width: 5),
            Text(
              isFloor1 ? 'Floor 1' : 'Floor 0',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B), size: 14),
          ],
        ),
      ),
    );
  }

  void _showFloorSelectionDialog(BuildContext context) {
    final currentIsFloor1 = widget.floor.id.contains('1');
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.layers_rounded, color: AppColors.emerald, size: 20),
                    const SizedBox(width: 10),
                    const Text(
                      'Select Floor Level',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Floor 0 Option (Active & Verified)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (currentIsFloor1) {
                      widget.onFloorChanged?.call('floor_g');
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: !currentIsFloor1 ? const Color(0x2210B981) : const Color(0xFF1C2532),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: !currentIsFloor1 ? AppColors.emerald : const Color(0xFF263342),
                        width: !currentIsFloor1 ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          !currentIsFloor1 ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          color: !currentIsFloor1 ? AppColors.emerald : const Color(0xFF94A3B8),
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Floor 0 — Ground Level',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Active & verified navigation map',
                                style: TextStyle(color: AppColors.emeraldLight, fontSize: 12, fontWeight: FontWeight.w500),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                // Floor 1 Option (Verified Staircase & Corridor Support)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!currentIsFloor1) {
                      widget.onFloorChanged?.call('floor_1');
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: currentIsFloor1 ? const Color(0x220D9488) : const Color(0xFF1C2532),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: currentIsFloor1 ? AppColors.teal : const Color(0xFF263342),
                        width: currentIsFloor1 ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          currentIsFloor1 ? Icons.check_circle_rounded : Icons.stairs_rounded,
                          color: currentIsFloor1 ? AppColors.teal : const Color(0xFF64748B),
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    'Floor 1 — Upper Level',
                                    style: TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0x19059669),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: const Text(
                                      '✓ Downstairs Verified',
                                      style: TextStyle(
                                        color: AppColors.emeraldDark,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Connected via Auditorium-side Staircase (Downstairs). Left stairs unconfirmed.',
                                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                              ),
                            ],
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
      },
    );
  }

  Widget _buildControlBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color iconColor = AppColors.textPrimary,
    Color bgColor = AppColors.surfaceElevated,
  }) {
    return Material(
      color: bgColor,
      shape: const CircleBorder(),
      elevation: 4,
      shadowColor: Colors.black38,
      child: IconButton(
        icon: Icon(icon, color: iconColor, size: 20),
        tooltip: tooltip,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 42, height: 42),
        padding: EdgeInsets.zero,
      ),
    );
  }
}
