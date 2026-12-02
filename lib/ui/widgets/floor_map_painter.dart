import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/nav_graph.dart';
import '../../models/nav_route.dart';
import '../../models/visual_slam_state.dart';
import '../theme/app_colors.dart';
import 'isometric_projection.dart';

/// CustomPainter rendering 2D indoor maps, rooms, walls, route lines, visual landmarks, and camera pose.
/// Supports both classic 2D blueprint rendering and clean 2.5D Isometric projection.
///
/// Implements strictly screen-sized rendering so that icons, labels, route lines, and navigation cursors
/// NEVER shrink below readable mobile sizes regardless of map scale:
/// - Room/landmark icons: 36 logical pixels diameter with distinct category vector glyphs
/// - Room labels: 15sp bold text with high contrast and dark obsidian pill background
/// - Navigation arrow: 44 logical pixels span with 3D chevron, directional FOV sweep, and "YOU" badge
/// - Active route line: 7.0 logical pixels wide core, dark drop shadow, luminescent cyan halo & beads
/// - Spatial collision avoidance: prioritizes Destination, Start, Route, and User; secondary labels
///   intelligently downgrade to clean 36px icon badges when space is tight, expanding on zoom.
class FloorMapPainter extends CustomPainter {
  final Floor floor;
  final NavRoute? route;
  final UserPose? userPose;
  final Destination? startDestination;
  final Destination? targetDestination;
  final String? matchedLandmarkId;
  final bool showLandmarks;
  final bool showGrid;
  final bool showCorridorNetwork;
  final bool isVisitorMode;
  final String? highlightedNodeId;
  final ui.Image? backgroundImage;
  final double zoomScale;
  final bool is3dIsometric;
  final bool isPoseStaleOrLost;
  final bool isCompactPip;

  FloorMapPainter({
    required this.floor,
    this.route,
    this.userPose,
    this.startDestination,
    this.targetDestination,
    this.matchedLandmarkId,
    this.showLandmarks = true,
    this.showGrid = true,
    this.showCorridorNetwork = false,
    this.isVisitorMode = true,
    this.highlightedNodeId,
    this.backgroundImage,
    this.zoomScale = 1.0,
    this.is3dIsometric = false,
    this.isPoseStaleOrLost = false,
    this.isCompactPip = false,
  });

  /// Scale multiplier that converts logical screen pixels to canvas map units.
  /// Any dimension (px) multiplied by [screenUnit] renders at that EXACT size on the phone screen.
  double get screenUnit {
    final s = zoomScale > 0 ? zoomScale : 1.0;
    return 1.0 / s;
  }

  /// Backward-compatible adaptive scale getter.
  double get adaptiveScale {
    final scale = zoomScale > 0 ? zoomScale : 1.0;
    return (1.0 / math.sqrt(scale)).clamp(0.85, 2.5);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (is3dIsometric) {
      _paint3dIsometric(canvas, size);
      return;
    }

    // 1. Draw floor canvas background
    final bgPaint = Paint()..color = AppColors.mapBackground;
    canvas.drawRect(Rect.fromLTWH(0, 0, floor.width, floor.height), bgPaint);

    // 1b. Draw custom 2D floor map image if present
    if (backgroundImage != null) {
      final src = Rect.fromLTWH(
        0,
        0,
        backgroundImage!.width.toDouble(),
        backgroundImage!.height.toDouble(),
      );
      final dst = Rect.fromLTWH(0, 0, floor.width, floor.height);
      canvas.drawImageRect(backgroundImage!, src, dst, Paint());
    }

    // 2. Draw blueprint metric grid (schematic mode only)
    if (showGrid && backgroundImage == null) {
      _drawMetricGrid(canvas);
    }

    // 3. Draw Rooms & Facilities with category color hierarchy
    _drawRooms(canvas);

    // 4. Draw Architectural Walls
    _drawWalls(canvas);

    // 5. Draw Walkable Corridor Graph Network (if enabled or in map editor)
    if (showCorridorNetwork) {
      _drawCorridorNetwork(canvas);
    }

    // 6. Draw Navigation Route with directional indicators (drawn beneath POI badges & cursor)
    if (route != null) {
      _drawRoute(canvas);
    }

    // 7. Draw Visual Landmarks (diagnostics or active camera match)
    if (showLandmarks) {
      _drawVisualLandmarks(canvas);
    }

    // 8. Draw Confirmed POIs, Facilities, Start & Destination Markers with collision management
    _drawPOIMarkers(canvas);

    // 9. Draw User Camera Position & Heading FOV
    if (userPose != null && userPose!.floorId == floor.id) {
      _drawUserCameraMarker(canvas, userPose!);
    }
  }

  void _drawMetricGrid(Canvas canvas) {
    final gridPaint = Paint()
      ..color = AppColors.mapGridLines
      ..strokeWidth = 1.0;

    const step = 20.0;
    for (double x = 0; x <= floor.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, floor.height), gridPaint);
    }
    for (double y = 0; y <= floor.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(floor.width, y), gridPaint);
    }
  }

  Color _getRoomCategoryColor(String category, Color defaultColor) {
    switch (category.toLowerCase()) {
      case 'entrance':
        return const Color(0xFF10B981); // Emerald
      case 'washroom':
        return const Color(0xFFEC4899); // Rose
      case 'facility':
        return const Color(0xFF06B6D4); // Cyan
      case 'laboratory':
        return const Color(0xFF6366F1); // Indigo
      case 'classroom':
        return const Color(0xFF3B82F6); // Blue
      case 'office':
        return const Color(0xFF0284C7); // Sky Blue
      case 'staircase':
        return const Color(0xFFF59E0B); // Amber
      case 'lift':
        return const Color(0xFF8B5CF6); // Purple
      default:
        return defaultColor;
    }
  }

  IconData _getCategoryIcon(String category, String name) {
    final cat = category.toLowerCase();
    final n = name.toLowerCase();
    if (cat.contains('entrance') || n.contains('entrance') || n.contains('gate')) {
      return Icons.door_front_door_rounded;
    }
    if (cat.contains('washroom') || cat.contains('toilet') || n.contains('washroom') || n.contains('toilet') || n.contains('restroom')) {
      return Icons.wc_rounded;
    }
    if (cat.contains('stair') || n.contains('stair')) {
      return Icons.stairs_rounded;
    }
    if (cat.contains('lift') || cat.contains('elevator') || n.contains('lift') || n.contains('elevator')) {
      return Icons.elevator_rounded;
    }
    if (cat.contains('lab') || n.contains('lab')) {
      return Icons.science_rounded;
    }
    if (cat.contains('classroom') || n.contains('room') || n.contains('hall') || n.contains('lecture')) {
      return Icons.school_rounded;
    }
    if (cat.contains('office') || n.contains('office') || n.contains('cabin') || n.contains('staff')) {
      return Icons.business_center_rounded;
    }
    if (cat.contains('facility') || n.contains('water') || n.contains('cafe') || n.contains('canteen') || n.contains('reception')) {
      if (n.contains('water')) return Icons.water_drop_rounded;
      if (n.contains('cafe') || n.contains('canteen')) return Icons.local_cafe_rounded;
      if (n.contains('reception')) return Icons.support_agent_rounded;
      return Icons.place_rounded;
    }
    return Icons.place_rounded;
  }

  void _drawIcon(Canvas canvas, IconData icon, Offset center, double size, Color color) {
    final textPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          inherit: false,
          color: color,
          fontSize: size,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    textPainter.paint(
      canvas,
      Offset(center.dx - (textPainter.width / 2), center.dy - (textPainter.height / 2)),
    );
  }

  void _drawRooms(Canvas canvas) {
    final su = screenUnit;

    for (final room in floor.rooms) {
      final rect = room.rect;
      final roomColor = _getRoomCategoryColor(room.category, room.color);
      final fillAlpha = backgroundImage != null ? 0.28 : 0.85;

      final fillPaint = Paint()
        ..color = roomColor.withValues(alpha: fillAlpha)
        ..style = PaintingStyle.fill;

      final roomBorderPaint = Paint()
        ..color = backgroundImage != null
            ? roomColor.withValues(alpha: 0.75)
            : const Color(0xFF64748B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, 2.0 * su);

      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(6 * su));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, roomBorderPaint);

      // Draw Door Opening if no background map
      if (backgroundImage == null) {
        _drawDoor(canvas, room);
      }

      // De-duplicate room labels:
      // If this room has a destination entry, _drawPOIMarkers will draw the single consolidated badge.
      final hasDestination = floor.destinations.any((d) =>
          d.floorId == floor.id &&
          (d.id.toLowerCase() == room.id.toLowerCase() ||
           d.name.toLowerCase() == room.name.toLowerCase()));

      if (!isVisitorMode || !hasDestination) {
        _drawRoomLabel(canvas, room, roomColor);
      }
    }
  }

  void _drawDoor(Canvas canvas, Room room) {
    final doorCenter = room.doorOffset;
    final su = screenUnit;
    final doorClearPaint = Paint()
      ..color = AppColors.mapBackground
      ..strokeWidth = 5.0 * su
      ..strokeCap = StrokeCap.round;

    final doorArcPaint = Paint()
      ..color = AppColors.doorArc
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * su;

    canvas.drawCircle(doorCenter, 5 * su, doorClearPaint);
    canvas.drawArc(
      Rect.fromCircle(center: doorCenter, radius: 10 * su),
      0,
      math.pi / 2,
      false,
      doorArcPaint,
    );
  }

  void _drawRoomLabel(Canvas canvas, Room room, Color roomColor) {
    final center = room.center;
    final su = screenUnit;
    final fontSize = 14.0 * su; // 14sp target on screen

    if (backgroundImage != null) {
      if (room.width >= (40 * su) && room.height >= (24 * su)) {
        final textSpan = TextSpan(
          text: room.name,
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.bold,
          ),
        );
        final tp = TextPainter(
          text: textSpan,
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '...',
        )..layout(maxWidth: math.max(room.width - (8 * su), 100 * su));

        final pillRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(center.dx, center.dy),
            width: tp.width + (14 * su),
            height: tp.height + (8 * su),
          ),
          Radius.circular(6 * su),
        );

        // Soft drop shadow
        canvas.drawRRect(
          pillRect.shift(Offset(1.2 * su, 1.5 * su)),
          Paint()..color = const Color(0x66000000),
        );
        // Dark graphite pill background
        canvas.drawRRect(pillRect, Paint()..color = const Color(0xF2141D26));
        canvas.drawRRect(
          pillRect,
          Paint()
            ..color = roomColor.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * su,
        );
        tp.paint(
          canvas,
          Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
        );
      }
      return;
    }

    _drawText(
      canvas,
      room.name,
      Offset(center.dx, center.dy - 6 * su),
      fontSize: fontSize,
      fontWeight: FontWeight.bold,
      color: AppColors.textPrimary,
    );
    if (room.code.isNotEmpty) {
      _drawText(
        canvas,
        room.code,
        Offset(center.dx, center.dy + 10 * su),
        fontSize: 12.0 * su,
        color: AppColors.textSecondary,
      );
    }
  }

  void _drawWalls(Canvas canvas) {
    final su = screenUnit;
    final wallPaint = Paint()
      ..color = AppColors.wallColor
      ..strokeWidth = math.max(3.0, 4.0 * su)
      ..strokeCap = StrokeCap.square;

    for (final wall in floor.walls) {
      canvas.drawLine(wall.start, wall.end, wallPaint);
    }
  }

  void _drawCorridorNetwork(Canvas canvas) {
    final su = screenUnit;
    final nodeMap = {for (var n in floor.nodes) n.id: n};
    final edgePaint = Paint()
      ..color = Colors.blueGrey.withValues(alpha: 0.35)
      ..strokeWidth = 2.0 * su
      ..style = PaintingStyle.stroke;

    for (final edge in floor.edges) {
      final n1 = nodeMap[edge.from];
      final n2 = nodeMap[edge.to];
      if (n1 != null && n2 != null) {
        canvas.drawLine(Offset(n1.x, n1.y), Offset(n2.x, n2.y), edgePaint);
      }
    }

    final nodePaint = Paint()
      ..color = Colors.blueGrey.shade400
      ..style = PaintingStyle.fill;

    for (final node in floor.nodes) {
      canvas.drawCircle(Offset(node.x, node.y), 4.0 * su, nodePaint);
    }
  }

  void _drawRoute(Canvas canvas) {
    if (route == null || route!.nodes.isEmpty) return;

    final su = screenUnit;

    // 1. Dark outer drop-shadow for high-contrast isolation against any floor plan (14px on screen)
    final routeShadowPaint = Paint()
      ..color = const Color(0xBB000000)
      ..strokeWidth = 14.0 * su
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    // 2. High-visibility luminescent cyan halo (10px on screen)
    final routeHaloPaint = Paint()
      ..color = const Color(0xEE00E5FF)
      ..strokeWidth = 10.0 * su
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    // 3. Bold, deep royal cobalt core (7.0px on screen)
    final routeLinePaint = Paint()
      ..color = const Color(0xFF1D4ED8)
      ..strokeWidth = 7.0 * su
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    // 4. Vibrant electric blue centerline (2.5px on screen)
    final routeCenterlinePaint = Paint()
      ..color = const Color(0xFF60A5FA)
      ..strokeWidth = 2.5 * su
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final nodes = route!.nodes;
    Path? currentPath;

    for (int i = 0; i < nodes.length - 1; i++) {
      final n1 = nodes[i];
      final n2 = nodes[i + 1];

      if (n1.floorId == floor.id && n2.floorId == floor.id) {
        currentPath ??= Path()..moveTo(n1.x, n1.y);
        currentPath.lineTo(n2.x, n2.y);
      } else {
        if (currentPath != null) {
          canvas.drawPath(currentPath, routeShadowPaint);
          canvas.drawPath(currentPath, routeHaloPaint);
          canvas.drawPath(currentPath, routeLinePaint);
          canvas.drawPath(currentPath, routeCenterlinePaint);
          currentPath = null;
        }

        if (n1.floorId == floor.id) {
          _drawTransitionNode(canvas, n1);
        } else if (n2.floorId == floor.id) {
          _drawTransitionNode(canvas, n2);
        }
      }
    }

    if (currentPath != null) {
      canvas.drawPath(currentPath, routeShadowPaint);
      canvas.drawPath(currentPath, routeHaloPaint);
      canvas.drawPath(currentPath, routeLinePaint);
      canvas.drawPath(currentPath, routeCenterlinePaint);
    }

    // Directional breadcrumb beads along the route segments (always screen-sized)
    final beadHalo = Paint()
      ..color = const Color(0xBB000000)
      ..style = PaintingStyle.fill;
    final beadPaint = Paint()
      ..color = const Color(0xFF00E5FF)
      ..style = PaintingStyle.fill;
    final beadCore = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final beadSpacing = 28.0 * su;

    for (int i = 0; i < nodes.length - 1; i++) {
      final n1 = nodes[i];
      final n2 = nodes[i + 1];
      if (n1.floorId != floor.id || n2.floorId != floor.id) continue;

      final dx = n2.x - n1.x;
      final dy = n2.y - n1.y;
      final segLen = math.sqrt(dx * dx + dy * dy);
      if (segLen < 20.0 * su) continue;

      final stepCount = (segLen / beadSpacing).floor();
      final stepDist = segLen / (stepCount + 1);

      for (int s = 1; s <= stepCount; s++) {
        final t = (s * stepDist) / segLen;
        final bx = n1.x + dx * t;
        final by = n1.y + dy * t;
        final bOffset = Offset(bx, by);

        canvas.drawCircle(bOffset, 5.5 * su, beadHalo);
        canvas.drawCircle(bOffset, 4.0 * su, beadPaint);
        canvas.drawCircle(bOffset, 2.0 * su, beadCore);
      }
    }
  }

  void _drawTransitionNode(Canvas canvas, NavNode node) {
    final su = screenUnit;
    final isLift = node.type == NavNodeType.lift;
    final color = isLift ? Colors.purple : Colors.amber.shade800;

    final outerPaint = Paint()
      ..color = color.withValues(alpha: 0.3)
      ..style = PaintingStyle.fill;
    final innerPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawCircle(node.position, 18 * su, outerPaint);
    canvas.drawCircle(node.position, 9 * su, innerPaint);
  }

  void _drawVisualLandmarks(Canvas canvas) {
    final su = screenUnit;

    if (isVisitorMode) {
      if (matchedLandmarkId != null) {
        for (final lm in floor.landmarks) {
          if (lm.id == matchedLandmarkId) {
            final pos = Offset(lm.x, lm.y);
            final glowPaint = Paint()
              ..color = const Color(0xFF10B981).withValues(alpha: 0.35)
              ..style = PaintingStyle.fill;
            canvas.drawCircle(pos, 26 * su, glowPaint);

            final pinBg = Paint()
              ..color = const Color(0xFF10B981)
              ..style = PaintingStyle.fill;
            canvas.drawCircle(pos, 14 * su, pinBg);

            final pinCore = Paint()
              ..color = Colors.white
              ..style = PaintingStyle.fill;
            canvas.drawCircle(pos, 5.5 * su, pinCore);

            _drawPillBadge(
              canvas,
              'Verified Location: ${lm.name}',
              Offset(pos.dx, pos.dy - 28 * su),
              badgeColor: const Color(0xFF064E3B),
              borderColor: const Color(0xFF34D399),
              textColor: const Color(0xFF6EE7B7),
              fontSize: 14.0 * su,
              fontWeight: FontWeight.bold,
            );
            break;
          }
        }
      }
      return;
    }

    // Admin / Diagnostics mode
    for (final lm in floor.landmarks) {
      final isMatched = lm.id == matchedLandmarkId;
      final pos = Offset(lm.x, lm.y);

      if (isMatched) {
        final glowPaint = Paint()
          ..color = const Color(0xFF10B981).withValues(alpha: 0.35)
          ..style = PaintingStyle.fill;
        canvas.drawCircle(pos, 24 * su, glowPaint);
        final ringPaint = Paint()
          ..color = const Color(0xFF10B981)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * su;
        canvas.drawCircle(pos, 16 * su, ringPaint);
      }

      final pinBg = Paint()
        ..color = isMatched ? const Color(0xFF10B981) : const Color(0xFF0284C7)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 10 * su, pinBg);

      final pinCore = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 4.0 * su, pinCore);

      final labelColor = isMatched ? const Color(0xFF047857) : const Color(0xFF0369A1);
      _drawText(
        canvas,
        '${lm.name} [${lm.keypointCount} pts]',
        Offset(pos.dx, pos.dy + 16 * su),
        fontSize: 12.0 * su,
        fontWeight: FontWeight.w600,
        color: labelColor,
      );
    }
  }

  void _drawPOIMarkers(Canvas canvas) {
    final su = screenUnit;

    // Track occupied screen-space bounds to prevent overlapping labels and icons
    final List<Rect> occupiedBounds = [];

    // Helper: checks collision with existing elements (with safety margin)
    bool canFitRect(Rect candidate, {double margin = 4.0}) {
      final expanded = candidate.inflate(margin * su);
      for (final r in occupiedBounds) {
        if (expanded.overlaps(r)) return false;
      }
      return true;
    }

    // 0. Pre-reserve space for User Location if active
    if (userPose != null && userPose!.floorId == floor.id) {
      final userCenter = Offset(userPose!.x, userPose!.y);
      occupiedBounds.add(Rect.fromCircle(center: userCenter, radius: 24.0 * su));
      occupiedBounds.add(Rect.fromCenter(
        center: Offset(userCenter.dx, userCenter.dy - 38.0 * su),
        width: 60.0 * su,
        height: 24.0 * su,
      ));
    }

    // 1. High-Priority: Active DESTINATION / GOAL Marker (always drawn full size)
    if (targetDestination != null && targetDestination!.floorId == floor.id) {
      final pos = targetDestination!.offset;
      const goalColor = Color(0xFFEF4444); // Crimson red

      // 72px diameter pulse waves
      canvas.drawCircle(
        pos,
        36.0 * su,
        Paint()..color = goalColor.withValues(alpha: 0.30),
      );
      canvas.drawCircle(
        pos,
        25.0 * su,
        Paint()
          ..color = goalColor.withValues(alpha: 0.70)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0 * su,
      );
      // 36px diameter core disc
      canvas.drawCircle(pos, 18.0 * su, Paint()..color = goalColor);
      canvas.drawCircle(
        pos,
        18.0 * su,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * su,
      );
      _drawIcon(canvas, Icons.location_on_rounded, pos, 22.0 * su, Colors.white);

      final badgeCenter = Offset(pos.dx, pos.dy - 32.0 * su);
      final destBadgeRect = _drawPillBadge(
        canvas,
        'DESTINATION: ${targetDestination!.name}',
        badgeCenter,
        badgeColor: const Color(0xFF7F1D1D),
        borderColor: const Color(0xFFF87171),
        textColor: Colors.white,
        fontSize: 15.0 * su, // 15sp target on screen
        fontWeight: FontWeight.bold,
      );

      occupiedBounds.add(Rect.fromCircle(center: pos, radius: 22.0 * su));
      occupiedBounds.add(destBadgeRect);
    }

    // 2. High-Priority: Active START Marker (always drawn full size)
    if (startDestination != null && startDestination!.floorId == floor.id) {
      final pos = startDestination!.offset;
      const startColor = Color(0xFF10B981); // Emerald

      canvas.drawCircle(
        pos,
        34.0 * su,
        Paint()..color = startColor.withValues(alpha: 0.25),
      );
      canvas.drawCircle(
        pos,
        23.0 * su,
        Paint()
          ..color = startColor.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8 * su,
      );
      // 34px diameter core disc
      canvas.drawCircle(pos, 17.0 * su, Paint()..color = startColor);
      canvas.drawCircle(
        pos,
        17.0 * su,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * su,
      );
      _drawIcon(canvas, Icons.flag_rounded, pos, 20.0 * su, Colors.white);

      final badgeCenter = Offset(pos.dx, pos.dy - 30.0 * su);
      final startBadgeRect = _drawPillBadge(
        canvas,
        'START: ${startDestination!.name}',
        badgeCenter,
        badgeColor: const Color(0xFF064E3B),
        borderColor: const Color(0xFF34D399),
        textColor: Colors.white,
        fontSize: 15.0 * su, // 15sp target on screen
        fontWeight: FontWeight.bold,
      );

      occupiedBounds.add(Rect.fromCircle(center: pos, radius: 20.0 * su));
      occupiedBounds.add(startBadgeRect);
    }

    // 3. Process All Other Confirmed Facilities & Destinations
    // Sort destinations: if a route is active, prioritize destinations on/near the route
    final otherDestinations = floor.destinations.where((dest) {
      if (dest.floorId != floor.id) return false;
      if (startDestination != null && startDestination!.id == dest.id) return false;
      if (targetDestination != null && targetDestination!.id == dest.id) return false;
      return true;
    }).toList();

    if (route != null && route!.nodes.isNotEmpty) {
      otherDestinations.sort((a, b) {
        double distA = 99999.0;
        double distB = 99999.0;
        for (final n in route!.nodes) {
          final da = (a.offset - n.position).distance;
          final db = (b.offset - n.position).distance;
          if (da < distA) distA = da;
          if (db < distB) distB = db;
        }
        return distA.compareTo(distB);
      });
    }

    const iconTargetPx = 36.0; // 36 logical pixels diameter target
    final iconRadius = (iconTargetPx / 2.0) * su;
    final glyphSize = 22.0 * su;
    final labelFontSize = 15.0 * su; // 15sp minimum target

    for (final dest in otherDestinations) {
      final pos = dest.offset;
      final color = _getRoomCategoryColor(dest.category, const Color(0xFF0284C7));
      final icon = _getCategoryIcon(dest.category, dest.name);

      final iconCircleRect = Rect.fromCircle(center: pos, radius: iconRadius + (2.0 * su));

      // Calculate candidate text pill size
      final textSpan = TextSpan(
        text: dest.name,
        style: TextStyle(
          color: AppColors.textPrimary,
          fontSize: labelFontSize,
          fontWeight: FontWeight.w700,
        ),
      );
      final tp = TextPainter(
        text: textSpan,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '...',
      )..layout(maxWidth: 160.0 * su);

      final pillHalfWidth = (tp.width / 2.0) + (10.0 * su);
      final clampedPillX = pos.dx.clamp(
        pillHalfWidth + (4.0 * su),
        floor.width - pillHalfWidth - (4.0 * su),
      );
      final pillCenter = Offset(clampedPillX, pos.dy + iconRadius + (tp.height / 2.0) + (7.0 * su));
      final candidatePillRect = Rect.fromCenter(
        center: pillCenter,
        width: tp.width + (20.0 * su),
        height: tp.height + (10.0 * su),
      );

      // Check collision: Can both icon and text pill fit?
      final pillFits = canFitRect(candidatePillRect) && canFitRect(iconCircleRect);
      // Can at least the 36px icon circle fit?
      final iconFits = canFitRect(iconCircleRect);

      if (!iconFits && !pillFits) {
        // Space is completely occupied at current zoom level; skip to prevent overlap.
        // User can zoom in to expand spacing and inspect.
        continue;
      }

      // 1. Draw 36px Diameter Icon Badge
      // Subtle soft outer halo (44px diameter)
      canvas.drawCircle(
        pos,
        iconRadius + (4.0 * su),
        Paint()..color = color.withValues(alpha: 0.18),
      );

      // Solid category color circle (36px diameter)
      canvas.drawCircle(
        pos,
        iconRadius,
        Paint()..color = color,
      );

      // Crisp white border ring (2px on screen)
      canvas.drawCircle(
        pos,
        iconRadius,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * su,
      );

      // Vector Icon Glyph (22px on screen)
      _drawIcon(canvas, icon, pos, glyphSize, Colors.white);
      occupiedBounds.add(iconCircleRect);

      // 2. Draw 15sp Text Pill if space permits
      if (isVisitorMode && pillFits) {
        final pillRRect = RRect.fromRectAndRadius(
          candidatePillRect,
          Radius.circular(6.0 * su),
        );

        // Soft drop shadow behind text pill
        canvas.drawRRect(
          pillRRect.shift(Offset(1.2 * su, 1.8 * su)),
          Paint()..color = const Color(0x66000000),
        );

        // Solid dark graphite background (Dark theme)
        canvas.drawRRect(pillRRect, Paint()..color = const Color(0xF2141D26));

        // Matching category border
        canvas.drawRRect(
          pillRRect,
          Paint()
            ..color = color.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * su,
        );

        // Centered dark navy bold text
        tp.paint(
          canvas,
          Offset(pillCenter.dx - (tp.width / 2.0), pillCenter.dy - (tp.height / 2.0)),
        );

        occupiedBounds.add(candidatePillRect);
      }
    }
  }

  void _drawUserCameraMarker(Canvas canvas, UserPose pose) {
    final center = Offset(pose.x, pose.y);
    final su = screenUnit;

    // 1. Directional Camera FOV cone (60 degrees, 52px radius on screen)
    final fovRadius = 52.0 * su;
    final fovPaint = Paint()
      ..color = const Color(0x4400E5FF)
      ..style = PaintingStyle.fill;
    final fovPath = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(
        Rect.fromCircle(center: center, radius: fovRadius),
        pose.headingRad - (math.pi / 6),
        math.pi / 3,
        false,
      )
      ..close();
    canvas.drawPath(fovPath, fovPaint);

    final fovEdgePaint = Paint()
      ..color = const Color(0x9900E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * su;
    canvas.drawPath(fovPath, fovEdgePaint);

    final haloColor = isPoseStaleOrLost
        ? const Color(0xFFF59E0B)
        : (pose.confidence > 0.6
            ? const Color(0xFF10B981)
            : (pose.confidence > 0.35
                ? const Color(0xFF0284C7)
                : const Color(0xFFF59E0B)));

    // Outer radar wave ring
    final radarWave = Paint()
      ..color = haloColor.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5 * su;
    canvas.drawCircle(center, 38.0 * su, radarWave);

    final outerRing = Paint()
      ..color = haloColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 22.0 * su, outerRing);

    final borderRing = Paint()
      ..color = const Color(0xFF00E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0 * su;
    canvas.drawCircle(center, 15.0 * su, borderRing);

    // 3. User Pin Core Disc (30px diameter on screen)
    final bodyPaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 15.0 * su, bodyPaint);

    // 4. Directional Chevron Arrow Tip (Enlarged 44px class 3D Arrow)
    final heading = pose.headingRad;
    final tip = Offset(
      center.dx + 28.0 * su * math.cos(heading),
      center.dy + 28.0 * su * math.sin(heading),
    );
    final leftWing = Offset(
      center.dx + 16.0 * su * math.cos(heading + 2.45),
      center.dy + 16.0 * su * math.sin(heading + 2.45),
    );
    final rightWing = Offset(
      center.dx + 16.0 * su * math.cos(heading - 2.45),
      center.dy + 16.0 * su * math.sin(heading - 2.45),
    );
    final notch = Offset(
      center.dx + 7.5 * su * math.cos(heading + math.pi),
      center.dy + 7.5 * su * math.sin(heading + math.pi),
    );

    // Chevron drop shadow
    final shadowOffset = Offset(2.0 * su, 2.5 * su);
    final shadowPath = Path()
      ..moveTo(tip.dx + shadowOffset.dx, tip.dy + shadowOffset.dy)
      ..lineTo(leftWing.dx + shadowOffset.dx, leftWing.dy + shadowOffset.dy)
      ..lineTo(notch.dx + shadowOffset.dx, notch.dy + shadowOffset.dy)
      ..lineTo(rightWing.dx + shadowOffset.dx, rightWing.dy + shadowOffset.dy)
      ..close();
    canvas.drawPath(shadowPath, Paint()..color = const Color(0x77000000));

    // Chevron solid white arrow
    final arrowPath = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(leftWing.dx, leftWing.dy)
      ..lineTo(notch.dx, notch.dy)
      ..lineTo(rightWing.dx, rightWing.dy)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = Colors.white);

    // 5. "YOU" or stale/relocalizing badge
    if (!isCompactPip) {
      _drawPillBadge(
        canvas,
        isPoseStaleOrLost ? 'RELOCALIZING' : 'YOU',
        Offset(center.dx, center.dy - 38.0 * su),
        badgeColor: isPoseStaleOrLost ? const Color(0xFF78350F) : const Color(0xFF0F172A),
        borderColor: isPoseStaleOrLost ? const Color(0xFFF59E0B) : AppColors.emerald,
        textColor: Colors.white,
        fontSize: 12.5 * su,
        fontWeight: FontWeight.bold,
      );
    }
  }

  Rect _drawPillBadge(
    Canvas canvas,
    String text,
    Offset center, {
    required Color badgeColor,
    required Color borderColor,
    required Color textColor,
    required double fontSize,
    FontWeight fontWeight = FontWeight.w600,
  }) {
    final su = screenUnit;
    final textSpan = TextSpan(
      text: text,
      style: TextStyle(
        color: textColor,
        fontSize: fontSize,
        fontWeight: fontWeight,
      ),
    );
    final tp = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: 220.0 * su);

    final halfW = (tp.width / 2.0) + (10.0 * su);
    final clampedX = center.dx.clamp(
      halfW + (4.0 * su),
      floor.width - halfW - (4.0 * su),
    );
    final pillRect = Rect.fromCenter(
      center: Offset(clampedX, center.dy),
      width: tp.width + (20.0 * su),
      height: tp.height + (10.0 * su),
    );
    final pillRRect = RRect.fromRectAndRadius(pillRect, Radius.circular(6.0 * su));

    // Soft drop shadow
    final shadowRRect = pillRRect.shift(Offset(1.2 * su, 1.8 * su));
    canvas.drawRRect(shadowRRect, Paint()..color = const Color(0x1F0F172A));

    canvas.drawRRect(pillRRect, Paint()..color = badgeColor);
    canvas.drawRRect(
      pillRRect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, 1.8 * su),
    );
    tp.paint(
      canvas,
      Offset(clampedX - (tp.width / 2), center.dy - (tp.height / 2)),
    );

    return pillRect;
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center, {
    required double fontSize,
    FontWeight fontWeight = FontWeight.normal,
    required Color color,
  }) {
    final textSpan = TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
      ),
    );
    final textPainter = TextPainter(
      text: textSpan,
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();

    final offset = Offset(
      center.dx - (textPainter.width / 2),
      center.dy - (textPainter.height / 2),
    );
    textPainter.paint(canvas, offset);
  }

  // ===========================================================================
  // 2.5D ISOMETRIC PROJECTION RENDERING ENGINE (VISUAL DEPTH PROJECTION)
  // NOTE: All extrusion heights, elevations, and shadows are strictly visual
  // rendering parameters derived from verified 2D geometry; they are not
  // physical building measurements.
  // ===========================================================================

  void _paint3dIsometric(Canvas canvas, Size size) {
    final iso = IsometricProjection(
      canvasWidth: size.width,
      canvasHeight: size.height,
    );

    // 1. Draw 3D Base Slab (Floor foundation with ambient shadow and extruded rim)
    _drawIsometricBaseSlab(canvas, iso, size);

    // 2. Draw Recessed Corridor Network (Illuminated pathways on ground plane)
    _drawIsometricCorridors(canvas, iso);

    // 3. Draw 2.5D Extruded Room Blocks with directional lighting & door thresholds
    _drawIsometricRooms(canvas, iso);

    // 4. Draw Active 3D Navigation Route (Floating ribbon with drop shadow)
    if (route != null) {
      _drawIsometricRoute(canvas, iso);
    }

    // 5. Draw Visual Landmarks if enabled
    if (showLandmarks) {
      _drawIsometricLandmarks(canvas, iso);
    }

    // 6. Draw 3D Floating User Pose (Navigation chevron with vertical light tether & pulsing footprint)
    if (userPose != null && userPose!.floorId == floor.id) {
      _drawIsometricUserMarker(canvas, iso, userPose!);
    }

    // 7. Draw Screen-Sized Upright Billboard POI Labels (skip crowded billboards in compact mini-map PIP)
    if (!isCompactPip) {
      _drawIsometricPOIs(canvas, iso);
    }
  }

  void _drawIsometricBaseSlab(Canvas canvas, IsometricProjection iso, Size size) {
    final p0 = iso.project(0, 0, 0);
    final p1 = iso.project(floor.width, 0, 0);
    final p2 = iso.project(floor.width, floor.height, 0);
    final p3 = iso.project(0, floor.height, 0);

    // Ambient diffused drop shadow beneath foundation slab
    final shadowPath = Path()
      ..moveTo(p0.dx, p0.dy + 16)
      ..lineTo(p1.dx, p1.dy + 16)
      ..lineTo(p2.dx, p2.dy + 16)
      ..lineTo(p3.dx, p3.dy + 16)
      ..close();
    canvas.drawPath(
      shadowPath,
      Paint()
        ..color = const Color(0x7F000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 20),
    );

    // Side and front foundation rims (visual architectural slab thickness)
    const slabThickness = IsometricProjection.renderingSlabThickness;
    final sidePath = Path()
      ..moveTo(p3.dx, p3.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p2.dx, p2.dy + slabThickness)
      ..lineTo(p3.dx, p3.dy + slabThickness)
      ..close();
    canvas.drawPath(sidePath, Paint()..color = const Color(0xFF141D26));

    final frontPath = Path()
      ..moveTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p2.dx, p2.dy + slabThickness)
      ..lineTo(p1.dx, p1.dy + slabThickness)
      ..close();
    canvas.drawPath(frontPath, Paint()..color = const Color(0xFF0F151C));

    // Slab top surface (Dark foundation floor plane)
    final topPath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();
    canvas.drawPath(topPath, Paint()..color = const Color(0xFF111720));
    canvas.drawPath(
      topPath,
      Paint()
        ..color = const Color(0xFF263342)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  void _drawIsometricCorridors(Canvas canvas, IsometricProjection iso) {
    // Recessed dark corridor pathways on ground plane
    final edgePaint = Paint()
      ..color = const Color(0xFF1C2532)
      ..strokeWidth = 22.0 * iso.scale
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    if (floor.edges.isNotEmpty) {
      for (final edge in floor.edges) {
        final n1 = floor.nodes.firstWhere((n) => n.id == edge.from, orElse: () => floor.nodes.first);
        final n2 = floor.nodes.firstWhere((n) => n.id == edge.to, orElse: () => floor.nodes.last);
        final pt1 = iso.project(n1.x, n1.y, 0);
        final pt2 = iso.project(n2.x, n2.y, 0);
        canvas.drawLine(pt1, pt2, edgePaint);
      }
      return;
    }

    // Visual-only corridor spine & connector traces measured from authoritative floor1_map.png
    // when Floor 1 navigation graph is empty (no walkable nodes invented).
    if (floor.id == 'floor_1') {
      final connectorPaint = Paint()
        ..color = const Color(0xFF1C2532)
        ..strokeWidth = 10.0 * iso.scale
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      // Central corridor vertical line (Admission Room y=100 to Director's Room y=1770)
      canvas.drawLine(
        iso.project(205.0, 100.0, 0),
        iso.project(205.0, 1770.0, 0),
        edgePaint,
      );

      // Visible horizontal / L-shaped room connector lines from floor1_map.png
      const connectors = <List<double>>[
        [145.0, 140.0, 205.0, 140.0], // Coffee Room
        [145.0, 240.0, 205.0, 240.0], // Female Washroom
        [145.0, 320.0, 205.0, 320.0], // Male Washroom
        [235.0, 400.0, 205.0, 400.0], // Upstairs (Right)
        [235.0, 510.0, 205.0, 510.0], // Downstairs (Right)
        [225.0, 640.0, 205.0, 640.0], // Prof. Ajay Khajuria Cabin
        [175.0, 650.0, 205.0, 650.0], // T&P Cell
        [103.0, 810.0, 103.0, 780.0], // Apple Lab L-stem
        [103.0, 780.0, 205.0, 780.0],
        [324.0, 1070.0, 324.0, 1100.0], // CRIE Lab L-stem
        [324.0, 1100.0, 205.0, 1100.0],
        [215.0, 1200.0, 205.0, 1200.0], // Conference Hall
        [155.0, 1329.0, 205.0, 1329.0], // Prof. Sahil Sawhney Cabin
        [180.0, 1455.0, 205.0, 1455.0], // Downstairs (Left Wing)
        [180.0, 1594.0, 205.0, 1594.0], // Upstairs (Left Wing)
      ];
      for (final seg in connectors) {
        canvas.drawLine(
          iso.project(seg[0], seg[1], 0),
          iso.project(seg[2], seg[3], 0),
          connectorPaint,
        );
      }
    }
  }

  void _drawIsometricRooms(Canvas canvas, IsometricProjection iso) {
    // Sort rooms from back to front in isometric depth (min(x+y) drawn first)
    final sortedRooms = List<Room>.from(floor.rooms)..sort((a, b) => (a.x + a.y).compareTo(b.x + b.y));
    const wallH = IsometricProjection.renderingWallExtrusion;

    for (final room in sortedRooms) {
      final rx = room.x;
      final ry = room.y;
      final rw = room.width;
      final rh = room.height;

      // 4 Base corners (z = 0)
      final b0 = iso.project(rx, ry, 0);
      final b1 = iso.project(rx + rw, ry, 0);
      final b2 = iso.project(rx + rw, ry + rh, 0);
      final b3 = iso.project(rx, ry + rh, 0);

      // 4 Top corners (z = wallH)
      final t0 = iso.project(rx, ry, wallH);
      final t1 = iso.project(rx + rw, ry, wallH);
      final t2 = iso.project(rx + rw, ry + rh, wallH);
      final t3 = iso.project(rx, ry + rh, wallH);

      // Room drop shadow on floor plane
      final roomShadow = Path()
        ..moveTo(b0.dx + 3, b0.dy + 3)
        ..lineTo(b1.dx + 3, b1.dy + 3)
        ..lineTo(b2.dx + 3, b2.dy + 3)
        ..lineTo(b3.dx + 3, b3.dy + 3)
        ..close();
      canvas.drawPath(
        roomShadow,
        Paint()
          ..color = const Color(0x66000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );

      // Shaded South Wall (Front-Left facing) - Dark architectural tone
      final southWall = Path()
        ..moveTo(b3.dx, b3.dy)
        ..lineTo(b2.dx, b2.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t3.dx, t3.dy)
        ..close();
      canvas.drawPath(southWall, Paint()..color = const Color(0xFF151D28));
      canvas.drawPath(
        southWall,
        Paint()
          ..color = const Color(0xFF263342)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // Shaded East Wall (Front-Right facing) - Lit surface
      final eastWall = Path()
        ..moveTo(b1.dx, b1.dy)
        ..lineTo(b2.dx, b2.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t1.dx, t1.dy)
        ..close();
      canvas.drawPath(eastWall, Paint()..color = const Color(0xFF1B2433));
      canvas.drawPath(
        eastWall,
        Paint()
          ..color = const Color(0xFF263342)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // Top Roof / Room Surface (Lit face)
      final roof = Path()
        ..moveTo(t0.dx, t0.dy)
        ..lineTo(t1.dx, t1.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t3.dx, t3.dy)
        ..close();

      final isTarget = targetDestination != null &&
          (targetDestination!.id.contains(room.id) || room.name.toLowerCase().contains(targetDestination!.name.toLowerCase()));
      final isStart = startDestination != null &&
          (startDestination!.id.contains(room.id) || room.name.toLowerCase().contains(startDestination!.name.toLowerCase()));

      final topFaceColor = isTarget
          ? const Color(0xFF064E3B) // Deep emerald highlight
          : (isStart ? const Color(0xFF0F766E) : const Color(0xFF202A38));
      final topBorderColor = isTarget
          ? AppColors.emerald
          : (isStart ? AppColors.teal : const Color(0xFF334155));

      canvas.drawPath(roof, Paint()..color = topFaceColor);
      canvas.drawPath(
        roof,
        Paint()
          ..color = topBorderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = (isTarget || isStart) ? 2.5 : 1.2,
      );

      // Door indicator on floor
      if (room.doorX > 0 && room.doorY > 0) {
        final dPos = iso.project(room.doorX, room.doorY, 1.5);
        canvas.drawCircle(
          dPos,
          4.5,
          Paint()..color = isTarget ? AppColors.emerald : AppColors.teal,
        );
      }
    }
  }

  void _drawIsometricRoute(Canvas canvas, IsometricProjection iso) {
    if (route == null || route!.nodes.length < 2) return;

    final floorNodes = route!.nodes.where((n) => n.floorId == floor.id).toList();
    if (floorNodes.length < 2) return;

    // 1. Cast Route Shadow on Floor Plane (z = 0)
    final shadowPath = Path();
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = iso.project(floorNodes[i].x, floorNodes[i].y, 0);
      if (i == 0) {
        shadowPath.moveTo(pt.dx, pt.dy + 4);
      } else {
        shadowPath.lineTo(pt.dx, pt.dy + 4);
      }
    }
    canvas.drawPath(
      shadowPath,
      Paint()
        ..color = const Color(0x280F172A)
        ..strokeWidth = 10.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // 2. Elevated 3D Route Ribbon (z = renderingRouteElevation)
    const routeElevation = IsometricProjection.renderingRouteElevation;
    final ribbonPath = Path();
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = iso.project(floorNodes[i].x, floorNodes[i].y, routeElevation);
      if (i == 0) {
        ribbonPath.moveTo(pt.dx, pt.dy);
      } else {
        ribbonPath.lineTo(pt.dx, pt.dy);
      }
    }

    // Outer Glow
    canvas.drawPath(
      ribbonPath,
      Paint()
        ..color = AppColors.cyanAccent.withValues(alpha: 0.25)
        ..strokeWidth = 12.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Core Emerald Line
    canvas.drawPath(
      ribbonPath,
      Paint()
        ..color = AppColors.emerald
        ..strokeWidth = 6.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Spherical waypoint beads
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = iso.project(floorNodes[i].x, floorNodes[i].y, routeElevation);
      canvas.drawCircle(pt, 5.0, Paint()..color = Colors.white);
      canvas.drawCircle(pt, 3.0, Paint()..color = AppColors.emeraldDark);
    }
  }

  void _drawIsometricUserMarker(Canvas canvas, IsometricProjection iso, UserPose pose) {
    final markerColor = isPoseStaleOrLost ? const Color(0xFFF59E0B) : AppColors.emerald;
    final groundPt = iso.project(pose.x, pose.y, 0);
    // Ground footprint
    canvas.drawCircle(
      groundPt,
      18.0,
      Paint()
        ..color = markerColor.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(groundPt, 6.0, Paint()..color = markerColor.withValues(alpha: 0.7));

    // Floating Altitude
    const floatHeight = IsometricProjection.renderingUserElevation;
    final floatPt = iso.project(pose.x, pose.y, floatHeight);

    // Light Tether Line
    canvas.drawLine(
      groundPt,
      floatPt,
      Paint()
        ..color = markerColor.withValues(alpha: 0.7)
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke,
    );

    // Chevron Disc in Dark Graphite
    canvas.drawCircle(floatPt, 16.0, Paint()..color = const Color(0xFF141D26));
    canvas.drawCircle(
      floatPt,
      16.0,
      Paint()
        ..color = markerColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    // Project 2D world heading vector through the 2.5D isometric basis so arrow agrees with corridors
    final vx = (math.cos(pose.headingRad) - math.sin(pose.headingRad)) * iso.cosA;
    final vy = (math.cos(pose.headingRad) + math.sin(pose.headingRad)) * iso.sinA;
    final screenHeadingRad = math.atan2(vy, vx);
    final arrowAngle = screenHeadingRad + (math.pi / 2);

    canvas.save();
    canvas.translate(floatPt.dx, floatPt.dy);
    canvas.rotate(arrowAngle);
    final arrowPath = Path()
      ..moveTo(0, -9)
      ..lineTo(7, 8)
      ..lineTo(0, 4)
      ..lineTo(-7, 8)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = markerColor);
    canvas.restore();

    if (!isCompactPip) {
      _drawTextBillboard(
        canvas,
        isPoseStaleOrLost ? 'STALE / RELOCALIZING' : 'YOU',
        Offset(floatPt.dx, floatPt.dy - 22),
        isTarget: !isPoseStaleOrLost,
        categoryColor: markerColor,
      );
    }
  }

  void _drawIsometricPOIs(Canvas canvas, IsometricProjection iso) {
    const wallH = IsometricProjection.renderingWallExtrusion;

    // Track occupied rects to prevent label overlap
    final List<Rect> occupiedBadgeRects = [];

    final List<Room> sortedByPriority = List<Room>.from(floor.rooms);
    sortedByPriority.sort((a, b) {
      final aIsTarget = targetDestination != null && targetDestination!.name.toLowerCase().contains(a.name.toLowerCase());
      final bIsTarget = targetDestination != null && targetDestination!.name.toLowerCase().contains(b.name.toLowerCase());
      if (aIsTarget && !bIsTarget) return -1;
      if (!aIsTarget && bIsTarget) return 1;

      final aIsStart = startDestination != null && startDestination!.name.toLowerCase().contains(a.name.toLowerCase());
      final bIsStart = startDestination != null && startDestination!.name.toLowerCase().contains(b.name.toLowerCase());
      if (aIsStart && !bIsStart) return -1;
      if (!aIsStart && bIsStart) return 1;

      final aIsKey = a.category == 'staircase' || a.category == 'entrance' || a.name.contains('Reception');
      final bIsKey = b.category == 'staircase' || b.category == 'entrance' || b.name.contains('Reception');
      if (aIsKey && !bIsKey) return -1;
      if (!aIsKey && bIsKey) return 1;

      return 0;
    });

    for (final room in sortedByPriority) {
      final isTarget = targetDestination != null &&
          (targetDestination!.id.contains(room.id) || room.name.toLowerCase().contains(targetDestination!.name.toLowerCase()));
      final isStart = startDestination != null &&
          (startDestination!.id.contains(room.id) || room.name.toLowerCase().contains(startDestination!.name.toLowerCase()));
      final isKey = isTarget || isStart || room.category == 'staircase' || room.category == 'entrance' || room.name.contains('Reception') || room.name.contains('Bentley');

      final centerPt = iso.project(room.center.dx, room.center.dy, wallH + 8.0);

      if (isTarget || isStart) {
        final labelText = isTarget ? 'TARGET: ${room.name}' : 'START: ${room.name}';
        _drawTextBillboard(canvas, labelText, centerPt, isTarget: isTarget, isStart: isStart);
      } else {
        // Render upright readable room label billboards with category glyph
        final icon = _getCategoryIcon(room.category, room.name);
        final color = _getRoomCategoryColor(room.category, room.color);
        final billboardAnchor = Offset(centerPt.dx, centerPt.dy);

        // Approximate screen bounds for collision check
        final estWidth = (room.name.length * 6.8 + 26.0).clamp(52.0, 150.0);
        final candidateRect = Rect.fromCenter(
          center: Offset(billboardAnchor.dx, billboardAnchor.dy - 16),
          width: estWidth,
          height: 26,
        );

        bool collision = false;
        for (final occ in occupiedBadgeRects) {
          if (occ.overlaps(candidateRect.inflate(3))) {
            collision = true;
            break;
          }
        }

        if (!collision) {
          occupiedBadgeRects.add(candidateRect);
          _drawTextBillboard(
            canvas,
            room.name,
            billboardAnchor,
            isSecondary: !isKey,
            categoryColor: color,
            icon: icon,
          );
        } else {
          // If text billboard cannot fit due to crowding, check if a 28px category icon fits
          final iconCenter = Offset(centerPt.dx, centerPt.dy - 12);
          final badgeRect = Rect.fromCircle(center: iconCenter, radius: 15);
          bool iconCollision = false;
          for (final occ in occupiedBadgeRects) {
            if (occ.overlaps(badgeRect.inflate(2))) {
              iconCollision = true;
              break;
            }
          }
          if (!iconCollision && (isKey || zoomScale > 1.1)) {
            occupiedBadgeRects.add(badgeRect);
            canvas.drawCircle(iconCenter, 14, Paint()..color = Colors.white);
            canvas.drawCircle(
              iconCenter,
              14,
              Paint()
                ..color = color.withValues(alpha: 0.9)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5,
            );
            _drawIcon(canvas, icon, iconCenter, 16, color);
          }
        }
      }
    }
  }

  void _drawTextBillboard(
    Canvas canvas,
    String text,
    Offset anchor, {
    bool isTarget = false,
    bool isStart = false,
    bool isSecondary = false,
    Color? categoryColor,
    IconData? icon,
  }) {
    final textColor = (isTarget || isStart)
        ? Colors.white
        : AppColors.textPrimary;
    final borderColor = isTarget
        ? AppColors.emerald
        : (isStart
            ? AppColors.teal
            : (categoryColor ?? (isSecondary ? AppColors.borderSubtle : AppColors.borderMedium)));
    final bgColor = isTarget
        ? AppColors.emerald
        : (isStart ? AppColors.teal : const Color(0xF2141D26));

    final textSpan = TextSpan(
      text: text,
      style: TextStyle(
        color: textColor,
        fontSize: isTarget || isStart ? 12 : 11,
        fontWeight: isTarget || isStart ? FontWeight.bold : FontWeight.w600,
      ),
    );
    final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr)..layout(maxWidth: 160);

    final iconWidth = (icon != null && !isTarget && !isStart) ? 18.0 : 0.0;
    const padH = 8.0;
    const padV = 4.0;
    final badgeW = tp.width + (padH * 2) + iconWidth;
    final badgeH = math.max(tp.height + (padV * 2), 22.0);
    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(anchor.dx - (badgeW / 2), anchor.dy - badgeH - 6, badgeW, badgeH),
      Radius.circular(isTarget || isStart ? 10 : 6),
    );

    // Stem line
    canvas.drawLine(
      anchor,
      Offset(anchor.dx, anchor.dy - 6),
      Paint()..color = borderColor..strokeWidth = 1.5,
    );

    // Diffused drop shadow in Dark theme
    canvas.drawRRect(
      badgeRect.shift(const Offset(1.0, 2.0)),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    // Box
    canvas.drawRRect(badgeRect, Paint()..color = bgColor);
    canvas.drawRRect(
      badgeRect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = (isTarget || isStart) ? 2.0 : 1.2,
    );

    // Draw icon inside billboard if present
    double textStartX = anchor.dx - (badgeW / 2) + padH;
    if (icon != null && !isTarget && !isStart) {
      final iconCenter = Offset(textStartX + 6, anchor.dy - badgeH - 6 + (badgeH / 2));
      _drawIcon(canvas, icon, iconCenter, 13, borderColor);
      textStartX += 16.0;
    }

    // Text paint
    tp.paint(canvas, Offset(textStartX, anchor.dy - badgeH - 6 + (badgeH - tp.height) / 2));
  }

  void _drawIsometricLandmarks(Canvas canvas, IsometricProjection iso) {
    for (final lm in floor.landmarks) {
      final isMatched = matchedLandmarkId != null && matchedLandmarkId == lm.id;
      final pt = iso.project(lm.x, lm.y, 4.0);

      if (isMatched) {
        canvas.drawCircle(
          pt,
          10.0,
          Paint()
            ..color = AppColors.emerald.withValues(alpha: 0.3)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        canvas.drawCircle(
          pt,
          5.0,
          Paint()..color = AppColors.emerald,
        );
      } else if (!isVisitorMode) {
        canvas.drawCircle(
          pt,
          3.0,
          Paint()..color = AppColors.cyanAccent.withValues(alpha: 0.6),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant FloorMapPainter oldDelegate) {
    return oldDelegate.is3dIsometric != is3dIsometric ||
        oldDelegate.isPoseStaleOrLost != isPoseStaleOrLost ||
        oldDelegate.isCompactPip != isCompactPip ||
        oldDelegate.floor.id != floor.id ||
        oldDelegate.route != route ||
        oldDelegate.userPose?.x != userPose?.x ||
        oldDelegate.userPose?.y != userPose?.y ||
        oldDelegate.userPose?.floorId != userPose?.floorId ||
        oldDelegate.userPose?.headingRad != userPose?.headingRad ||
        oldDelegate.userPose?.confidence != userPose?.confidence ||
        oldDelegate.matchedLandmarkId != matchedLandmarkId ||
        oldDelegate.showLandmarks != showLandmarks ||
        oldDelegate.showCorridorNetwork != showCorridorNetwork ||
        oldDelegate.isVisitorMode != isVisitorMode ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.zoomScale != zoomScale ||
        oldDelegate.startDestination?.id != startDestination?.id ||
        oldDelegate.targetDestination?.id != targetDestination?.id ||
        oldDelegate.backgroundImage != backgroundImage;
  }
}
