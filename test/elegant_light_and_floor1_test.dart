import 'dart:io';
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
import 'package:indoor_nav_slam/ui/theme/app_colors.dart';
import 'package:indoor_nav_slam/ui/theme/app_theme.dart';
import 'package:indoor_nav_slam/ui/widgets/interactive_map_view.dart';
import 'package:indoor_nav_slam/ui/screens/user/user_home_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const artifactDir = 'C:/Users/ishit/.gemini/antigravity/brain/046994dd-d9e2-4166-9945-602481b41b4c';

  late Building building;
  late Floor floor0;
  late Floor floor1;
  late NavRoute testRouteF0;
  late UserPose testPoseF0;

  setUpAll(() async {
    final repo = BuildingRepository.instance;
    building = await repo.loadBuilding();

    floor0 = building.floors.firstWhere((f) => f.id == 'floor_g' || f.id == 'floor_0');
    floor1 = building.floors.firstWhere((f) => f.id == 'floor_1');
    final graph = NavGraph.fromBuilding(building);

    testRouteF0 = AStarRouter.findRoute(
      graph: graph,
      building: building,
      startNodeId: 'node_f0_main_entrance',
      targetNodeId: 'node_f0_bentley_lab_door',
      startName: 'Main Entrance',
      destName: 'Bentley Lab',
    );

    testPoseF0 = UserPose(
      x: 441.0,
      y: 794.0,
      headingRad: -1.57, // Facing North
      confidence: 0.95,
      floorId: floor0.id,
      timestamp: DateTime.now(),
    );
  });

  group('Dark Graphite Theme & Floor 1 High-Fidelity Screenshots', () {
    testWidgets('1. Capture Floor 0 in 3D Isometric with Dark Graphite theme & readable labels', (tester) async {
      final boundaryKey = GlobalKey();
      final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_bentley_lab');
      final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_main_entrance');

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor0,
                    route: testRouteF0,
                    userPose: testPoseF0,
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

      await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/dark_theme_f0_3d_isometric.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });

    testWidgets('2. Capture Floor 0 in 2D Blueprint with Dark Graphite theme & readable labels', (tester) async {
      final boundaryKey = GlobalKey();
      final targetDest = floor0.destinations.firstWhere((d) => d.id == 'dest_bentley_lab');
      final startDest = floor0.destinations.firstWhere((d) => d.id == 'dest_main_entrance');

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor0,
                    route: testRouteF0,
                    userPose: testPoseF0,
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

      await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/dark_theme_f0_2d_blueprint.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });

    testWidgets('3. Capture Floor 1 in 3D Isometric from updated authoritative map', (tester) async {
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor1,
                    showLandmarks: false,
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

      await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/dark_theme_f1_3d_isometric.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });

    testWidgets('4. Capture Floor 1 in 2D Blueprint from updated authoritative map', (tester) async {
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.background,
            body: SafeArea(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 392,
                  height: 800,
                  child: InteractiveMapView(
                    floor: floor1,
                    showLandmarks: false,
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

      await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/dark_theme_f1_2d_blueprint.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });

    testWidgets('5. Capture UserHomeScreen Visitor Dashboard in Dark Graphite Theme', (tester) async {
      final boundaryKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.background,
            body: RepaintBoundary(
              key: boundaryKey,
              child: const SizedBox(
                width: 392,
                height: 800,
                child: UserHomeScreen(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final boundary = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/dark_theme_user_home_screen.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });
  });
}
