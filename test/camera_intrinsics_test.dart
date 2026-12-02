import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/models/camera_intrinsics.dart';
import 'package:indoor_nav_slam/services/opencv_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 3 - Milestone 1: Camera Calibration & Intrinsic Matrix Tests', () {
    test('1. Valid Pinhole Intrinsics Construction and Physical Constraints', () {
      final calib = CameraIntrinsics(
        fx: 280.0,
        fy: 280.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.deviceReported,
        confidence: CalibrationConfidence.high,
      );

      expect(calib.isValid, isTrue);
      expect(calib.imageWidth, equals(320));
      expect(calib.imageHeight, equals(240));
      expect(calib.hasDistortion, isFalse);
      expect(calib.source, equals(CalibrationSource.deviceReported));
      expect(calib.confidence, equals(CalibrationConfidence.high));
    });

    test('2. 3x3 Calibration Matrix K Dimensions and Non-Singular Determinant', () {
      final calib = CameraIntrinsics(
        fx: 420.5,
        fy: 420.5,
        cx: 320.0,
        cy: 240.0,
        imageWidth: 640,
        imageHeight: 480,
        source: CalibrationSource.deviceReported,
        confidence: CalibrationConfidence.high,
      );

      final kMat = calib.matrix3x3;
      expect(kMat.length, equals(3));
      expect(kMat[0].length, equals(3));
      expect(kMat[1].length, equals(3));
      expect(kMat[2].length, equals(3));

      // Row 0: [fx, 0, cx]
      expect(kMat[0][0], equals(420.5));
      expect(kMat[0][1], equals(0.0));
      expect(kMat[0][2], equals(320.0));

      // Row 1: [0, fy, cy]
      expect(kMat[1][0], equals(0.0));
      expect(kMat[1][1], equals(420.5));
      expect(kMat[1][2], equals(240.0));

      // Row 2: [0, 0, 1]
      expect(kMat[2][0], equals(0.0));
      expect(kMat[2][1], equals(0.0));
      expect(kMat[2][2], equals(1.0));

      // Matrix determinant det(K) = fx * fy * 1 > 0 (strictly non-singular)
      final det = kMat[0][0] * (kMat[1][1] * kMat[2][2] - kMat[1][2] * kMat[2][1]);
      expect(det, greaterThan(0.0));
      expect(det, closeTo(420.5 * 420.5, 0.001));

      // Row-major array representation
      final flat = calib.matrixRowMajor;
      expect(flat.length, equals(9));
      expect(flat[0], equals(420.5));
      expect(flat[2], equals(320.0));
      expect(flat[4], equals(420.5));
      expect(flat[5], equals(240.0));
      expect(flat[8], equals(1.0));
    });

    test('3. Exact Pixel-to-Normalized-Ray Roundtrip Consistency', () {
      final calib = CameraIntrinsics(
        fx: 350.0,
        fy: 350.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.fovDerived,
        confidence: CalibrationConfidence.approximate,
      );

      final testPixels = [
        const Point2D(160.0, 120.0), // Optical center
        const Point2D(0.0, 0.0),     // Top-left
        const Point2D(319.0, 239.0), // Bottom-right
        const Point2D(240.0, 80.0),  // Off-center keypoint
      ];

      for (final px in testPixels) {
        // Back-project pixel to normalized camera ray [x, y, 1]
        final ray = calib.pixelToNormalized(px.x, px.y);

        // Optical center should back-project to (0, 0)
        if (px.x == 160.0 && px.y == 120.0) {
          expect(ray.x, closeTo(0.0, 1e-6));
          expect(ray.y, closeTo(0.0, 1e-6));
        }

        // Re-project normalized coordinate back to pixel plane
        final reprojected = calib.normalizedToPixel(ray.x, ray.y);
        expect(reprojected.x, closeTo(px.x, 1e-5));
        expect(reprojected.y, closeTo(px.y, 1e-5));
      }
    });

    test('4. Proportional Scaling Across Camera Stream Resolutions', () {
      // Sensor native resolution (e.g. 1280x960)
      final sensorCalib = CameraIntrinsics(
        fx: 1000.0,
        fy: 1000.0,
        cx: 640.0,
        cy: 480.0,
        k1: 0.05,
        k2: -0.01,
        imageWidth: 1280,
        imageHeight: 960,
        source: CalibrationSource.deviceReported,
        confidence: CalibrationConfidence.high,
      );

      // Scale to active stream resolution (320x240, factor = 0.25)
      final streamCalib = sensorCalib.scaledTo(320, 240);

      expect(streamCalib.imageWidth, equals(320));
      expect(streamCalib.imageHeight, equals(240));
      expect(streamCalib.fx, closeTo(250.0, 1e-6));
      expect(streamCalib.fy, closeTo(250.0, 1e-6));
      expect(streamCalib.cx, closeTo(160.0, 1e-6));
      expect(streamCalib.cy, closeTo(120.0, 1e-6));

      // Distortion coefficients are unitless and invariant to image scaling
      expect(streamCalib.k1, equals(sensorCalib.k1));
      expect(streamCalib.k2, equals(sensorCalib.k2));
      expect(streamCalib.hasDistortion, isTrue);
      expect(streamCalib.source, equals(CalibrationSource.deviceReported));
    });

    test('5. Rejection of Invalid or Degenerate Calibration Parameters', () {
      // Negative focal length
      final invalidFx = CameraIntrinsics(
        fx: -100.0,
        fy: 100.0,
        cx: 160.0,
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.approximateDefault,
        confidence: CalibrationConfidence.low,
      );
      expect(invalidFx.isValid, isFalse);

      // Principal point outside frame boundaries
      final outsideCx = CameraIntrinsics(
        fx: 300.0,
        fy: 300.0,
        cx: 500.0, // > imageWidth (320)
        cy: 120.0,
        imageWidth: 320,
        imageHeight: 240,
        source: CalibrationSource.approximateDefault,
        confidence: CalibrationConfidence.low,
      );
      expect(outsideCx.isValid, isFalse);

      // Negative stream dimensions
      expect(
        () => CameraIntrinsics.approximateFromFov(imageWidth: -320, imageHeight: 240),
        throwsArgumentError,
      );
      expect(
        () => invalidFx.scaledTo(0, 240),
        throwsArgumentError,
      );
    });

    test('6. FOV-Derived Provisional Intrinsics Explicitly Marked as Approximate', () {
      final fovCalib = CameraIntrinsics.approximateFromFov(
        imageWidth: 320,
        imageHeight: 240,
        hfovDeg: 68.0,
        sensorWidthMm: 2.56,
        sensorHeightMm: 1.92,
        focalLengthMm: 1.0,
      );

      expect(fovCalib.isValid, isTrue);
      expect(fovCalib.source.isApproximate, isTrue);
      expect(fovCalib.confidence, equals(CalibrationConfidence.approximate));
      expect(fovCalib.hasDistortion, isFalse); // No distortion invented
      expect(fovCalib.cx, equals(160.0));
      expect(fovCalib.cy, equals(120.0));

      // Nominal focal length for 68 deg HFOV on 320px width:
      // fx = (320 / 2) / tan(34 deg) ~ 160 / 0.6745 ~ 237.2 px
      expect(fovCalib.fx, closeTo(237.2, 1.0));
      expect(fovCalib.fy, closeTo(237.2, 1.0));
    });

    test('7. Absence of Invented Distortion Coefficients', () {
      final uncalibrated = CameraIntrinsics.approximateFromFov(
        imageWidth: 640,
        imageHeight: 480,
      );

      // Must NOT fabricate lens distortion
      expect(uncalibrated.k1, equals(0.0));
      expect(uncalibrated.k2, equals(0.0));
      expect(uncalibrated.p1, equals(0.0));
      expect(uncalibrated.p2, equals(0.0));
      expect(uncalibrated.k3, equals(0.0));
      expect(uncalibrated.distortionVector, equals([0.0, 0.0, 0.0, 0.0, 0.0]));
    });

    test('8. OpenCvService getCameraIntrinsics and Point Undistortion', () async {
      final service = OpenCvService.instance;

      final calib = await service.getCameraIntrinsics(streamWidth: 320, streamHeight: 240);
      expect(calib.isValid, isTrue);
      expect(calib.imageWidth, equals(320));
      expect(calib.imageHeight, equals(240));

      final testPoints = [
        const Point2D(160.0, 120.0),
        const Point2D(100.0, 80.0),
        const Point2D(220.0, 180.0),
      ];

      final normalized = await service.undistortPoints(
        points: testPoints,
        intrinsics: calib,
        returnNormalized: true,
      );

      expect(normalized.length, equals(testPoints.length));
      // Optical center projects to normalized (0, 0)
      expect(normalized[0].x, closeTo(0.0, 1e-4));
      expect(normalized[0].y, closeTo(0.0, 1e-4));
    });
  });
}
