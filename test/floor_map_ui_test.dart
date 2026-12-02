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
import 'package:indoor_nav_slam/ui/widgets/floor_map_painter.dart';
import 'package:indoor_nav_slam/ui/widgets/interactive_map_view.dart';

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
      headingRad: math.pi / 2, // Facing downwards (+y)
      confidence: 0.90,
      floorId: floor0.id,
      timestamp: DateTime.now(),
    );
  });

  group('FloorMapPainter Screen-Sized Visual Hierarchy Tests', () {
    test('1. screenUnit guarantees exact target logical pixel rendering at any zoom scale', () {
      // Zoomed out phone viewport (S = 0.47)
      final phonePainter = FloorMapPainter(
        floor: floor0,
        zoomScale: 0.47,
      );
      // Room icon target: 36 logical pixels diameter -> radius 18px on screen
      final canvasIconRadius = 18.0 * phonePainter.screenUnit;
      final renderedScreenIconDiameter = (canvasIconRadius * 2.0) * phonePainter.zoomScale;
      expect(renderedScreenIconDiameter, closeTo(36.0, 0.001),
          reason: 'Icon diameter on phone screen must be exactly 36 logical pixels');

      // Room label target: 15sp minimum -> 15 logical pixels font size on screen
      final canvasFontSize = 15.0 * phonePainter.screenUnit;
      final renderedScreenFontSize = canvasFontSize * phonePainter.zoomScale;
      expect(renderedScreenFontSize, closeTo(15.0, 0.001),
          reason: 'Label font size on phone screen must be exactly 15sp');

      // Active route line target: 7.0 logical pixels on screen
      final canvasRouteWidth = 7.0 * phonePainter.screenUnit;
      final renderedScreenRouteWidth = canvasRouteWidth * phonePainter.zoomScale;
      expect(renderedScreenRouteWidth, closeTo(7.0, 0.001),
          reason: 'Active route line width on phone screen must be exactly 7.0 logical pixels');

      // Navigation arrow target: 44 logical pixels span on screen
      final canvasRadarRadius = 22.0 * phonePainter.screenUnit;
      final renderedScreenArrowSpan = (canvasRadarRadius * 2.0) * phonePainter.zoomScale;
      expect(renderedScreenArrowSpan, closeTo(44.0, 0.001),
          reason: 'Navigation arrow radar diameter on phone screen must be 44 logical pixels');
    });

    test('2. shouldRepaint triggers on scale changes, route, and pose updates', () {
      final painter1 = FloorMapPainter(
        floor: floor0,
        zoomScale: 0.5,
        userPose: testPose,
      );

      final painter2 = FloorMapPainter(
        floor: floor0,
        zoomScale: 0.75, // Scale changed
        userPose: testPose,
      );

      expect(painter1.shouldRepaint(painter2), isTrue);

      final painter3 = FloorMapPainter(
        floor: floor0,
        zoomScale: 0.5,
        userPose: UserPose(
          x: 442.0, // x moved
          y: 794.0,
          headingRad: math.pi / 2,
          confidence: 0.90,
          floorId: floor0.id,
          timestamp: DateTime.now(),
        ),
      );
      expect(painter1.shouldRepaint(painter3), isTrue);
    });

    test('3. FloorMapPainter paint executes cleanly across various configurations', () {
      final destStart = floor0.destinations.first;
      final destTarget = floor0.destinations.last;

      final painter = FloorMapPainter(
        floor: floor0,
        route: testRoute,
        userPose: testPose,
        startDestination: destStart,
        targetDestination: destTarget,
        isVisitorMode: true,
        showLandmarks: true,
        showCorridorNetwork: false,
        zoomScale: 0.47,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      painter.paint(canvas, Size(floor0.width, floor0.height));
      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('4. FloorMapPainter handles null route and null pose without throwing', () {
      final painter = FloorMapPainter(
        floor: floor0,
        route: null,
        userPose: null,
        startDestination: null,
        targetDestination: null,
        isVisitorMode: true,
        zoomScale: 1.0,
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      expect(() => painter.paint(canvas, Size(floor0.width, floor0.height)), returnsNormally);
      recorder.endRecording();
    });
  });

  group('InteractiveMapView Widget & Phone-Sized Viewport Rendering Tests', () {
    testWidgets('1. InteractiveMapView renders map, compass, and floating zoom controls', (tester) async {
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

      // Check North compass badge
      expect(find.text('N'), findsOneWidget);
      expect(find.byIcon(Icons.navigation_rounded), findsOneWidget);

      // Check Zoom In, Zoom Out, and Reset buttons
      expect(find.byTooltip('Zoom In'), findsOneWidget);
      expect(find.byTooltip('Zoom Out'), findsOneWidget);
      expect(find.byTooltip('Reset View'), findsOneWidget);

      // Check My Location button when userPose is on current floor
      expect(find.byTooltip('Center on My Location'), findsOneWidget);
    });

    testWidgets('2. Center on My Location button triggers reposition without error', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                userPose: testPose,
                isVisitorMode: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final myLocBtn = find.byTooltip('Center on My Location');
      expect(myLocBtn, findsOneWidget);
      await tester.tap(myLocBtn);
      await tester.pumpAndSettle();
    });

    testWidgets('3. Zoom In, Zoom Out, and Reset buttons execute smoothly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 392,
              height: 700,
              child: InteractiveMapView(
                floor: floor0,
                isVisitorMode: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Zoom In'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Zoom Out'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Reset View'));
      await tester.pumpAndSettle();
    });

    testWidgets('4. Capture high-fidelity phone-sized viewport screenshots for verification', (tester) async {
      // Simulate physical phone display (e.g. 1080 x 2400 physical, 392 x 872 logical pixels)
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final boundaryNavKey = GlobalKey();
      final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_bentley_lab');
      final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_main_entrance');

      // Build Navigation View with Active Route, Start, Destination, and Navigation Cursor
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryNavKey,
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
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Capture and save Navigation screenshot
      await tester.runAsync(() async {
        final boundary = boundaryNavKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_map_viewport_navigation.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });

      // Build Overview View (Default General Floor Plan Mode)
      final boundaryOverviewKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData.dark(),
          home: Scaffold(
            backgroundColor: const Color(0xFF0A0F1D),
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryOverviewKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor0,
                    isVisitorMode: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Capture and save Overview screenshot
      await tester.runAsync(() async {
        final boundary = boundaryOverviewKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_map_viewport_overview.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });

      // Verify files exist
      expect(File('$artifactDir/phone_map_viewport_navigation.png').existsSync(), isTrue);
      expect(File('$artifactDir/phone_map_viewport_overview.png').existsSync(), isTrue);
    });
  });
}
