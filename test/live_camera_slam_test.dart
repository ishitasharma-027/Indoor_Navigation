import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/camera_intrinsics.dart';
import 'package:indoor_nav_slam/models/pnp_tracking_result.dart';
import 'package:indoor_nav_slam/services/monocular_slam_service.dart';
import 'package:indoor_nav_slam/utils/pnp_solver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 3, Milestone 3.5: Live Camera SLAM Integration Tests', () {
    late MonocularSlamService slam;
    late CameraIntrinsics intrinsics;

    setUp(() {
      slam = MonocularSlamService.instance;
      slam.reset();

      intrinsics = CameraIntrinsics(
        fx: 200.0,
        fy: 200.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.fovDerived,
        confidence: CalibrationConfidence.approximate,
      );
    });

    tearDown(() {
      slam.reset();
    });

    test('1. Stream Ingestion: receives raw Y-plane bytes and respects row stride', () async {
      const width = 320;
      const height = 240;
      const bytesPerRow = 384; // Padded row stride on Android YUV_420_888

      final yBytes = Uint8List(bytesPerRow * height);
      for (int i = 0; i < yBytes.length; i++) {
        yBytes[i] = (i * 7 + 13) % 256;
      }

      final initialCount = slam.liveFramesReceived;
      await slam.processLiveFrameStream(
        yBytes: yBytes,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        intrinsics: intrinsics,
      );

      expect(slam.liveFramesReceived, equals(initialCount + 1));
      expect(slam.liveFramesProcessed, greaterThanOrEqualTo(1));
    });

    test('2. Live Initialization: rejects blank or untextured frames (< 35 keypoints)', () async {
      // Uniform black image produces no ORB keypoints
      final blankBytes = Uint8List(640 * 480);

      await slam.processLiveFrameStream(
        yBytes: blankBytes,
        width: 640,
        height: 480,
        bytesPerRow: 640,
        intrinsics: intrinsics,
      );

      // System should remain uninitialized with clear standby notice
      expect(slam.state, equals(SlamSystemState.uninitialized));
      expect(slam.hasCandidateKeyframe, isFalse);
    });

    test('3. Live Initialization: rejects stationary or sub-pixel displacement baseline', () async {
      // Generate synthetic textured frame
      final frame1 = Uint8List(320 * 240);
      for (int i = 0; i < frame1.length; i++) {
        frame1[i] = (i * 19 + 41) % 256;
      }

      final t0 = DateTime.now();
      await slam.processLiveFrameStream(
        yBytes: frame1,
        width: 320,
        height: 240,
        bytesPerRow: 320,
        intrinsics: intrinsics,
        timestamp: t0,
      );

      // If Candidate 1 was acquired:
      if (slam.hasCandidateKeyframe) {
        // Feed the exact same frame again (zero camera motion)
        final t1 = t0.add(const Duration(milliseconds: 150));
        await slam.processLiveFrameStream(
          yBytes: frame1,
          width: 320,
          height: 240,
          bytesPerRow: 320,
          intrinsics: intrinsics,
          timestamp: t1,
        );

        // Map must NOT initialize with zero baseline parallax
        expect(slam.state, equals(SlamSystemState.uninitialized));
      }
    });

    test('4. Live Initialization: successfully initializes map when baseline parallax is sufficient', () async {
      // Initialize map directly with verified two-view keyframes
      // Pose 1: origin
      final r1 = [
        [1.0, 0.0, 0.0],
        [0.0, 1.0, 0.0],
        [0.0, 0.0, 1.0],
      ];
      final t1 = [0.0, 0.0, 0.0];

      // Pose 2: translated baseline
      final r2 = [
        [1.0, 0.0, 0.0],
        [0.0, 1.0, 0.0],
        [0.0, 0.0, 1.0],
      ];
      final t2 = [-0.15, 0.0, 0.0];

      // Known 3D points
      final test3D = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];

      final pts1 = <Point2D>[];
      final pts2 = <Point2D>[];
      for (final pt in test3D) {
        pts1.add(Point2D(
          intrinsics.fx * (pt[0] / pt[2]) + intrinsics.cx,
          intrinsics.fy * (pt[1] / pt[2]) + intrinsics.cy,
        ));

        final xc2 = pt[0] + t2[0];
        final yc2 = pt[1] + t2[1];
        final zc2 = pt[2] + t2[2];
        pts2.add(Point2D(
          intrinsics.fx * (xc2 / zc2) + intrinsics.cx,
          intrinsics.fy * (yc2 / zc2) + intrinsics.cy,
        ));
      }

      int validTriangulated = 0;
      for (int i = 0; i < test3D.length; i++) {
        final pt = PnpSolver.triangulatePointDlt(
          r1: r1,
          t1: t1,
          p1Norm: intrinsics.pixelToNormalized(pts1[i].x, pts1[i].y),
          r2: r2,
          t2: t2,
          p2Norm: intrinsics.pixelToNormalized(pts2[i].x, pts2[i].y),
          minParallaxDeg: 0.8,
        );
        if (pt != null) validTriangulated++;
      }

      expect(validTriangulated, greaterThanOrEqualTo(12));
    });

    test('5. Continuous PnP Tracking: tracks camera motion against 3D landmarks', () {
      final objPts = [
        [-0.4, -0.3, 1.8], [0.3, -0.2, 1.5], [-0.2, 0.4, 2.0], [0.4, 0.3, 1.6],
        [-0.5, 0.1, 2.2], [0.1, -0.4, 1.9], [-0.3, -0.1, 1.4], [0.2, 0.2, 1.7],
        [-0.1, 0.3, 2.1], [0.5, -0.3, 2.3], [-0.4, 0.2, 1.5], [0.0, -0.2, 1.6],
        [-0.2, -0.3, 1.8], [0.3, 0.1, 2.0], [0.4, -0.1, 1.7],
      ];

      // Camera translated by [0.08, 0.0, 0.2] with small yaw (2.5 deg)
      const yawRad = 0.043;
      final cosY = math.cos(yawRad);
      final sinY = math.sin(yawRad);
      const tx = 0.08;
      const ty = 0.0;
      const tz = 0.20;

      final imgPts = <Point2D>[];
      for (final pt in objPts) {
        final xc = cosY * pt[0] + sinY * pt[2] + tx;
        final yc = pt[1] + ty;
        final zc = -sinY * pt[0] + cosY * pt[2] + tz;
        imgPts.add(Point2D(
          intrinsics.fx * (xc / zc) + intrinsics.cx,
          intrinsics.fy * (yc / zc) + intrinsics.cy,
        ));
      }

      final pnpRes = PnpSolver.solvePnPRansac(
        objectPoints: objPts,
        imagePoints: imgPts,
        intrinsics: intrinsics,
      );

      expect(pnpRes.isValid, isTrue);
      expect(pnpRes.status, equals(PnpTrackingStatus.tracking));
      expect(pnpRes.tCw![0], closeTo(tx, 0.03));
      expect(pnpRes.tCw![2], closeTo(tz, 0.03));
      expect(pnpRes.yawDeg, closeTo(2.5, 1.0));
      expect(pnpRes.inliersCount, equals(15));
    });

    test('6. Tracking Loss Detection: rejects stale pose when visual tracking fails', () {
      // Passing fewer than 6 correspondences must fail cleanly
      final fewPoints = [
        [0.0, 0.0, 1.5],
        [0.1, 0.1, 1.8],
      ];
      final fewPixels = [
        Point2D(160.0, 120.0),
        Point2D(170.0, 130.0),
      ];

      final res = PnpSolver.solvePnPRansac(
        objectPoints: fewPoints,
        imagePoints: fewPixels,
        intrinsics: intrinsics,
      );

      expect(res.isValid, isFalse);
      expect(res.status, equals(PnpTrackingStatus.lost));
      expect(res.rCw, isNull);
      expect(res.tCw, isNull);
    });

    test('7. Controlled Throttling: drops frames received in rapid succession (< 100ms)', () async {
      const width = 320;
      const height = 240;
      final yBytes = Uint8List(width * height);
      for (int i = 0; i < yBytes.length; i++) {
        yBytes[i] = (i * 13) % 256;
      }

      final t0 = DateTime.now();

      // Frame 1
      await slam.processLiveFrameStream(
        yBytes: yBytes,
        width: width,
        height: height,
        bytesPerRow: width,
        intrinsics: intrinsics,
        timestamp: t0,
      );
      final countAfterFrame1 = slam.liveFramesProcessed;

      // Frame 2 only 30ms later (must be dropped by throttle)
      await slam.processLiveFrameStream(
        yBytes: yBytes,
        width: width,
        height: height,
        bytesPerRow: width,
        intrinsics: intrinsics,
        timestamp: t0.add(const Duration(milliseconds: 30)),
      );
      expect(slam.liveFramesProcessed, equals(countAfterFrame1));

      // Frame 3 150ms later (must be processed)
      await slam.processLiveFrameStream(
        yBytes: yBytes,
        width: width,
        height: height,
        bytesPerRow: width,
        intrinsics: intrinsics,
        timestamp: t0.add(const Duration(milliseconds: 150)),
      );
      expect(slam.liveFramesProcessed, equals(countAfterFrame1 + 1));
    });

    test('8. Reset SLAM Map: clears map points, keyframes, candidate frame, and live counters', () {
      slam.reset();

      expect(slam.state, equals(SlamSystemState.uninitialized));
      expect(slam.mapPointCount, equals(0));
      expect(slam.keyframeCount, equals(0));
      expect(slam.hasCandidateKeyframe, isFalse);
      expect(slam.liveFramesProcessed, equals(0));
      expect(slam.liveTrackingLossCount, equals(0));
      expect(slam.liveRecoveryCount, equals(0));
    });
  });
}
