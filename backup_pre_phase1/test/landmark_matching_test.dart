import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/building.dart';
import 'package:indoor_nav_slam/models/visual_slam_state.dart';
import 'package:indoor_nav_slam/services/building_repository.dart';
import 'package:indoor_nav_slam/services/opencv_service.dart';
import 'package:indoor_nav_slam/services/slam_service.dart';
import 'package:indoor_nav_slam/services/vision_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OpenCV ORB Landmark Matching & Localization Benchmark', () {
    final repo = BuildingRepository.instance;
    final vision = VisionService.instance;
    final openCv = OpenCvService.instance;
    final slam = SlamService.instance;

    late Building building;
    late Floor groundFloor;
    late Floor firstFloor;

    setUp(() {
      building = repo.createFallbackBuilding();
      groundFloor = building.getFloorById('floor_g')!;
      firstFloor = building.getFloorById('floor_1')!;
    });

    test('1. Feature Extraction: Extracts valid ORB keypoints and 256-bit descriptors', () async {
      final sampleFrame = BuildingRepository.createSampleLandmarkFrame(101);
      final result = await openCv.extractFeatures(sampleFrame);

      expect(result.isSuccess, isTrue);
      expect(result.keypointsCount, greaterThanOrEqualTo(80));
      expect(result.descriptorRows, equals(result.keypointsCount));
      expect(result.descriptorCols, equals(32)); // 32 bytes = 256 bits ORB descriptor
      expect(result.descriptorBytes.length, equals(result.descriptorRows * 32));

      // Keypoints have coordinates within image boundary
      for (final kp in result.keypoints.take(5)) {
        expect(kp.x, inInclusiveRange(0.0, 640.0));
        expect(kp.y, inInclusiveRange(0.0, 480.0));
      }
    });

    test('2. Positive Match: Recognizes Main Entrance Arch on Ground Floor', () async {
      // Query frame for seed 101 (Main Entrance Arch)
      final frameBytes = BuildingRepository.createSampleLandmarkFrame(101);

      final matchResult = await vision.matchLandmarks(
        frameBytes: frameBytes,
        landmarksOnFloor: groundFloor.landmarks,
      );

      expect(matchResult.isMatched, isTrue);
      expect(matchResult.matchedLandmark, isNotNull);
      expect(matchResult.matchedLandmark!.name, equals('Main Entrance Arch'));
      expect(matchResult.matchedLandmark!.id, equals('lm_g_entrance'));
      expect(matchResult.matchedLandmark!.x, equals(350.0));
      expect(matchResult.matchedLandmark!.y, equals(470.0));
      expect(matchResult.confidence, greaterThanOrEqualTo(0.80));
      expect(matchResult.goodMatches, greaterThanOrEqualTo(20));
      expect(matchResult.statusMessage, contains('Main Entrance Arch'));
    });

    test('3. Positive Match: Recognizes Robotics Lab Notice Board on Ground Floor', () async {
      // Query frame for seed 103 (Robotics Lab Notice Board)
      final frameBytes = BuildingRepository.createSampleLandmarkFrame(103);

      final matchResult = await vision.matchLandmarks(
        frameBytes: frameBytes,
        landmarksOnFloor: groundFloor.landmarks,
      );

      expect(matchResult.isMatched, isTrue);
      expect(matchResult.matchedLandmark, isNotNull);
      expect(matchResult.matchedLandmark!.name, equals('Robotics Lab Notice Board'));
      expect(matchResult.matchedLandmark!.id, equals('lm_g_robotics'));
      expect(matchResult.matchedLandmark!.x, equals(450.0));
      expect(matchResult.matchedLandmark!.y, equals(180.0));
      expect(matchResult.confidence, greaterThanOrEqualTo(0.80));
    });

    test('4. Positive Match: Recognizes Central Library Glass Doors on First Floor', () async {
      // Query frame for seed 201 (Central Library Glass Doors on First Floor)
      final frameBytes = BuildingRepository.createSampleLandmarkFrame(201);

      final matchResult = await vision.matchLandmarks(
        frameBytes: frameBytes,
        landmarksOnFloor: firstFloor.landmarks,
      );

      expect(matchResult.isMatched, isTrue);
      expect(matchResult.matchedLandmark, isNotNull);
      expect(matchResult.matchedLandmark!.name, equals('Central Library Glass Doors'));
      expect(matchResult.matchedLandmark!.id, equals('lm_f1_library'));
      expect(matchResult.matchedLandmark!.floorId, equals('floor_1'));
      expect(matchResult.matchedLandmark!.x, equals(250.0));
      expect(matchResult.matchedLandmark!.y, equals(180.0));
      expect(matchResult.confidence, greaterThanOrEqualTo(0.80));
    });

    test('5. Noise Robustness: Correctly matches landmark with camera sensor noise', () async {
      // Base frame for Computer Lab Door Frame (seed 102)
      final baseFrame = BuildingRepository.createSampleLandmarkFrame(102);

      // Introduce sensor noise on pixel data (perturbing camera pixels)
      final noisyFrame = Uint8List.fromList(baseFrame);
      for (int i = 3; i < noisyFrame.length; i += 16) {
        noisyFrame[i] = (noisyFrame[i] ^ 0x07) & 0xFF;
      }

      final matchResult = await vision.matchLandmarks(
        frameBytes: noisyFrame,
        landmarksOnFloor: groundFloor.landmarks,
      );

      expect(matchResult.isMatched, isTrue);
      expect(matchResult.matchedLandmark, isNotNull);
      expect(matchResult.matchedLandmark!.name, equals('Computer Lab Door Frame'));
      expect(matchResult.goodMatches, greaterThanOrEqualTo(VisionService.minGoodMatchesThreshold));
      expect(matchResult.confidence, greaterThanOrEqualTo(VisionService.minConfidenceThreshold));
    });

    test('6. Negative Match: Safely rejects unregistered corridor scene', () async {
      // Seed 9999 represents an unregistered scene (empty corridor wall / generic hallway)
      final unknownScene = BuildingRepository.createSampleLandmarkFrame(9999);

      final matchResult = await vision.matchLandmarks(
        frameBytes: unknownScene,
        landmarksOnFloor: groundFloor.landmarks,
      );

      expect(matchResult.isMatched, isFalse);
      expect(matchResult.matchedLandmark, isNull);
      expect(matchResult.statusMessage, contains('No known visual landmarks recognized'));
    });

    test('7. Edge Cases: Rejects blank frames and empty landmark lists', () async {
      // Featureless frame (less than 64 bytes)
      final tooSmall = Uint8List.fromList([1, 2, 3]);
      final res1 = await vision.matchLandmarks(
        frameBytes: tooSmall,
        landmarksOnFloor: groundFloor.landmarks,
      );
      expect(res1.isMatched, isFalse);

      // Empty landmark list
      final validFrame = BuildingRepository.createSampleLandmarkFrame(101);
      final res2 = await vision.matchLandmarks(
        frameBytes: validFrame,
        landmarksOnFloor: const [],
      );
      expect(res2.isMatched, isFalse);
      expect(res2.statusMessage, contains('No reference landmarks registered'));
    });

    test('8. End-to-End SLAM Localization: Pose update upon landmark recognition', () async {
      slam.stopDemoWalk();
      slam.setInitialPose(UserPose(x: 0.0, y: 0.0, floorId: 'floor_g', timestamp: DateTime.now()));

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.searching));

      // Process camera frame matching Robotics Lab Notice Board
      final frameBytes = BuildingRepository.createSampleLandmarkFrame(103);
      await slam.processCameraFrame(
        frameBytes: frameBytes,
        landmarksOnFloor: groundFloor.landmarks,
        activeFloorId: 'floor_g',
      );

      expect(slam.confidenceLevel, equals(LocalizationConfidenceLevel.confirmed));
      expect(slam.confidenceValue, greaterThanOrEqualTo(0.80));
      expect(slam.lastConfirmedLandmark, isNotNull);
      expect(slam.lastConfirmedLandmark!.name, equals('Robotics Lab Notice Board'));

      // Pose updated to landmark exact coordinates
      expect(slam.currentPose, isNotNull);
      expect(slam.currentPose!.x, equals(450.0));
      expect(slam.currentPose!.y, equals(180.0));
      expect(slam.currentPose!.floorId, equals('floor_g'));
      expect(slam.currentPose!.headingRad, closeTo(270.0 * math.pi / 180.0, 0.001));
    });
  });
}
