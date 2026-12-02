import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../models/building.dart';
import '../../models/nav_graph.dart';
import '../../models/nav_route.dart';
import '../../models/visual_slam_state.dart';
import '../theme/app_colors.dart';

/// CustomPainter rendering 2D indoor maps, rooms, walls, route lines, visual landmarks, and camera pose.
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
  final String? highlightedNodeId;
  final ui.Image? backgroundImage;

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
    this.highlightedNodeId,
    this.backgroundImage,
  });

  @override
  void paint(Canvas canvas, Size size) {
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

    // 2. Draw blueprint metric grid
    if (showGrid && backgroundImage == null) {
      _drawMetricGrid(canvas);
    }

    // 3. Draw Rooms & Facilities
    _drawRooms(canvas);

    // 4. Draw Architectural Walls
    _drawWalls(canvas);

    // 5. Draw Walkable Corridor Graph Network (if enabled or in map editor)
    if (showCorridorNetwork) {
      _drawCorridorNetwork(canvas);
    }

    // 6. Draw Navigation Route
    if (route != null) {
      _drawRoute(canvas);
    }

    // 7. Draw Visual Landmarks
    if (showLandmarks) {
      _drawVisualLandmarks(canvas);
    }

    // 8. Draw Start & Destination Markers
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

    const step = 20.0; // 2 meters per grid square
    for (double x = 0; x <= floor.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, floor.height), gridPaint);
    }
    for (double y = 0; y <= floor.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(floor.width, y), gridPaint);
    }
  }

  void _drawRooms(Canvas canvas) {
    final roomBorderPaint = Paint()
      ..color = const Color(0xFF94A3B8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final room in floor.rooms) {
      final rect = room.rect;
      final fillPaint = Paint()
        ..color = room.color
        ..style = PaintingStyle.fill;

      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, roomBorderPaint);

      // Draw Door Opening
      _drawDoor(canvas, room);

      // Draw Room Label
      _drawRoomLabel(canvas, room);
    }
  }

  void _drawDoor(Canvas canvas, Room room) {
    final doorCenter = room.doorOffset;
    final doorClearPaint = Paint()
      ..color = AppColors.mapBackground
      ..strokeWidth = 5.0
      ..strokeCap = StrokeCap.round;

    final doorArcPaint = Paint()
      ..color = AppColors.doorArc
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    canvas.drawCircle(doorCenter, 5, doorClearPaint);
    canvas.drawArc(
      Rect.fromCircle(center: doorCenter, radius: 10),
      0,
      math.pi / 2,
      false,
      doorArcPaint,
    );
  }

  void _drawRoomLabel(Canvas canvas, Room room) {
    final center = room.center;
    _drawText(
      canvas,
      room.name,
      Offset(center.dx, center.dy - 6),
      fontSize: 10,
      fontWeight: FontWeight.bold,
      color: AppColors.textPrimary,
    );
    if (room.code.isNotEmpty) {
      _drawText(
        canvas,
        room.code,
        Offset(center.dx, center.dy + 8),
        fontSize: 8,
        color: AppColors.textSecondary,
      );
    }
  }

  void _drawWalls(Canvas canvas) {
    final wallPaint = Paint()
      ..color = AppColors.wallColor
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.square;

    for (final wall in floor.walls) {
      canvas.drawLine(wall.start, wall.end, wallPaint);
    }
  }

  void _drawCorridorNetwork(Canvas canvas) {
    final nodeMap = {for (var n in floor.nodes) n.id: n};
    final edgePaint = Paint()
      ..color = Colors.blueGrey.withValues(alpha: 0.3)
      ..strokeWidth = 1.5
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
      canvas.drawCircle(Offset(node.x, node.y), 3.0, nodePaint);
    }
  }

  void _drawRoute(Canvas canvas) {
    if (route == null || route!.nodes.isEmpty) return;

    final routeHaloPaint = Paint()
      ..color = AppColors.routeLineHalo
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final routeLinePaint = Paint()
      ..color = AppColors.routeLine
      ..strokeWidth = 4.0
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
          canvas.drawPath(currentPath, routeHaloPaint);
          canvas.drawPath(currentPath, routeLinePaint);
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
      canvas.drawPath(currentPath, routeHaloPaint);
      canvas.drawPath(currentPath, routeLinePaint);
    }
  }

  void _drawTransitionNode(Canvas canvas, NavNode node) {
    final isLift = node.type == NavNodeType.lift;
    final color = isLift ? Colors.purple : Colors.amber.shade800;

    final outerPaint = Paint()
      ..color = color.withValues(alpha: 0.3)
      ..style = PaintingStyle.fill;
    final innerPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawCircle(node.position, 14, outerPaint);
    canvas.drawCircle(node.position, 7, innerPaint);
  }

  void _drawVisualLandmarks(Canvas canvas) {
    for (final lm in floor.landmarks) {
      final isMatched = lm.id == matchedLandmarkId;
      final pos = Offset(lm.x, lm.y);

      // Glowing aura if matched by live camera
      if (isMatched) {
        final glowPaint = Paint()
          ..color = const Color(0xFF10B981).withValues(alpha: 0.35)
          ..style = PaintingStyle.fill;
        canvas.drawCircle(pos, 20, glowPaint);
        final ringPaint = Paint()
          ..color = const Color(0xFF10B981)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        canvas.drawCircle(pos, 14, ringPaint);
      }

      // Landmark Pin
      final pinBg = Paint()
        ..color = isMatched ? const Color(0xFF10B981) : const Color(0xFF0284C7)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 7, pinBg);

      final pinCore = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 3, pinCore);

      // Label and keypoints count
      final labelColor =
          isMatched ? const Color(0xFF047857) : const Color(0xFF0369A1);
      _drawText(
        canvas,
        '${lm.name} [${lm.keypointCount} pts]',
        Offset(pos.dx, pos.dy + 12),
        fontSize: 7.5,
        fontWeight: FontWeight.w600,
        color: labelColor,
      );
    }
  }

  void _drawPOIMarkers(Canvas canvas) {
    if (startDestination != null && startDestination!.floorId == floor.id) {
      final pos = startDestination!.offset;
      final startPaint = Paint()..color = AppColors.startMarker;
      final haloPaint =
          Paint()..color = AppColors.startMarker.withValues(alpha: 0.25);

      canvas.drawCircle(pos, 16, haloPaint);
      canvas.drawCircle(pos, 8, startPaint);
      _drawText(canvas, 'START', Offset(pos.dx, pos.dy - 16),
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: AppColors.startMarker);
    }

    if (targetDestination != null && targetDestination!.floorId == floor.id) {
      final pos = targetDestination!.offset;
      final endPaint = Paint()..color = AppColors.destinationMarker;
      final haloPaint =
          Paint()..color = AppColors.destinationMarker.withValues(alpha: 0.25);

      canvas.drawCircle(pos, 16, haloPaint);
      canvas.drawCircle(pos, 8, endPaint);
      _drawText(canvas, 'GOAL', Offset(pos.dx, pos.dy - 16),
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: AppColors.destinationMarker);
    }
  }

  void _drawUserCameraMarker(Canvas canvas, UserPose pose) {
    final center = Offset(pose.x, pose.y);

    // 1. Directional Camera FOV cone (60 degrees)
    final fovPaint = Paint()
      ..color = AppColors.robotHeadingCone
      ..style = PaintingStyle.fill;
    final fovPath = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(
        Rect.fromCircle(center: center, radius: 32),
        pose.headingRad - (math.pi / 6),
        math.pi / 3,
        false,
      )
      ..close();
    canvas.drawPath(fovPath, fovPaint);

    // 2. Outer confidence halo & radar pulse
    final haloColor = pose.confidence > 0.6
        ? const Color(0xFF10B981)
        : (pose.confidence > 0.35
            ? const Color(0xFF0284C7)
            : const Color(0xFFF59E0B));

    // Outer radar wave ring
    final radarWave = Paint()
      ..color = haloColor.withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, 22, radarWave);

    final outerRing = Paint()
      ..color = haloColor.withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 15, outerRing);

    final borderRing = Paint()
      ..color = haloColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawCircle(center, 10, borderRing);

    // 3. User Pin Core
    final bodyPaint = Paint()
      ..color = const Color(0xFF1E3A8A)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 7, bodyPaint);

    // 4. Directional Arrow Tip
    final tip = Offset(
      center.dx + 13 * math.cos(pose.headingRad),
      center.dy + 13 * math.sin(pose.headingRad),
    );
    final left = Offset(
      center.dx + 7 * math.cos(pose.headingRad + 2.5),
      center.dy + 7 * math.sin(pose.headingRad + 2.5),
    );
    final right = Offset(
      center.dx + 7 * math.cos(pose.headingRad - 2.5),
      center.dy + 7 * math.sin(pose.headingRad - 2.5),
    );

    final arrowPath = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();

    final arrowPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawPath(arrowPath, arrowPaint);

    // 5. "YOU" floating badge
    final badgeBg = Paint()
      ..color = const Color(0xFF0F172A).withValues(alpha: 0.85)
      ..style = PaintingStyle.fill;
    final badgeRRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(center.dx, center.dy - 20), width: 34, height: 14),
      const Radius.circular(4),
    );
    canvas.drawRRect(badgeRRect, badgeBg);
    _drawText(
      canvas,
      'YOU',
      Offset(center.dx, center.dy - 20),
      fontSize: 8,
      fontWeight: FontWeight.bold,
      color: Colors.white,
    );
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

  @override
  bool shouldRepaint(covariant FloorMapPainter oldDelegate) {
    return oldDelegate.floor.id != floor.id ||
        oldDelegate.route != route ||
        oldDelegate.userPose?.x != userPose?.x ||
        oldDelegate.userPose?.y != userPose?.y ||
        oldDelegate.userPose?.headingRad != userPose?.headingRad ||
        oldDelegate.userPose?.confidence != userPose?.confidence ||
        oldDelegate.matchedLandmarkId != matchedLandmarkId ||
        oldDelegate.showLandmarks != showLandmarks ||
        oldDelegate.showCorridorNetwork != showCorridorNetwork ||
        oldDelegate.showGrid != showGrid;
  }
}
