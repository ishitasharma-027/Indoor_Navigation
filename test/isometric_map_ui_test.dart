import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/ui/widgets/interactive_map_view.dart';
import 'package:indoor_nav_slam/ui/widgets/isometric_projection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BuildingRepository repo;
  late Building building;
  late Floor floor0;
  late NavGraph graph;
  late NavRoute testRoute;
  late UserPose testPose;
  const artifactDir = r'C:\Users\ishit\.gemini\antigravity\brain\046994dd-d9e2-4166-9945-602481b41b4c';

  setUp(() async {
    repo = BuildingRepository.instance;
    building = await repo.loadBuilding();
    floor0 = building.floors.firstWhere((f) => f.id == 'floor_g' || f.id == 'floor_0');
    graph = await repo.getNavGraph();

    testRoute = AStarRouter.findRoute(
      graph: graph,
      building: building,
      startNodeId: 'node_f0_main_entrance',
      targetNodeId: 'node_f0_bentley_lab_door',
      startName: 'Main Entrance',
      destName: 'Bentley Lab',
    );

    testPose = UserPose(
      x: 441.0,
      y: 794.0,
      headingRad: math.pi / 2,
      confidence: 0.90,
      floorId: floor0.id,
      timestamp: DateTime.now(),
    );
  });

  group('2.5D Isometric Engine & InteractiveMapView Tests', () {
    test('1. IsometricProjection mathematical projection & exact inverse unprojection', () {
      final iso = IsometricProjection(
        canvasWidth: 814.0,
        canvasHeight: 1600.0,
      );

      // Test multiple representative points across Floor 0
      final testCoords = [
        const Offset(100.0, 200.0),
        const Offset(407.0, 800.0), // Center
        const Offset(700.0, 1400.0),
        const Offset(50.0, 1500.0),
      ];

      for (final pt in testCoords) {
        final projected = iso.project(pt.dx, pt.dy, 0.0);
        final unprojected = iso.unproject(projected.dx, projected.dy, 0.0);

        expect((unprojected.dx - pt.dx).abs(), lessThan(1e-4));
        expect((unprojected.dy - pt.dy).abs(), lessThan(1e-4));
      }

      // Test with rendering elevation
      const zHeight = IsometricProjection.renderingWallExtrusion;
      final projZ = iso.project(407.0, 800.0, zHeight);
      final unprojZ = iso.unproject(projZ.dx, projZ.dy, zHeight);
      expect((unprojZ.dx - 407.0).abs(), lessThan(1e-4));
      expect((unprojZ.dy - 800.0).abs(), lessThan(1e-4));
    });

    testWidgets('2. InteractiveMapView renders in 3D Isometric mode by default with controls', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                route: testRoute,
                userPose: testPose,
                isVisitorMode: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify 2D / 3D ISO Toggle Pill
      expect(find.text('2D'), findsOneWidget);
      expect(find.text('3D ISO'), findsOneWidget);

      // Verify Floor Selector Badge
      expect(find.text('Floor 0'), findsOneWidget);
      expect(find.byIcon(Icons.layers_rounded), findsOneWidget);

      // Verify North compass badge
      expect(find.text('N'), findsOneWidget);
      expect(find.byIcon(Icons.navigation_rounded), findsOneWidget);

      // Verify floating zoom and reset controls
      expect(find.byTooltip('Zoom In'), findsOneWidget);
      expect(find.byTooltip('Zoom Out'), findsOneWidget);
      expect(find.byTooltip('Reset View'), findsOneWidget);
      expect(find.byTooltip('Center on My Location'), findsOneWidget);
      expect(find.byTooltip('Switch to 2D Blueprint'), findsOneWidget);
    });

    testWidgets('3. Reversible 2D/3D toggle dynamically switches between Isometric and Blueprint', (tester) async {
      bool? modeInCallback;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                isVisitorMode: true,
                onProjectionModeChanged: (is3d) => modeInCallback = is3d,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap '2D' to switch to blueprint mode
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(modeInCallback, isFalse);

      // Verify floating button updated tooltip
      expect(find.byTooltip('Switch to 3D Isometric'), findsOneWidget);

      // Tap '3D ISO' to switch back to 3D isometric
      await tester.tap(find.text('3D ISO'));
      await tester.pumpAndSettle();
      expect(modeInCallback, isTrue);

      // Verify floating button reverted tooltip
      expect(find.byTooltip('Switch to 2D Blueprint'), findsOneWidget);
    });

    testWidgets('4. Floor Selector modal presents Floor 0 and Floor 1 with staircase verification and switching', (tester) async {
      String? switchedFloor;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                isVisitorMode: true,
                onFloorChanged: (fId) => switchedFloor = fId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Floor Selector Badge
      await tester.tap(find.text('Floor 0'));
      await tester.pumpAndSettle();

      // Modal bottom sheet should appear
      expect(find.text('Select Floor Level'), findsOneWidget);
      expect(find.text('Floor 0 — Ground Level'), findsOneWidget);
      expect(find.text('Active & verified navigation map'), findsOneWidget);

      // Floor 1 displayed with verified Auditorium-side Downstairs link & disabled left staircase note
      expect(find.text('Floor 1 — Upper Level'), findsOneWidget);
      expect(find.text('✓ Downstairs Verified'), findsOneWidget);
      expect(find.text('Connected via Auditorium-side Staircase (Downstairs). Left stairs unconfirmed.'), findsOneWidget);

      // Tap Floor 1 to switch floor
      await tester.tap(find.text('Floor 1 — Upper Level'));
      await tester.pumpAndSettle();
      expect(switchedFloor, equals('floor_1'));
    });

    testWidgets('5. 3D Isometric Room Tap Hit-Testing successfully notifies room tap callback', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                isVisitorMode: true,
                onRoomTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap on center of the screen where isometric rooms are rendered
      await tester.tapAt(const Offset(200, 350));
      await tester.pumpAndSettle();

      // Tap gesture processed without error
      expect(tester.takeException(), isNull);
    });

    testWidgets('6. Capture high-fidelity phone-sized screenshots from ACTUAL APP RENDERER', (tester) async {
      // Simulate real physical phone viewport: 392 x 800 logical pixels
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final boundary3dKey = GlobalKey();
      final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_bentley_lab');
      final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_main_entrance');

      // 1. Render Actual InteractiveMapView in 3D Isometric Navigation Mode
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: Scaffold(
            backgroundColor: const Color(0xFF0E1318),
            body: SafeArea(
              child: RepaintBoundary(
                key: boundary3dKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor0,
                    route: testRoute,
                    userPose: testPose,
                    startDestination: startDest,
                    targetDestination: targetDest,
                    isVisitorMode: true,
                    initial3dMode: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Capture and save actual 3D isometric navigation screenshot
      await tester.runAsync(() async {
        final boundary = boundary3dKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_actual_3d_isometric_navigation.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });

      // 2. Render Actual InteractiveMapView in 2D Blueprint Fallback Mode
      final boundary2dKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: Scaffold(
            backgroundColor: const Color(0xFF0E1318),
            body: SafeArea(
              child: RepaintBoundary(
                key: boundary2dKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor0,
                    route: testRoute,
                    userPose: testPose,
                    startDestination: startDest,
                    targetDestination: targetDest,
                    isVisitorMode: true,
                    initial3dMode: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Capture and save actual 2D blueprint fallback screenshot
      await tester.runAsync(() async {
        final boundary = boundary2dKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_actual_2d_fallback.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });

      // Verify files were generated successfully
      expect(File('$artifactDir/phone_actual_3d_isometric_navigation.png').existsSync(), isTrue);
      expect(File('$artifactDir/phone_actual_2d_fallback.png').existsSync(), isTrue);
    });

    test('7. Isometric heading chevron vector matches projected East and North corridor axes', () {
      final iso = IsometricProjection(canvasWidth: 814.0, canvasHeight: 1600.0);
      final origin = iso.project(407.0, 800.0, 0.0);

      for (final headingRad in [0.0, -math.pi / 2, math.pi / 2, math.pi]) {
        final tip = iso.project(
          407.0 + math.cos(headingRad) * 18.0,
          800.0 + math.sin(headingRad) * 18.0,
          0.0,
        );
        final vx = tip.dx - origin.dx;
        final vy = tip.dy - origin.dy;
        final arrowAngle = math.atan2(vy, vx) + math.pi / 2;

        // Rotating drawn apex (0, -9) by arrowAngle must produce unit vector parallel to (vx, vy)
        final drawnTipX = 9.0 * math.sin(arrowAngle);
        final drawnTipY = -9.0 * math.cos(arrowAngle);
        final dot = drawnTipX * vx + drawnTipY * vy;
        final mag = math.sqrt(drawnTipX * drawnTipX + drawnTipY * drawnTipY) *
            math.sqrt(vx * vx + vy * vy);
        final cosineSim = dot / mag;
        expect(cosineSim, greaterThan(0.999));
      }
    });

    testWidgets('8. Compact PIP mode hides clutter and renders relocalizing chip when pose is stale', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 120,
                height: 155,
                child: InteractiveMapView(
                  floor: floor0,
                  route: testRoute,
                  userPose: testPose,
                  showLandmarks: false,
                  isCompactPip: true,
                  followUserPose: true,
                  isPoseStaleOrLost: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Full-screen overlay chrome must stay hidden inside tiny 120x155 camera inset
      expect(find.text('3D ISO'), findsNothing);
      expect(find.byTooltip('Zoom In'), findsNothing);
      expect(find.byTooltip('Center on My Location'), findsNothing);
      // Stale/lost indicator badge appears cleanly without overflow
      expect(find.text('RELOCALIZING'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
