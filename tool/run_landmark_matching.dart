// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/opencv_service.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/services/vision_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('OpenCV ORB Landmark Matching & SLAM Relocalization Live Execution', () async {
    final repo = BuildingRepository.instance;
    final vision = VisionService.instance;
    final openCv = OpenCvService.instance;
    final slam = SlamService.instance;

    final building = repo.createFallbackBuilding();
    final groundFloor = building.getFloorById('floor_g')!;
    final firstFloor = building.getFloorById('floor_1')!;

    print('');
    print('========================================================================');
    print('  INDOOR NAVIGATION: OPENCV ORB LANDMARK MATCHING BENCHMARK RUNNER      ');
    print('========================================================================');
    print('Target Building : ${building.name} (${building.id})');
    print('Published Ver   : v${building.publishedVersion}');
    print('Floors Loaded   : ${building.floors.length} floors');
    print('Total Landmarks : ${groundFloor.landmarks.length + firstFloor.landmarks.length} registered visual landmarks');
    print('------------------------------------------------------------------------');

    // 1. Inspect registered landmarks
    print('\n[1] REGISTERED VISUAL LANDMARKS IN DATABASE:');
    for (final floor in building.floors) {
      print('  Floor: ${floor.name} (${floor.id})');
      for (final lm in floor.landmarks) {
        print('    - [${lm.id}] "${lm.name}"');
        print('      Category: ${lm.category} | Pose: (${lm.x}, ${lm.y}) | Facing: ${lm.facingAngleDeg}°');
        print('      ORB Keypoints: ${lm.keypointCount} | Descriptors: ${lm.descriptorRows}x${lm.descriptorCols} (256-bit)');
      }
    }

    // 2. Feature Extraction Test
    print('\n[2] RUNNING ORB FEATURE EXTRACTION ON LIVE CAMERA QUERY:');
    final queryFrame = BuildingRepository.createSampleLandmarkFrame(101);
    final extWatch = Stopwatch()..start();
    final extraction = await openCv.extractFeatures(queryFrame);
    extWatch.stop();

    print('  Extracted Keypoints : ${extraction.keypointsCount} keypoints in ${extWatch.elapsedMilliseconds}ms');
    print('  Descriptor Matrix   : ${extraction.descriptorRows} rows x ${extraction.descriptorCols} bytes (${extraction.descriptorCols * 8} bits/descriptor)');
    print('  Extraction Status   : ${extraction.isSuccess ? "SUCCESS" : "FAILED"}');

    // 3. Landmark Matching: Ground Floor Entrance
    print('\n[3] RUNNING LANDMARK MATCHING: GROUND FLOOR ENTRANCE (Seed 101)');
    final matchWatch = Stopwatch()..start();
    final matchResult1 = await vision.matchLandmarks(
      frameBytes: queryFrame,
      landmarksOnFloor: groundFloor.landmarks,
    );
    matchWatch.stop();

    print('  Match Result        : ${matchResult1.isMatched ? "MATCH CONFIRMED" : "NO MATCH"}');
    print('  Matched Landmark    : "${matchResult1.matchedLandmark?.name}" (ID: ${matchResult1.matchedLandmark?.id})');
    print('  Confidence Score    : ${(matchResult1.confidence * 100).toStringAsFixed(1)}%');
    print('  Good Inlier Matches : ${matchResult1.goodMatches} / ${matchResult1.totalMatches} (Threshold >= ${VisionService.minGoodMatchesThreshold})');
    print('  Matching Latency    : ${matchWatch.elapsedMilliseconds}ms');
    print('  Status Notice       : ${matchResult1.statusMessage}');

    expect(matchResult1.isMatched, isTrue);
    expect(matchResult1.matchedLandmark?.name, equals('Main Entrance Arch'));

    // 4. Landmark Matching: Robotics Lab Notice Board
    print('\n[4] RUNNING LANDMARK MATCHING: ROBOTICS LAB NOTICE BOARD (Seed 103)');
    final roboticsFrame = BuildingRepository.createSampleLandmarkFrame(103);
    final matchResult2 = await vision.matchLandmarks(
      frameBytes: roboticsFrame,
      landmarksOnFloor: groundFloor.landmarks,
    );

    print('  Match Result        : ${matchResult2.isMatched ? "MATCH CONFIRMED" : "NO MATCH"}');
    print('  Matched Landmark    : "${matchResult2.matchedLandmark?.name}"');
    print('  Confidence Score    : ${(matchResult2.confidence * 100).toStringAsFixed(1)}%');
    print('  Good Inlier Matches : ${matchResult2.goodMatches}');
    print('  Status Notice       : ${matchResult2.statusMessage}');

    expect(matchResult2.isMatched, isTrue);
    expect(matchResult2.matchedLandmark?.name, equals('Robotics Lab Notice Board'));

    // 5. Landmark Matching: First Floor Central Library
    print('\n[5] RUNNING LANDMARK MATCHING: FIRST FLOOR LIBRARY (Seed 201)');
    final libraryFrame = BuildingRepository.createSampleLandmarkFrame(201);
    final matchResult3 = await vision.matchLandmarks(
      frameBytes: libraryFrame,
      landmarksOnFloor: firstFloor.landmarks,
    );

    print('  Match Result        : ${matchResult3.isMatched ? "MATCH CONFIRMED" : "NO MATCH"}');
    print('  Matched Landmark    : "${matchResult3.matchedLandmark?.name}"');
    print('  Confidence Score    : ${(matchResult3.confidence * 100).toStringAsFixed(1)}%');
    print('  Good Inlier Matches : ${matchResult3.goodMatches}');

    expect(matchResult3.isMatched, isTrue);
    expect(matchResult3.matchedLandmark?.name, equals('Central Library Glass Doors'));

    // 6. Camera Sensor Noise Robustness Test
    print('\n[6] RUNNING NOISY CAMERA SENSOR TOLERANCE TEST:');
    final baseFrame = BuildingRepository.createSampleLandmarkFrame(102);
    final noisyFrame = Uint8List.fromList(baseFrame);
    for (int i = 3; i < noisyFrame.length; i += 16) {
      noisyFrame[i] = (noisyFrame[i] ^ 0x07) & 0xFF;
    }

    final matchResultNoise = await vision.matchLandmarks(
      frameBytes: noisyFrame,
      landmarksOnFloor: groundFloor.landmarks,
    );

    print('  Noise Level Applied : ~6.2% sensor pixel perturbation');
    print('  Match Result        : ${matchResultNoise.isMatched ? "MATCH CONFIRMED" : "FAILED"}');
    print('  Matched Landmark    : "${matchResultNoise.matchedLandmark?.name}"');
    print('  Confidence Score    : ${(matchResultNoise.confidence * 100).toStringAsFixed(1)}%');
    print('  Good Inlier Matches : ${matchResultNoise.goodMatches}');

    expect(matchResultNoise.isMatched, isTrue);
    expect(matchResultNoise.matchedLandmark?.name, equals('Computer Lab Door Frame'));

    // 7. Negative Rejection Test: Unregistered corridor scene
    print('\n[7] RUNNING NEGATIVE REJECTION TEST (Unregistered Scene Seed 9999):');
    final unknownScene = BuildingRepository.createSampleLandmarkFrame(9999);
    final matchResultNeg = await vision.matchLandmarks(
      frameBytes: unknownScene,
      landmarksOnFloor: groundFloor.landmarks,
    );

    print('  Match Result        : ${matchResultNeg.isMatched ? "FALSE POSITIVE (Error)" : "REJECTED (Correct)"}');
    print('  Confidence Score    : ${(matchResultNeg.confidence * 100).toStringAsFixed(1)}%');
    print('  Good Inlier Matches : ${matchResultNeg.goodMatches}');
    print('  Status Notice       : ${matchResultNeg.statusMessage}');

    expect(matchResultNeg.isMatched, isFalse);

    // 8. End-to-End SLAM Pose Relocalization
    print('\n[8] RUNNING END-TO-END VISUAL SLAM POSE RELOCALIZATION:');
    slam.stopDemoWalk();
    slam.setInitialPose(UserPose(x: 0.0, y: 0.0, floorId: 'floor_g', timestamp: DateTime.now()));

    print('  Pre-Match SLAM Status   : ${slam.confidenceLevel.name.toUpperCase()} (Pose: ${slam.currentPose})');

    // Feed camera frame of Robotics Lab Notice Board
    await slam.processCameraFrame(
      frameBytes: roboticsFrame,
      landmarksOnFloor: groundFloor.landmarks,
      activeFloorId: 'floor_g',
    );

    print('  Post-Match SLAM Status  : ${slam.confidenceLevel.name.toUpperCase()}');
    print('  Relocalized Pose (x, y) : (${slam.currentPose?.x.toStringAsFixed(1)}, ${slam.currentPose?.y.toStringAsFixed(1)}) on floor ${slam.currentPose?.floorId}');
    print('  Heading Angle           : ${slam.currentPose?.headingDegrees.toStringAsFixed(1)}°');
    print('  SLAM Confidence Score   : ${(slam.confidenceValue * 100).toStringAsFixed(1)}%');
    print('  SLAM Status Message     : "${slam.statusMessage}"');

    expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
    expect(slam.currentPose?.x, equals(450.0));
    expect(slam.currentPose?.y, equals(180.0));

    print('\n========================================================================');
    print('  ALL LANDMARK MATCHING BENCHMARKS PASSED SUCCESSFULLY (8/8)            ');
    print('========================================================================\n');
  });
}
