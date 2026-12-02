import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/nav_graph.dart';
import 'package:indoor_nav_slam/models/nav_route.dart';
import 'package:indoor_nav_slam/services/a_star_router.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/ui/theme/app_colors.dart';
import 'package:indoor_nav_slam/ui/theme/app_theme.dart';
import 'package:indoor_nav_slam/ui/widgets/campus_theme_background.dart';
import 'package:indoor_nav_slam/ui/widgets/turn_by_turn_banner.dart';

const artifactDir = 'C:/Users/ishit/.gemini/antigravity/brain/046994dd-d9e2-4166-9945-602481b41b4c';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Building building;
  late NavRoute testRoute;
  late Floor floor0;

  setUpAll(() async {
    building = await BuildingRepository.instance.loadBuilding();
    floor0 = building.floors.first;
    final graph = NavGraph.fromBuilding(building);
    final startDest = floor0.destinations.first;
    final endDest = floor0.destinations.last;
    testRoute = AStarRouter.findRoute(
      graph: graph,
      building: building,
      startNodeId: startDest.nodeId,
      targetNodeId: endDest.nodeId,
      startName: startDest.name,
      destName: endDest.name,
    );
  });

  group('Redesigned UI, Non-Numeric Guidance & AR Navigation Tests', () {
    testWidgets('1. TurnByTurnBanner renders qualitative guidance and contains no uncalibrated meter values', (tester) async {
      final step = testRoute.steps.first;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.bgDark,
            body: Center(
              child: TurnByTurnBanner(
                currentStep: step,
                remainingDistanceMeters: testRoute.totalDistanceMeters,
                progress: 0.25,
                activeFloorName: floor0.name,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify that qualitative status is displayed
      expect(find.text('EN ROUTE'), findsOneWidget);
      expect(find.text('Step 1'), findsOneWidget);

      // Verify next junction/node is displayed
      expect(find.textContaining('Next:'), findsOneWidget);

      // Verify that misleading uncalibrated distance strings are ABSENT
      expect(find.textContaining('m remaining'), findsNothing);
      expect(find.textContaining('In 6.0 m'), findsNothing);
      expect(find.textContaining('65.1 m'), findsNothing);
    });

    testWidgets('2. TurnByTurnBanner handles location uncertainty by prompting camera calibration and hiding turn step', (tester) async {
      final step = testRoute.steps.first;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.bgDark,
            body: Center(
              child: TurnByTurnBanner(
                currentStep: step,
                remainingDistanceMeters: testRoute.totalDistanceMeters,
                progress: 0.25,
                activeFloorName: floor0.name,
                isLocationUncertain: true,
                uncertaintyNotice: 'Tracking lost — point camera at doors or signs',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SEARCH'), findsOneWidget);
      expect(find.text('Tracking lost — point camera at doors or signs'), findsOneWidget);
      expect(find.text('Point camera at room signs or doors to calibrate'), findsOneWidget);
      expect(find.textContaining('m remaining'), findsNothing);
    });

    testWidgets('3. Capture phone-sized screenshots of redesigned Home theme and Live AR Navigation HUD', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // A. Screen 1: Home Screen with CampusThemeBackground motif
      final homeBoundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppColors.bgDark,
            body: RepaintBoundary(
              key: homeBoundaryKey,
              child: CampusThemeBackground(
                child: SafeArea(
                  child: Column(
                    children: [
                      // Header
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: AppColors.surfaceElevated,
                              child: const Icon(Icons.business_rounded, color: AppColors.emerald, size: 20),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Academic Block A',
                                    style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold, fontSize: 16),
                                  ),
                                  Text('Floor 0 (Ground Floor) • 8 Destinations', style: TextStyle(color: AppColors.textSecondary, fontSize: 11)),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.tune_rounded, color: AppColors.textSecondary),
                              onPressed: () {},
                            ),
                          ],
                        ),
                      ),

                      // Plan Route Action Card (Emerald Gradient)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          gradient: AppColors.emeraldGradient,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 3)),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.alt_route_rounded, color: Colors.white, size: 28),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Plan Campus Route', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                                  SizedBox(height: 2),
                                  Text('Select starting point and destination', style: TextStyle(color: Colors.white70, fontSize: 11)),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: AppColors.emeraldDark,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                              onPressed: () {},
                              child: const Text('Start'),
                            ),
                          ],
                        ),
                      ),

                      // Quick POI Categories
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildCategoryTile('Entrances', Icons.door_front_door_rounded),
                            _buildCategoryTile('Labs', Icons.biotech_rounded),
                            _buildCategoryTile('Offices', Icons.badge_rounded),
                            _buildCategoryTile('Stairs', Icons.stairs_rounded),
                          ],
                        ),
                      ),

                      // Destination Card Preview
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: 3,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (ctx, i) {
                            final dest = floor0.destinations[i];
                            return Card(
                              color: AppColors.surfaceDark,
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: AppColors.emerald.withValues(alpha: 0.15),
                                  child: Icon(dest.iconData, color: AppColors.emerald, size: 20),
                                ),
                                title: Text(dest.name, style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
                                subtitle: Text(dest.category.toUpperCase(), style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
                                trailing: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.emerald,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    minimumSize: Size.zero,
                                  ),
                                  onPressed: () {},
                                  child: const Text('Navigate'),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final boundary = homeBoundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_home_redesigned_graphite_theme.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });

      // B. Screen 2: Live AR Navigation View HUD (Simulated camera background + new AR Arrow and TurnByTurnBanner)
      final arNavBoundaryKey = GlobalKey();
      final currentStep = testRoute.steps.first;

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: const Color(0xFF0D1117),
            body: RepaintBoundary(
              key: arNavBoundaryKey,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Simulated live camera preview frame (photorealistic corridor background)
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF1A2330), Color(0xFF0F151F), Color(0xFF141C26)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),

                  // Top Turn-by-Turn Guidance Banner
                  Positioned(
                    top: 40,
                    left: 0,
                    right: 0,
                    child: TurnByTurnBanner(
                      currentStep: currentStep,
                      progress: 0.35,
                      activeFloorName: floor0.name,
                    ),
                  ),

                  // Center AR Directional Arrow & Guidance Badge (Emerald Disc + Qualitative Target Pill)
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // AR Arrow Disc
                        Container(
                          width: 92,
                          height: 92,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xD9101620),
                            border: Border.all(color: AppColors.emerald, width: 2.5),
                            boxShadow: const [
                              BoxShadow(color: Colors.black45, blurRadius: 8, offset: Offset(0, 3)),
                            ],
                          ),
                          child: const Icon(
                            Icons.navigation_rounded,
                            size: 52,
                            color: AppColors.emerald,
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Guidance Badge Pill (Non-numeric)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xE6101620),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: AppColors.emerald.withValues(alpha: 0.6), width: 1.5),
                            boxShadow: const [
                              BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 2)),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.arrow_upward_rounded, color: AppColors.emerald, size: 20),
                              const SizedBox(width: 8),
                              const Text(
                                'Straight Ahead',
                                style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                width: 4,
                                height: 14,
                                decoration: BoxDecoration(color: AppColors.borderMedium, borderRadius: BorderRadius.circular(2)),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  currentStep.endNode.name,
                                  style: const TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Vision Stream Indicator Bar
                  Positioned(
                    bottom: 24,
                    left: 20,
                    right: 20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceDark.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.videocam_rounded, color: AppColors.emerald, size: 16),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Visual Odometry Active • Background NDK Processing',
                              style: TextStyle(color: AppColors.textPrimary, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ),
                          Text('60 FPS', style: TextStyle(color: AppColors.emerald, fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        final boundary = arNavBoundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2.0);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final file = File('$artifactDir/phone_ar_navigation_redesigned_hud.png');
          await file.writeAsBytes(byteData.buffer.asUint8List());
        }
      });
    });
  });
}

Widget _buildCategoryTile(String title, IconData icon) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    decoration: BoxDecoration(
      color: AppColors.surfaceDark,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.borderSubtle),
    ),
    child: Column(
      children: [
        Icon(icon, color: AppColors.emerald, size: 20),
        const SizedBox(height: 4),
        Text(title, style: const TextStyle(color: AppColors.textSecondary, fontSize: 10, fontWeight: FontWeight.bold)),
      ],
    ),
  );
}
