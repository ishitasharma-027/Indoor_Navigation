import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/ui/theme/app_colors.dart';

const artifactDir = 'C:/Users/ishit/.gemini/antigravity/brain/046994dd-d9e2-4166-9945-602481b41b4c';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Render 3D Isometric Map Mockup directly via Canvas', () async {
    final jsonStr = File('assets/data/building_data.json').readAsStringSync();
    final jsonMap = jsonDecode(jsonStr) as Map<String, dynamic>;
    final building = Building.fromJson(jsonMap);
    final floor0 = building.floors.first;
    final graph = NavGraph.fromBuilding(building);

    final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_aud_entrance');
    final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_room1');

    final route = AStarRouter.findRoute(
      graph: graph,
      building: building,
      startNodeId: startDest.nodeId,
      targetNodeId: targetDest.nodeId,
      startName: startDest.name,
      destName: targetDest.name,
    );

    const canvasW = 1080.0;
    const canvasH = 2400.0;
    const size = Size(canvasW, canvasH);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, canvasW, canvasH));

    // 1. Dark graphite background
    canvas.drawRect(Rect.fromLTWH(0, 0, canvasW, canvasH), Paint()..color = const Color(0xFF0A0E13));

    // 2. Isometric Map Painter
    final painter = IsometricMapMockupPainter(
      floor: floor0,
      route: route,
      userPose: UserPose(
        x: 243.0,
        y: 460.0,
        headingRad: math.pi / 2,
        floorId: floor0.id,
        timestamp: DateTime.now(),
      ),
      startDest: startDest,
      targetDest: targetDest,
    );
    painter.paint(canvas, size);

    // 3. Draw Overlay UI (Header, Floor Switcher, Step Banner)
    _drawMockupOverlay(canvas, size, startDest, targetDest);

    final picture = recorder.endRecording();
    final img = await picture.toImage(1080, 2400);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);

    expect(byteData, isNotNull);
    final outFile = File('$artifactDir/isometric_map_phone_mockup.png');
    outFile.writeAsBytesSync(byteData!.buffer.asUint8List());
  });
}

void _drawMockupOverlay(Canvas canvas, Size size, Destination start, Destination target) {
  // Top Header Card
  final headerRect = RRect.fromRectAndRadius(const Rect.fromLTWH(40, 100, 1000, 150), const Radius.circular(24));
  canvas.drawRRect(headerRect, Paint()..color = const Color(0xF2141D26));
  canvas.drawRRect(headerRect, Paint()..color = AppColors.borderSubtle..style = PaintingStyle.stroke..strokeWidth = 1.5);

  final titleSpan = TextSpan(
    children: [
      const TextSpan(
        text: '3D ISOMETRIC NAVIGATION • FLOOR 0\n',
        style: TextStyle(color: AppColors.emerald, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 1.2),
      ),
      TextSpan(
        text: 'Towards ${target.name}',
        style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.bold),
      ),
    ],
  );
  final titlePainter = TextPainter(text: titleSpan, textDirection: TextDirection.ltr)..layout(maxWidth: 800);
  titlePainter.paint(canvas, const Offset(70, 130));

  // Floor Switcher Pill
  final pillRect = RRect.fromRectAndRadius(const Rect.fromLTWH(40, 280, 520, 90), const Radius.circular(45));
  canvas.drawRRect(pillRect, Paint()..color = const Color(0xF2141D26));
  canvas.drawRRect(pillRect, Paint()..color = AppColors.borderSubtle..style = PaintingStyle.stroke..strokeWidth = 1.5);

  // Active Floor 0 tab
  final f0Tab = RRect.fromRectAndRadius(const Rect.fromLTWH(46, 286, 260, 78), const Radius.circular(40));
  canvas.drawRRect(f0Tab, Paint()..color = AppColors.emerald);
  final f0Text = TextPainter(
    text: const TextSpan(text: 'Floor 0 (Active)', style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
    textDirection: TextDirection.ltr,
  )..layout();
  f0Text.paint(canvas, const Offset(75, 308));

  // Inactive Floor 1 tab
  final f1Text = TextPainter(
    text: const TextSpan(text: 'Floor 1 🔒', style: TextStyle(color: AppColors.textSecondary, fontSize: 26, fontWeight: FontWeight.w600)),
    textDirection: TextDirection.ltr,
  )..layout();
  f1Text.paint(canvas, const Offset(340, 308));

  // Bottom Turn-by-Turn Card
  final bottomRect = RRect.fromRectAndRadius(const Rect.fromLTWH(40, 2120, 1000, 200), const Radius.circular(32));
  canvas.drawRRect(bottomRect.shift(const Offset(0, 10)), Paint()..color = Colors.black54..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16));
  canvas.drawRRect(bottomRect, Paint()..color = const Color(0xF7141D26));
  canvas.drawRRect(bottomRect, Paint()..color = AppColors.emerald.withValues(alpha: 0.4)..style = PaintingStyle.stroke..strokeWidth = 2.0);

  final bottomSpan = TextSpan(
    children: [
      const TextSpan(
        text: 'Follow Central Corridor Ahead\n',
        style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold),
      ),
      TextSpan(
        text: 'Towards ${target.name} • 5 Waypoints • Zero Floor Distortion',
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 26),
      ),
    ],
  );
  final bottomPainter = TextPainter(text: bottomSpan, textDirection: TextDirection.ltr)..layout(maxWidth: 880);
  bottomPainter.paint(canvas, const Offset(80, 2160));
}

/// CustomPainter projecting verified 2D Floor Plan geometry into a clean 3D Isometric View
class IsometricMapMockupPainter extends CustomPainter {
  final Floor floor;
  final NavRoute? route;
  final UserPose? userPose;
  final Destination? startDest;
  final Destination? targetDest;

  IsometricMapMockupPainter({
    required this.floor,
    this.route,
    this.userPose,
    this.startDest,
    this.targetDest,
  });

  // Isometric projection constants:
  // Angle: 28 degrees tilt, scale factor 0.95 for 1080x2400 canvas
  static const double isoAngle = 28.0 * (math.pi / 180.0);
  static const double cosA = 0.8829;
  static const double sinA = 0.4694;
  static const double mapScale = 0.82;
  static const double wallExtrusionH = 45.0; // 3D wall height in canvas units

  Offset project(double x, double y, double z, Size canvasSize) {
    final dx = (x - 407.0) * mapScale;
    final dy = (y - 800.0) * mapScale;

    final isoX = (dx - dy) * cosA + (canvasSize.width / 2);
    final isoY = (dx + dy) * sinA - z + (canvasSize.height / 2) - 40;
    return Offset(isoX, isoY);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Draw 3D Base Slab (The Floor Foundation)
    _drawBaseSlab(canvas, size);

    // 2. Draw Recessed Corridor Network (Walkways on ground)
    _drawCorridors(canvas, size);

    // 3. Draw 2.5D Extruded Room Blocks with directional shading
    _drawExtrudedRooms(canvas, size);

    // 4. Draw Active 3D Navigation Route (Floating ribbon with shadow)
    if (route != null) {
      _draw3DRoute(canvas, size);
    }

    // 5. Draw 3D Floating User Pose (Chevron + ground light beam)
    if (userPose != null) {
      _draw3DUserPose(canvas, size);
    }

    // 6. Draw Upright Billboard POI Markers & Badges (Screen-aligned for 100% legibility)
    _drawBillboardLabels(canvas, size);
  }

  void _drawBaseSlab(Canvas canvas, Size size) {
    final p0 = project(0, 0, 0, size);
    final p1 = project(floor.width, 0, 0, size);
    final p2 = project(floor.width, floor.height, 0, size);
    final p3 = project(0, floor.height, 0, size);

    // Drop shadow beneath slab
    final shadowPath = Path()
      ..moveTo(p0.dx, p0.dy + 35)
      ..lineTo(p1.dx, p1.dy + 35)
      ..lineTo(p2.dx, p2.dy + 35)
      ..lineTo(p3.dx, p3.dy + 35)
      ..close();
    canvas.drawPath(shadowPath, Paint()..color = Colors.black.withValues(alpha: 0.65)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 28));

    // Side rim (extruded thickness of floor slab)
    const slabThickness = 24.0;
    final sidePath = Path()
      ..moveTo(p3.dx, p3.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p2.dx, p2.dy + slabThickness)
      ..lineTo(p3.dx, p3.dy + slabThickness)
      ..close();
    canvas.drawPath(sidePath, Paint()..color = const Color(0xFF0F151C));

    final frontPath = Path()
      ..moveTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p2.dx, p2.dy + slabThickness)
      ..lineTo(p1.dx, p1.dy + slabThickness)
      ..close();
    canvas.drawPath(frontPath, Paint()..color = const Color(0xFF141D26));

    // Slab top surface (Dark graphite floor plane)
    final topPath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy)
      ..close();
    canvas.drawPath(topPath, Paint()..color = const Color(0xFF111720));
    canvas.drawPath(topPath, Paint()..color = const Color(0xFF263342)..style = PaintingStyle.stroke..strokeWidth = 2.5);
  }

  void _drawCorridors(Canvas canvas, Size size) {
    final edgePaint = Paint()
      ..color = const Color(0xFF1C2532)
      ..strokeWidth = 28.0 * mapScale
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (final edge in floor.edges) {
      final n1 = floor.nodes.firstWhere((n) => n.id == edge.from, orElse: () => floor.nodes.first);
      final n2 = floor.nodes.firstWhere((n) => n.id == edge.to, orElse: () => floor.nodes.last);
      final pt1 = project(n1.x, n1.y, 0, size);
      final pt2 = project(n2.x, n2.y, 0, size);
      canvas.drawLine(pt1, pt2, edgePaint);
    }
  }

  void _drawExtrudedRooms(Canvas canvas, Size size) {
    final sortedRooms = List<Room>.from(floor.rooms)..sort((a, b) => (a.x + a.y).compareTo(b.x + b.y));

    for (final room in sortedRooms) {
      final rx = room.x;
      final ry = room.y;
      final rw = room.width;
      final rh = room.height;

      final b0 = project(rx, ry, 0, size);
      final b1 = project(rx + rw, ry, 0, size);
      final b2 = project(rx + rw, ry + rh, 0, size);
      final b3 = project(rx, ry + rh, 0, size);

      final t0 = project(rx, ry, wallExtrusionH, size);
      final t1 = project(rx + rw, ry, wallExtrusionH, size);
      final t2 = project(rx + rw, ry + rh, wallExtrusionH, size);
      final t3 = project(rx, ry + rh, wallExtrusionH, size);

      // Room drop shadow on floor
      final roomShadow = Path()
        ..moveTo(b0.dx + 8, b0.dy + 8)
        ..lineTo(b1.dx + 8, b1.dy + 8)
        ..lineTo(b2.dx + 8, b2.dy + 8)
        ..lineTo(b3.dx + 8, b3.dy + 8)
        ..close();
      canvas.drawPath(roomShadow, Paint()..color = Colors.black45..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));

      // Shaded South Wall (Front-Left facing)
      final southWall = Path()
        ..moveTo(b3.dx, b3.dy)
        ..lineTo(b2.dx, b2.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t3.dx, t3.dy)
        ..close();
      canvas.drawPath(southWall, Paint()..color = const Color(0xFF151D28));
      canvas.drawPath(southWall, Paint()..color = const Color(0xFF283647)..style = PaintingStyle.stroke..strokeWidth = 1.5);

      // Shaded East Wall (Front-Right facing)
      final eastWall = Path()
        ..moveTo(b1.dx, b1.dy)
        ..lineTo(b2.dx, b2.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t1.dx, t1.dy)
        ..close();
      canvas.drawPath(eastWall, Paint()..color = const Color(0xFF1B2433));
      canvas.drawPath(eastWall, Paint()..color = const Color(0xFF283647)..style = PaintingStyle.stroke..strokeWidth = 1.5);

      // Top Roof / Room Surface (Lit face)
      final roof = Path()
        ..moveTo(t0.dx, t0.dy)
        ..lineTo(t1.dx, t1.dy)
        ..lineTo(t2.dx, t2.dy)
        ..lineTo(t3.dx, t3.dy)
        ..close();

      final isTarget = targetDest != null && room.id.contains('room_1');
      canvas.drawPath(
        roof,
        Paint()..color = isTarget ? const Color(0xFF114237) : const Color(0xFF202A38),
      );
      canvas.drawPath(
        roof,
        Paint()
          ..color = isTarget ? AppColors.emerald : const Color(0xFF384A60)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isTarget ? 3.0 : 1.5,
      );

      // Door indicator on floor
      if (room.doorX > 0 && room.doorY > 0) {
        final dPos = project(room.doorX, room.doorY, 2.0, size);
        canvas.drawCircle(dPos, 6.0, Paint()..color = isTarget ? AppColors.emerald : const Color(0xFF4A5D73));
      }
    }
  }

  void _draw3DRoute(Canvas canvas, Size size) {
    if (route == null || route!.nodes.length < 2) return;

    final floorNodes = route!.nodes.where((n) => n.floorId == floor.id).toList();
    if (floorNodes.length < 2) return;

    // 1. Draw Cast Route Shadow on Floor Plane (z = 0)
    final shadowPath = Path();
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = project(floorNodes[i].x, floorNodes[i].y, 0, size);
      if (i == 0) {
        shadowPath.moveTo(pt.dx, pt.dy + 6);
      } else {
        shadowPath.lineTo(pt.dx, pt.dy + 6);
      }
    }
    canvas.drawPath(
      shadowPath,
      Paint()
        ..color = Colors.black54
        ..strokeWidth = 14.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    // 2. Elevated 3D Route Ribbon (z = 16.0)
    const routeElevation = 16.0;
    final ribbonPath = Path();
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = project(floorNodes[i].x, floorNodes[i].y, routeElevation, size);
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
        ..color = AppColors.cyanAccent.withValues(alpha: 0.40)
        ..strokeWidth = 18.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );

    // Core Emerald Ribbon
    canvas.drawPath(
      ribbonPath,
      Paint()
        ..color = AppColors.emerald
        ..strokeWidth = 9.0
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Route waypoint beads
    for (int i = 0; i < floorNodes.length; i++) {
      final pt = project(floorNodes[i].x, floorNodes[i].y, routeElevation, size);
      canvas.drawCircle(pt, 7.0, Paint()..color = Colors.white);
      canvas.drawCircle(pt, 4.0, Paint()..color = AppColors.emeraldDark);
    }
  }

  void _draw3DUserPose(Canvas canvas, Size size) {
    if (userPose == null) return;

    final groundPt = project(userPose!.x, userPose!.y, 0, size);
    canvas.drawCircle(
      groundPt,
      28.0,
      Paint()..color = AppColors.emerald.withValues(alpha: 0.25)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(groundPt, 10.0, Paint()..color = AppColors.emerald.withValues(alpha: 0.6));

    const floatHeight = 36.0;
    final floatPt = project(userPose!.x, userPose!.y, floatHeight, size);

    // Light tether
    canvas.drawLine(
      groundPt,
      floatPt,
      Paint()
        ..color = AppColors.emerald.withValues(alpha: 0.6)
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke,
    );

    // Chevron Disc
    canvas.drawCircle(floatPt, 26.0, Paint()..color = const Color(0xE6101620));
    canvas.drawCircle(floatPt, 26.0, Paint()..color = AppColors.emerald..style = PaintingStyle.stroke..strokeWidth = 3.5);

    // Directional Arrow
    final arrowAngle = userPose!.headingRad - isoAngle;
    canvas.save();
    canvas.translate(floatPt.dx, floatPt.dy);
    canvas.rotate(arrowAngle);
    final arrowPath = Path()
      ..moveTo(0, -14)
      ..lineTo(12, 12)
      ..lineTo(0, 6)
      ..lineTo(-12, 12)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = AppColors.emerald);
    canvas.restore();
  }

  void _drawBillboardLabels(Canvas canvas, Size size) {
    for (final room in floor.rooms) {
      final isStart = startDest != null && room.id.contains('aud_entrance');
      final isTarget = targetDest != null && room.id.contains('room_1');
      final isKeyPOI = room.category == 'staircase' || room.name.contains('Reception') || room.name.contains('Bentley');

      if (!isStart && !isTarget && !isKeyPOI) continue;

      final centerPt = project(room.center.dx, room.center.dy, wallExtrusionH + 12.0, size);

      final borderColor = isTarget ? AppColors.emerald : AppColors.borderMedium;

      final textSpan = TextSpan(
        text: isTarget ? 'TARGET: ${room.name}' : (isStart ? 'START: ${room.name}' : room.name),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 22,
          fontWeight: FontWeight.bold,
        ),
      );
      final tp = TextPainter(text: textSpan, textDirection: TextDirection.ltr)..layout();

      const padH = 18.0;
      const padV = 10.0;
      final badgeW = tp.width + (padH * 2);
      final badgeH = tp.height + (padV * 2);
      final badgeRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(centerPt.dx - (badgeW / 2), centerPt.dy - badgeH - 16, badgeW, badgeH),
        const Radius.circular(16),
      );

      // Pin stem
      canvas.drawLine(
        centerPt,
        Offset(centerPt.dx, centerPt.dy - 16),
        Paint()..color = borderColor..strokeWidth = 2.5,
      );

      // Badge shadow
      canvas.drawRRect(
        badgeRect.shift(const Offset(0, 6)),
        Paint()..color = Colors.black45..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );

      // Badge container
      canvas.drawRRect(
        badgeRect,
        Paint()..color = isTarget ? const Color(0xFF0F5A47) : const Color(0xF2141D26),
      );
      canvas.drawRRect(
        badgeRect,
        Paint()..color = borderColor..style = PaintingStyle.stroke..strokeWidth = 2.5,
      );

      // Text
      tp.paint(canvas, Offset(centerPt.dx - (tp.width / 2), centerPt.dy - badgeH - 16 + padV));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
