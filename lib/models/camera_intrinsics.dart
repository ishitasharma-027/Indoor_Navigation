import 'dart:math' as math;

/// Source of camera calibration information.
enum CalibrationSource {
  deviceReported,     // Retrieved from Android CameraCharacteristics (LENS_INTRINSIC_CALIBRATION)
  fovDerived,         // Calculated from physical sensor size and focal length (approximate)
  userCalibrated,     // Offline chessboard / checkerboard calibrated
  approximateDefault, // Heuristic default based on standard mobile FOV
}

extension CalibrationSourceExtension on CalibrationSource {
  String get label {
    switch (this) {
      case CalibrationSource.deviceReported:
        return 'Device-Reported Calibration (Hardware HAL)';
      case CalibrationSource.fovDerived:
        return 'FOV-Derived Provisional (Approximate)';
      case CalibrationSource.userCalibrated:
        return 'User Calibrated (Offline Verified)';
      case CalibrationSource.approximateDefault:
        return 'Nominal Mobile Default (Approximate)';
    }
  }

  bool get isApproximate => this != CalibrationSource.deviceReported && this != CalibrationSource.userCalibrated;
}

/// Confidence level of the calibration parameters.
enum CalibrationConfidence {
  high,        // Verified via calibrated sensor calibration
  medium,      // Reliable device-reported nominal values
  approximate, // Calculated from FOV / physical sensor bounds
  low,         // Uncalibrated fallback defaults
}

/// 2D Point on the image sensor plane or normalized coordinate plane.
class Point2D {
  final double x;
  final double y;

  const Point2D(this.x, this.y);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Point2D &&
          runtimeType == other.runtimeType &&
          (x - other.x).abs() < 1e-6 &&
          (y - other.y).abs() < 1e-6;

  @override
  int get hashCode => Object.hash((x * 1000).round(), (y * 1000).round());

  @override
  String toString() => 'Point2D(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';
}

/// Comprehensive Pinhole Camera Model and Lens Distortion parameters for Visual SLAM.
class CameraIntrinsics {
  final double fx; // Focal length X in pixels
  final double fy; // Focal length Y in pixels
  final double cx; // Principal point X in pixels
  final double cy; // Principal point Y in pixels

  // Radial and tangential lens distortion coefficients
  final double k1;
  final double k2;
  final double p1;
  final double p2;
  final double k3;

  final int imageWidth;
  final int imageHeight;

  final CalibrationSource source;
  final CalibrationConfidence confidence;

  final double? sensorPhysicalWidthMm;
  final double? sensorPhysicalHeightMm;
  final double? focalLengthMm;
  final int sensorOrientationDeg;

  const CameraIntrinsics({
    required this.fx,
    required this.fy,
    required this.cx,
    required this.cy,
    this.k1 = 0.0,
    this.k2 = 0.0,
    this.p1 = 0.0,
    this.p2 = 0.0,
    this.k3 = 0.0,
    required this.imageWidth,
    required this.imageHeight,
    required this.source,
    required this.confidence,
    this.sensorPhysicalWidthMm,
    this.sensorPhysicalHeightMm,
    this.focalLengthMm,
    this.sensorOrientationDeg = 90,
  });

  /// Factory for provisional calibration calculated from camera field of view.
  factory CameraIntrinsics.approximateFromFov({
    required int imageWidth,
    required int imageHeight,
    double hfovDeg = 68.0,
    double? vfovDeg,
    double? sensorWidthMm,
    double? sensorHeightMm,
    double? focalLengthMm,
    int sensorOrientationDeg = 90,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) {
      throw ArgumentError('Image dimensions must be positive integers');
    }

    final hfovRad = hfovDeg * math.pi / 180.0;
    final fx = (imageWidth / 2.0) / math.tan(hfovRad / 2.0);

    final double fy;
    if (vfovDeg != null && vfovDeg > 0) {
      final vfovRad = vfovDeg * math.pi / 180.0;
      fy = (imageHeight / 2.0) / math.tan(vfovRad / 2.0);
    } else {
      // Assuming square pixels if VFOV is unspecified
      fy = fx;
    }

    final cx = imageWidth / 2.0;
    final cy = imageHeight / 2.0;

    return CameraIntrinsics(
      fx: fx,
      fy: fy,
      cx: cx,
      cy: cy,
      k1: 0.0,
      k2: 0.0,
      p1: 0.0,
      p2: 0.0,
      k3: 0.0,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      source: (sensorWidthMm != null && focalLengthMm != null)
          ? CalibrationSource.fovDerived
          : CalibrationSource.approximateDefault,
      confidence: CalibrationConfidence.approximate,
      sensorPhysicalWidthMm: sensorWidthMm,
      sensorPhysicalHeightMm: sensorHeightMm,
      focalLengthMm: focalLengthMm,
      sensorOrientationDeg: sensorOrientationDeg,
    );
  }

  /// Whether distortion coefficients are non-zero.
  bool get hasDistortion =>
      k1.abs() > 1e-7 ||
      k2.abs() > 1e-7 ||
      p1.abs() > 1e-7 ||
      p2.abs() > 1e-7 ||
      k3.abs() > 1e-7;

  /// Validates whether intrinsic parameters are physically viable.
  bool get isValid =>
      fx > 0 &&
      fy > 0 &&
      cx > 0 &&
      cx < imageWidth &&
      cy > 0 &&
      cy < imageHeight &&
      imageWidth > 0 &&
      imageHeight > 0;

  /// Returns the 3x3 camera calibration matrix K.
  List<List<double>> get matrix3x3 => [
        [fx, 0.0, cx],
        [0.0, fy, cy],
        [0.0, 0.0, 1.0],
      ];

  /// Returns the 5-element lens distortion coefficient vector [k1, k2, p1, p2, k3].
  List<double> get distortionVector => [k1, k2, p1, p2, k3];

  /// Flattens the 3x3 matrix row-major for OpenCV / native bridges.
  List<double> get matrixRowMajor => [
        fx, 0.0, cx,
        0.0, fy, cy,
        0.0, 0.0, 1.0,
      ];

  /// Converts a 2D image pixel coordinate (u, v) into a normalized camera ray (x, y, 1.0).
  /// Note: Applies linear ray back-projection (undistortion should precede this if distortion != 0).
  Point2D pixelToNormalized(double u, double v) {
    if (fx == 0 || fy == 0) return Point2D(0.0, 0.0);
    return Point2D((u - cx) / fx, (v - cy) / fy);
  }

  /// Projects a normalized camera coordinate (x, y) back into pixel coordinates (u, v).
  Point2D normalizedToPixel(double x, double y) {
    return Point2D(fx * x + cx, fy * y + cy);
  }

  /// Proportional scaling of intrinsics when stream resolution changes (e.g. from sensor full size to stream size).
  CameraIntrinsics scaledTo(int newWidth, int newHeight) {
    if (newWidth <= 0 || newHeight <= 0) {
      throw ArgumentError('Target dimensions must be positive integers');
    }
    if (newWidth == imageWidth && newHeight == imageHeight) {
      return this;
    }

    final scaleX = newWidth / imageWidth.toDouble();
    final scaleY = newHeight / imageHeight.toDouble();

    return CameraIntrinsics(
      fx: fx * scaleX,
      fy: fy * scaleY,
      cx: cx * scaleX,
      cy: cy * scaleY,
      k1: k1,
      k2: k2,
      p1: p1,
      p2: p2,
      k3: k3,
      imageWidth: newWidth,
      imageHeight: newHeight,
      source: source,
      confidence: confidence,
      sensorPhysicalWidthMm: sensorPhysicalWidthMm,
      sensorPhysicalHeightMm: sensorPhysicalHeightMm,
      focalLengthMm: focalLengthMm,
      sensorOrientationDeg: sensorOrientationDeg,
    );
  }

  Map<String, dynamic> toJson() => {
        'fx': fx,
        'fy': fy,
        'cx': cx,
        'cy': cy,
        'k1': k1,
        'k2': k2,
        'p1': p1,
        'p2': p2,
        'k3': k3,
        'imageWidth': imageWidth,
        'imageHeight': imageHeight,
        'source': source.name,
        'confidence': confidence.name,
        'sensorPhysicalWidthMm': sensorPhysicalWidthMm,
        'sensorPhysicalHeightMm': sensorPhysicalHeightMm,
        'focalLengthMm': focalLengthMm,
        'sensorOrientationDeg': sensorOrientationDeg,
      };

  factory CameraIntrinsics.fromJson(Map<String, dynamic> json) {
    return CameraIntrinsics(
      fx: (json['fx'] as num).toDouble(),
      fy: (json['fy'] as num).toDouble(),
      cx: (json['cx'] as num).toDouble(),
      cy: (json['cy'] as num).toDouble(),
      k1: (json['k1'] as num?)?.toDouble() ?? 0.0,
      k2: (json['k2'] as num?)?.toDouble() ?? 0.0,
      p1: (json['p1'] as num?)?.toDouble() ?? 0.0,
      p2: (json['p2'] as num?)?.toDouble() ?? 0.0,
      k3: (json['k3'] as num?)?.toDouble() ?? 0.0,
      imageWidth: json['imageWidth'] as int,
      imageHeight: json['imageHeight'] as int,
      source: CalibrationSource.values.firstWhere(
        (e) => e.name == json['source'],
        orElse: () => CalibrationSource.approximateDefault,
      ),
      confidence: CalibrationConfidence.values.firstWhere(
        (e) => e.name == json['confidence'],
        orElse: () => CalibrationConfidence.approximate,
      ),
      sensorPhysicalWidthMm: (json['sensorPhysicalWidthMm'] as num?)?.toDouble(),
      sensorPhysicalHeightMm: (json['sensorPhysicalHeightMm'] as num?)?.toDouble(),
      focalLengthMm: (json['focalLengthMm'] as num?)?.toDouble(),
      sensorOrientationDeg: json['sensorOrientationDeg'] as int? ?? 90,
    );
  }

  @override
  String toString() =>
      'CameraIntrinsics(fx: ${fx.toStringAsFixed(1)}, fy: ${fy.toStringAsFixed(1)}, '
      'cx: ${cx.toStringAsFixed(1)}, cy: ${cy.toStringAsFixed(1)}, '
      'size: ${imageWidth}x$imageHeight, source: ${source.name}, conf: ${confidence.name})';
}
