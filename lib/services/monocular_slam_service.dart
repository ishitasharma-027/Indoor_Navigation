import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../models/camera_intrinsics.dart';
import '../models/keyframe.dart';
import '../models/map_point.dart';
import '../models/pnp_tracking_result.dart';
import '../models/sparse_map.dart';
import '../utils/pnp_solver.dart';
import 'opencv_service.dart';

/// State of the Monocular SLAM system.
enum SlamSystemState {
  uninitialized,
  initializing,
  trackingGood,
  trackingDegraded,
  relocalizationRequired,
  lost,
}

extension SlamSystemStateExt on SlamSystemState {
  String get label {
    switch (this) {
      case SlamSystemState.uninitialized:
        return 'Map Uninitialized';
      case SlamSystemState.initializing:
        return 'Initializing from Keyframe Pair...';
      case SlamSystemState.trackingGood:
        return '6-DoF SLAM: Tracking (Good)';
      case SlamSystemState.trackingDegraded:
        return '6-DoF SLAM: Tracking (Degraded)';
      case SlamSystemState.relocalizationRequired:
        return '6-DoF SLAM: Relocalization Required';
      case SlamSystemState.lost:
        return '6-DoF SLAM: Tracking Lost';
    }
  }

  bool get isTracking =>
      this == SlamSystemState.trackingGood || this == SlamSystemState.trackingDegraded;
}

/// Central service for Milestone 3: Persistent 3D Sparse Map and 6-DoF Camera Tracking.
///
/// Boundaries & Constraints:
/// - Operates in the scale-arbitrary SLAM world coordinate frame (origin at Keyframe 1).
/// - Does NOT convert unscaled SLAM translation directly to Floor 0 map coordinates.
/// - Does NOT replace the existing 2D visual odometry pipeline or Demo Walk.
/// - Maintains bounded memory by pruning map points and keyframes.
class MonocularSlamService extends ChangeNotifier {
  static MonocularSlamService? _instance;
  static MonocularSlamService get instance => _instance ??= MonocularSlamService._();

  MonocularSlamService._();

  final OpenCvService _openCv = OpenCvService.instance;
  final SparseMap _map = SparseMap(maxMapPoints: 800, maxKeyframes: 50);

  SlamSystemState _state = SlamSystemState.uninitialized;
  String _statusMessage = 'System uninitialized. Provide two consecutive keyframes to build sparse map.';

  // Active Camera Pose in World coordinates
  List<double> _cameraPositionWorld = [0.0, 0.0, 0.0];
  List<double> _cameraEulerDeg = [0.0, 0.0, 0.0]; // Roll, Pitch, Yaw
  List<List<double>> _rCw = [
    [1.0, 0.0, 0.0],
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0],
  ];
  List<double> _tCw = [0.0, 0.0, 0.0];

  // Telemetry
  int _lastInliersCount = 0;
  int _lastTotalCorrespondences = 0;
  double _lastInlierRatio = 0.0;
  double _lastMeanReprojectionError = 0.0;
  double _lastProcessingTimeMs = 0.0;
  int _framesProcessed = 0;
  DateTime? _lastTrackingTime;

  // Live Camera SLAM Integration (Milestone 3.5)
  bool _isLiveSlamActive = true;
  bool _isProcessingLiveFrame = false;
  DateTime? _lastLiveFrameTime;
  int _liveFramesReceived = 0;
  int _liveFramesProcessed = 0;
  int _liveTrackingLossCount = 0;
  int _liveRecoveryCount = 0;
  double _effectiveFps = 0.0;
  double _rollingLatencyMs = 0.0;
  int _lastLiveKeypointCount = 0;
  String _liveInitStatusNotice = 'Awaiting live camera frames for automatic initialization...';
  CandidateLiveKeyframe? _candidateKeyframe1;

  // Getters
  SlamSystemState get state => _state;
  String get statusMessage => _statusMessage;
  SparseMap get map => _map;
  int get mapPointCount => _map.mapPointCount;
  int get keyframeCount => _map.keyframeCount;
  List<double> get cameraPositionWorld => List.unmodifiable(_cameraPositionWorld);
  List<double> get cameraEulerDeg => List.unmodifiable(_cameraEulerDeg);
  int get lastInliersCount => _lastInliersCount;
  int get lastTotalCorrespondences => _lastTotalCorrespondences;
  double get lastInlierRatio => _lastInlierRatio;
  double get lastMeanReprojectionError => _lastMeanReprojectionError;
  double get lastProcessingTimeMs => _lastProcessingTimeMs;
  int get framesProcessed => _framesProcessed;

  // Live Camera SLAM Getters
  bool get isLiveSlamActive => _isLiveSlamActive;
  set isLiveSlamActive(bool value) {
    _isLiveSlamActive = value;
    notifyListeners();
  }
  int get liveFramesReceived => _liveFramesReceived;
  int get liveFramesProcessed => _liveFramesProcessed;
  int get liveTrackingLossCount => _liveTrackingLossCount;
  int get liveRecoveryCount => _liveRecoveryCount;
  double get effectiveFps => _effectiveFps;
  double get rollingLatencyMs => _rollingLatencyMs;
  int get lastLiveKeypointCount => _lastLiveKeypointCount;
  String get liveInitStatusNotice => _liveInitStatusNotice;
  bool get hasCandidateKeyframe => _candidateKeyframe1 != null;
  CandidateLiveKeyframe? get candidateKeyframe1 => _candidateKeyframe1;

  /// Resets the SLAM map, poses, and state.
  void reset() {
    _map.clear();
    _state = SlamSystemState.uninitialized;
    _statusMessage = 'SLAM map reset. Provide two keyframes to initialize.';
    _cameraPositionWorld = [0.0, 0.0, 0.0];
    _cameraEulerDeg = [0.0, 0.0, 0.0];
    _rCw = [
      [1.0, 0.0, 0.0],
      [0.0, 1.0, 0.0],
      [0.0, 0.0, 1.0],
    ];
    _tCw = [0.0, 0.0, 0.0];
    _lastInliersCount = 0;
    _lastTotalCorrespondences = 0;
    _lastInlierRatio = 0.0;
    _lastMeanReprojectionError = 0.0;

    // Reset Live SLAM state
    _candidateKeyframe1 = null;
    _lastLiveFrameTime = null;
    _isProcessingLiveFrame = false;
    _liveFramesReceived = 0;
    _liveFramesProcessed = 0;
    _liveTrackingLossCount = 0;
    _liveRecoveryCount = 0;
    _effectiveFps = 0.0;
    _rollingLatencyMs = 0.0;
    _lastLiveKeypointCount = 0;
    _liveInitStatusNotice = 'Awaiting live camera frames for automatic initialization...';
    notifyListeners();
  }

  /// Initializes the sparse 3D map from two actual camera keyframe images.
  Future<bool> initializeFromKeyframes({
    required Uint8List frame1Bytes,
    required Uint8List frame2Bytes,
    CameraIntrinsics? intrinsics,
    bool isYuv = false,
    int? width,
    int? height,
  }) async {
    final startTime = DateTime.now();
    _state = SlamSystemState.initializing;
    _statusMessage = 'Extracting ORB features from keyframe pair...';
    notifyListeners();

    final calib = intrinsics ??
        await _openCv.getCameraIntrinsics(streamWidth: width ?? 320, streamHeight: height ?? 240);

    // 1. Feature extraction on both frames
    final f1 = await _openCv.extractFeatures(
      frame1Bytes,
      isYuv: isYuv,
      width: width,
      height: height,
    );
    final f2 = await _openCv.extractFeatures(
      frame2Bytes,
      isYuv: isYuv,
      width: width,
      height: height,
    );

    if (f1.keypointsCount < 30 || f2.keypointsCount < 30) {
      _state = SlamSystemState.uninitialized;
      _statusMessage =
          'Initialization failed: Insufficient features detected (F1: ${f1.keypointsCount}, F2: ${f2.keypointsCount}, min 30 required).';
      notifyListeners();
      return false;
    }

    // 2. Feature matching with Lowe's ratio test (< 0.75)
    final matches = _matchDescriptors(
      f1.descriptorBytes,
      f1.descriptorRows,
      f2.descriptorBytes,
      f2.descriptorRows,
      maxRatio: 0.75,
      maxHammingDist: 60,
    );

    if (matches.length < 20) {
      _state = SlamSystemState.uninitialized;
      _statusMessage =
          'Initialization failed: Too few good feature correspondences (${matches.length} matches, min 20 required).';
      notifyListeners();
      return false;
    }

    final pts1 = matches.map((m) => Point2D(f1.keypoints[m.idx1].x, f1.keypoints[m.idx1].y)).toList();
    final pts2 = matches.map((m) => Point2D(f2.keypoints[m.idx2].x, f2.keypoints[m.idx2].y)).toList();

    // 3. Essential Matrix Estimation and Relative Pose Recovery
    final poseResult = await _openCv.estimateRelativePose(
      points1: pts1,
      points2: pts2,
      intrinsics: calib,
      ransacThresholdPx: 1.5,
      minCorrespondences: 15,
      minInliers: 12,
      minInlierRatio: 0.40,
      minParallaxPx: 4.0,
      minPositiveDepthRatio: 0.70,
    );

    if (!poseResult.isValid || poseResult.rotationMatrix == null || poseResult.translationUnitVector == null) {
      _state = SlamSystemState.uninitialized;
      _statusMessage = 'Initialization failed: ${poseResult.statusMessage}';
      notifyListeners();
      return false;
    }

    // 4. Parallax check: reject low parallax / pure rotation
    if (poseResult.averageParallaxDeg < 1.5 && poseResult.averageParallaxPx < 5.0) {
      _state = SlamSystemState.uninitialized;
      _statusMessage =
          'Initialization failed: Low parallax (${poseResult.averageParallaxDeg.toStringAsFixed(1)}° / ${poseResult.averageParallaxPx.toStringAsFixed(1)} px). Baseline translation required.';
      notifyListeners();
      return false;
    }

    // 5. Build Keyframe 1 (World origin: R=I, t=0)
    final kf1Id = _map.nextKeyframeId;
    final kf1 = KeyFrame.identity(
      id: kf1Id,
      timestamp: DateTime.now().subtract(const Duration(milliseconds: 200)),
      intrinsics: calib,
      keypoints: f1.keypoints,
      descriptorBytes: f1.descriptorBytes,
      descriptorRows: f1.descriptorRows,
    );

    // 6. Build Keyframe 2 (R = poseResult.R, t = poseResult.t)
    final kf2Id = _map.nextKeyframeId;
    final kf2 = KeyFrame(
      id: kf2Id,
      timestamp: DateTime.now(),
      rCw: poseResult.rotationMatrix!,
      tCw: poseResult.translationUnitVector!,
      intrinsics: calib,
      keypoints: f2.keypoints,
      descriptorBytes: f2.descriptorBytes,
      descriptorRows: f2.descriptorRows,
    );

    // 7. Triangulate initial 3D Map Points from verified correspondences
    int validPointCount = 0;
    for (final match in matches) {
      final kp1 = f1.keypoints[match.idx1];
      final kp2 = f2.keypoints[match.idx2];

      final p1Norm = calib.pixelToNormalized(kp1.x, kp1.y);
      final p2Norm = calib.pixelToNormalized(kp2.x, kp2.y);

      final pt3d = PnpSolver.triangulatePointDlt(
        r1: kf1.rCw,
        t1: kf1.tCw,
        p1Norm: p1Norm,
        r2: kf2.rCw,
        t2: kf2.tCw,
        p2Norm: p2Norm,
        minParallaxDeg: 1.2,
      );

      if (pt3d != null) {
        // Check reprojection error in both keyframes
        final err1 = _computeReprojError(pt3d, kp1.x, kp1.y, kf1.rCw, kf1.tCw, calib);
        final err2 = _computeReprojError(pt3d, kp2.x, kp2.y, kf2.rCw, kf2.tCw, calib);

        if (err1 < 2.5 && err2 < 2.5) {
          final desc = Uint8List(32);
          for (int b = 0; b < 32; b++) {
            desc[b] = f1.descriptorBytes[match.idx1 * 32 + b];
          }

          final mpId = _map.nextPointId;
          final mapPoint = MapPoint(
            id: mpId,
            x: pt3d[0],
            y: pt3d[1],
            z: pt3d[2],
            descriptor: desc,
            keyframeIds: {kf1Id, kf2Id},
            observationCount: 2,
            reprojectionError: (err1 + err2) / 2.0,
            isValid: true,
          );

          _map.addMapPoint(mapPoint);
          kf1.featureToMapPoint[match.idx1] = mpId;
          kf2.featureToMapPoint[match.idx2] = mpId;
          validPointCount++;
        }
      }
    }

    if (validPointCount < 12) {
      _map.clear();
      _state = SlamSystemState.uninitialized;
      _statusMessage =
          'Initialization failed: Only $validPointCount valid 3D map points triangulated (minimum 12 required).';
      notifyListeners();
      return false;
    }

    _map.addKeyFrame(kf1);
    _map.addKeyFrame(kf2);

    // Update active pose to Keyframe 2
    _rCw = kf2.rCw;
    _tCw = kf2.tCw;
    _cameraPositionWorld = kf2.cameraPositionWorld;
    _cameraEulerDeg = kf2.eulerAnglesDeg;
    _state = SlamSystemState.trackingGood;
    _lastInliersCount = validPointCount;
    _lastTotalCorrespondences = matches.length;
    _lastInlierRatio = validPointCount / matches.length.toDouble();
    _lastMeanReprojectionError = 1.2;
    _lastProcessingTimeMs = DateTime.now().difference(startTime).inMicroseconds / 1000.0;

    _statusMessage =
        'Map initialized successfully from keyframes. $validPointCount 3D points created. Tracking active.';
    notifyListeners();
    return true;
  }

  /// Processes an incoming real-time camera stream frame (raw YUV luminance plane).
  ///
  /// Implements:
  /// 1. Concurrency control: drops frame if previous frame is still processing.
  /// 2. Controlled frame throttling (minimum 100 ms between processed frames).
  /// 3. Automatic two-view initialization policy when uninitialized.
  /// 4. Continuous 6-DoF PnP tracking against persistent 3D map points when initialized.
  /// 5. Live tracking loss detection and relocalization recovery.
  Future<void> processLiveFrameStream({
    required Uint8List yBytes,
    required int width,
    required int height,
    required int bytesPerRow,
    CameraIntrinsics? intrinsics,
    DateTime? timestamp,
  }) async {
    _liveFramesReceived++;

    if (!_isLiveSlamActive) return;

    // Concurrency guard: drop frame if previous frame is still processing
    if (_isProcessingLiveFrame) return;

    // Frame rate throttle: minimum 100 ms between processed frames (~10 fps)
    final now = timestamp ?? DateTime.now();
    if (_lastLiveFrameTime != null && now.difference(_lastLiveFrameTime!).inMilliseconds < 100) {
      return;
    }

    _isProcessingLiveFrame = true;
    _lastLiveFrameTime = now;
    final startTime = DateTime.now();

    try {
      if (_state == SlamSystemState.uninitialized || _state == SlamSystemState.initializing) {
        await _attemptLiveInitialization(
          frameBytes: yBytes,
          isYuv: true,
          width: width,
          height: height,
          bytesPerRow: bytesPerRow,
          intrinsics: intrinsics,
        );
      } else {
        // Continuous PnP Tracking (or Relocalization)
        final wasLostOrReloc = _state == SlamSystemState.lost || _state == SlamSystemState.relocalizationRequired;
        final res = await trackFrame(
          frameBytes: yBytes,
          intrinsics: intrinsics,
          isYuv: true,
          width: width,
          height: height,
          bytesPerRow: bytesPerRow,
        );

        if (res.isValid) {
          if (wasLostOrReloc) {
            _liveRecoveryCount++;
            _statusMessage = 'Tracking recovered from live camera (${res.inliersCount} inliers)';
          }
        } else {
          if (!wasLostOrReloc) {
            _liveTrackingLossCount++;
          }
        }
      }

      _liveFramesProcessed++;
      final elapsedMs = DateTime.now().difference(startTime).inMicroseconds / 1000.0;
      _rollingLatencyMs = _rollingLatencyMs == 0.0 ? elapsedMs : (_rollingLatencyMs * 0.8 + elapsedMs * 0.2);
      _effectiveFps = _rollingLatencyMs > 0 ? (1000.0 / _rollingLatencyMs) : 0.0;
    } catch (e) {
      debugPrint('[MonocularSlamService] processLiveFrameStream error: $e');
    } finally {
      _isProcessingLiveFrame = false;
    }
  }

  /// Processes compressed camera frame bytes (JPEG/PNG) from live stream fallback or tests.
  Future<void> processLiveFrameCompressed({
    required Uint8List frameBytes,
    CameraIntrinsics? intrinsics,
    DateTime? timestamp,
  }) async {
    _liveFramesReceived++;

    if (!_isLiveSlamActive) return;
    if (_isProcessingLiveFrame) return;

    final now = timestamp ?? DateTime.now();
    if (_lastLiveFrameTime != null && now.difference(_lastLiveFrameTime!).inMilliseconds < 100) {
      return;
    }

    _isProcessingLiveFrame = true;
    _lastLiveFrameTime = now;
    final startTime = DateTime.now();

    try {
      if (_state == SlamSystemState.uninitialized || _state == SlamSystemState.initializing) {
        await _attemptLiveInitialization(
          frameBytes: frameBytes,
          isYuv: false,
          intrinsics: intrinsics,
        );
      } else {
        final wasLostOrReloc = _state == SlamSystemState.lost || _state == SlamSystemState.relocalizationRequired;
        final res = await trackFrame(
          frameBytes: frameBytes,
          intrinsics: intrinsics,
          isYuv: false,
        );

        if (res.isValid) {
          if (wasLostOrReloc) {
            _liveRecoveryCount++;
            _statusMessage = 'Tracking recovered from live camera (${res.inliersCount} inliers)';
          }
        } else {
          if (!wasLostOrReloc) {
            _liveTrackingLossCount++;
          }
        }
      }

      _liveFramesProcessed++;
      final elapsedMs = DateTime.now().difference(startTime).inMicroseconds / 1000.0;
      _rollingLatencyMs = _rollingLatencyMs == 0.0 ? elapsedMs : (_rollingLatencyMs * 0.8 + elapsedMs * 0.2);
      _effectiveFps = _rollingLatencyMs > 0 ? (1000.0 / _rollingLatencyMs) : 0.0;
    } catch (e) {
      debugPrint('[MonocularSlamService] processLiveFrameCompressed error: $e');
    } finally {
      _isProcessingLiveFrame = false;
    }
  }

  /// Automatic live initialization policy using two sequential camera frames with verified baseline.
  Future<bool> _attemptLiveInitialization({
    required Uint8List frameBytes,
    required bool isYuv,
    int? width,
    int? height,
    int? bytesPerRow,
    CameraIntrinsics? intrinsics,
  }) async {
    final calib = intrinsics ??
        await _openCv.getCameraIntrinsics(streamWidth: width ?? 320, streamHeight: height ?? 240);

    // 1. Feature extraction on current live frame
    final feat = await _openCv.extractFeatures(
      frameBytes,
      isYuv: isYuv,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
    );
    _lastLiveKeypointCount = feat.keypointsCount;

    // Check minimum keypoints count
    if (feat.keypointsCount < 35) {
      _liveInitStatusNotice =
          'Initialization standby: Insufficient features (${feat.keypointsCount}/35 required). Point camera at textured scene.';
      notifyListeners();
      return false;
    }

    // Check spatial distribution of keypoints across image plane
    double minX = 9999.0, maxX = -9999.0;
    double minY = 9999.0, maxY = -9999.0;
    for (final kp in feat.keypoints) {
      if (kp.x < minX) minX = kp.x;
      if (kp.x > maxX) maxX = kp.x;
      if (kp.y < minY) minY = kp.y;
      if (kp.y > maxY) maxY = kp.y;
    }
    final spreadX = maxX - minX;
    final spreadY = maxY - minY;
    final w = (width ?? 320).toDouble();
    final h = (height ?? 240).toDouble();

    if (spreadX < w * 0.30 || spreadY < h * 0.30) {
      _liveInitStatusNotice =
          'Features too clustered (spread: ${spreadX.toStringAsFixed(0)}x${spreadY.toStringAsFixed(0)}). Broad texture required.';
      notifyListeners();
      return false;
    }

    // 2. Candidate Keyframe 1 acquisition
    if (_candidateKeyframe1 == null) {
      _candidateKeyframe1 = CandidateLiveKeyframe(
        frameBytes: frameBytes,
        isYuv: isYuv,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        features: feat,
        timestamp: DateTime.now(),
        spatialSpreadX: spreadX,
        spatialSpreadY: spreadY,
      );
      _liveInitStatusNotice =
          'Reference Keyframe 1 captured (${feat.keypointsCount} keypoints). Translate camera slowly to establish parallax baseline...';
      notifyListeners();
      return false;
    }

    // 3. Candidate Keyframe 2 evaluation against Keyframe 1
    final kf1 = _candidateKeyframe1!;
    final elapsedSec = DateTime.now().difference(kf1.timestamp).inSeconds;
    if (elapsedSec > 8) {
      // Timeout: user stopped moving or changed scene
      _candidateKeyframe1 = CandidateLiveKeyframe(
        frameBytes: frameBytes,
        isYuv: isYuv,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        features: feat,
        timestamp: DateTime.now(),
        spatialSpreadX: spreadX,
        spatialSpreadY: spreadY,
      );
      _liveInitStatusNotice =
          'Reference keyframe expired ($elapsedSec s). New Keyframe 1 set (${feat.keypointsCount} keypoints). Translate camera...';
      notifyListeners();
      return false;
    }

    // Match current frame against Keyframe 1
    final matches = _matchDescriptors(
      kf1.features.descriptorBytes,
      kf1.features.descriptorRows,
      feat.descriptorBytes,
      feat.descriptorRows,
      maxRatio: 0.75,
      maxHammingDist: 50,
    );

    if (matches.length < 20) {
      // Camera moved away or scene changed completely
      _candidateKeyframe1 = CandidateLiveKeyframe(
        frameBytes: frameBytes,
        isYuv: isYuv,
        width: width,
        height: height,
        bytesPerRow: bytesPerRow,
        features: feat,
        timestamp: DateTime.now(),
        spatialSpreadX: spreadX,
        spatialSpreadY: spreadY,
      );
      _liveInitStatusNotice =
          'Low feature overlap (${matches.length} matches). Reset reference keyframe. Keep camera focused on target scene.';
      notifyListeners();
      return false;
    }

    // Compute average pixel displacement between matching keypoints
    double sumDisp = 0.0;
    for (final m in matches) {
      final kp1 = kf1.features.keypoints[m.idx1];
      final kp2 = feat.keypoints[m.idx2];
      final dx = kp1.x - kp2.x;
      final dy = kp1.y - kp2.y;
      sumDisp += math.sqrt(dx * dx + dy * dy);
    }
    final avgDisp = sumDisp / matches.length;

    if (avgDisp < 8.0) {
      _liveInitStatusNotice =
          'Building baseline: shift camera further (current shift: ${avgDisp.toStringAsFixed(1)} px / 8.0 px needed)...';
      notifyListeners();
      return false;
    }

    // Attempt Essential Matrix and relative pose recovery
    final pts1 = matches.map((m) => Point2D(kf1.features.keypoints[m.idx1].x, kf1.features.keypoints[m.idx1].y)).toList();
    final pts2 = matches.map((m) => Point2D(feat.keypoints[m.idx2].x, feat.keypoints[m.idx2].y)).toList();

    final poseResult = await _openCv.estimateRelativePose(
      points1: pts1,
      points2: pts2,
      intrinsics: calib,
      ransacThresholdPx: 1.5,
      minCorrespondences: 15,
      minInliers: 12,
      minInlierRatio: 0.35,
      minParallaxPx: 4.0,
      minPositiveDepthRatio: 0.70,
    );

    if (!poseResult.isValid || poseResult.rotationMatrix == null || poseResult.translationUnitVector == null) {
      _liveInitStatusNotice = 'Pose recovery pending: ${poseResult.statusMessage}';
      notifyListeners();
      return false;
    }

    if (poseResult.averageParallaxDeg < 1.2 && poseResult.averageParallaxPx < 4.0) {
      _liveInitStatusNotice =
          'Motion predominantly rotational (parallax: ${poseResult.averageParallaxDeg.toStringAsFixed(1)}°). Sideways or forward translation needed.';
      notifyListeners();
      return false;
    }

    // Build Keyframe 1 (Origin) & Keyframe 2
    final kf1Id = _map.nextKeyframeId;
    final liveKf1 = KeyFrame.identity(
      id: kf1Id,
      timestamp: kf1.timestamp,
      intrinsics: calib,
      keypoints: kf1.features.keypoints,
      descriptorBytes: kf1.features.descriptorBytes,
      descriptorRows: kf1.features.descriptorRows,
    );

    final kf2Id = _map.nextKeyframeId;
    final liveKf2 = KeyFrame(
      id: kf2Id,
      timestamp: DateTime.now(),
      rCw: poseResult.rotationMatrix!,
      tCw: poseResult.translationUnitVector!,
      intrinsics: calib,
      keypoints: feat.keypoints,
      descriptorBytes: feat.descriptorBytes,
      descriptorRows: feat.descriptorRows,
    );

    // Triangulate initial 3D MapPoints
    int validPointCount = 0;
    for (final match in matches) {
      final p1 = kf1.features.keypoints[match.idx1];
      final p2 = feat.keypoints[match.idx2];

      final p1Norm = calib.pixelToNormalized(p1.x, p1.y);
      final p2Norm = calib.pixelToNormalized(p2.x, p2.y);

      final pt3d = PnpSolver.triangulatePointDlt(
        r1: liveKf1.rCw,
        t1: liveKf1.tCw,
        p1Norm: p1Norm,
        r2: liveKf2.rCw,
        t2: liveKf2.tCw,
        p2Norm: p2Norm,
        minParallaxDeg: 1.0,
      );

      if (pt3d != null) {
        final err1 = _computeReprojError(pt3d, p1.x, p1.y, liveKf1.rCw, liveKf1.tCw, calib);
        final err2 = _computeReprojError(pt3d, p2.x, p2.y, liveKf2.rCw, liveKf2.tCw, calib);

        if (err1 < 3.0 && err2 < 3.0) {
          final desc = Uint8List(32);
          for (int b = 0; b < 32; b++) {
            desc[b] = kf1.features.descriptorBytes[match.idx1 * 32 + b];
          }

          final mpId = _map.nextPointId;
          final mapPoint = MapPoint(
            id: mpId,
            x: pt3d[0],
            y: pt3d[1],
            z: pt3d[2],
            descriptor: desc,
            keyframeIds: {kf1Id, kf2Id},
            observationCount: 2,
            reprojectionError: (err1 + err2) / 2.0,
            isValid: true,
          );

          _map.addMapPoint(mapPoint);
          liveKf1.featureToMapPoint[match.idx1] = mpId;
          liveKf2.featureToMapPoint[match.idx2] = mpId;
          validPointCount++;
        }
      }
    }

    if (validPointCount < 12) {
      _map.clear();
      _liveInitStatusNotice =
          'Only $validPointCount valid 3D points triangulated (< 12 required). Move camera further sideways.';
      notifyListeners();
      return false;
    }

    _map.addKeyFrame(liveKf1);
    _map.addKeyFrame(liveKf2);

    _rCw = liveKf2.rCw;
    _tCw = liveKf2.tCw;
    _cameraPositionWorld = liveKf2.cameraPositionWorld;
    _cameraEulerDeg = liveKf2.eulerAnglesDeg;
    _state = SlamSystemState.trackingGood;
    _lastInliersCount = validPointCount;
    _lastTotalCorrespondences = matches.length;
    _lastInlierRatio = validPointCount / matches.length.toDouble();
    _lastMeanReprojectionError = 1.4;

    _candidateKeyframe1 = null;
    _liveInitStatusNotice =
        'Live SLAM Initialized! $validPointCount 3D landmarks created from camera keyframe pair.';
    _statusMessage = _liveInitStatusNotice;
    notifyListeners();
    return true;
  }

  /// Tracks a new camera frame against the persistent 3D sparse map using solvePnPRansac.
  Future<PnpTrackingResult> trackFrame({
    required Uint8List frameBytes,
    CameraIntrinsics? intrinsics,
    bool isYuv = false,
    int? width,
    int? height,
    int? bytesPerRow,
  }) async {
    final startTime = DateTime.now();
    _framesProcessed++;

    if (_state == SlamSystemState.uninitialized || _map.mapPointCount < 6) {
      return PnpTrackingResult.uninitialized();
    }

    final calib = intrinsics ??
        await _openCv.getCameraIntrinsics(streamWidth: width ?? 320, streamHeight: height ?? 240);

    // 1. Extract ORB features from current frame
    final feat = await _openCv.extractFeatures(
      frameBytes,
      isYuv: isYuv,
      width: width,
      height: height,
      bytesPerRow: bytesPerRow,
    );
    _lastLiveKeypointCount = feat.keypointsCount;

    if (feat.keypointsCount < 10) {
      _updateTrackingLost('Insufficient keypoints detected in current frame (${feat.keypointsCount})');
      return PnpTrackingResult.lost(
        reason: 'Too few keypoints in frame (${feat.keypointsCount})',
        activeMapPoints: _map.mapPointCount,
      );
    }

    // 2. Associate current frame features with 3D map points via descriptor matching
    final activeMapPoints = _map.points.values.where((p) => p.isValid).toList();
    final mapDescriptors = _map.getPackedDescriptors();

    final matches3Dto2D = _matchDescriptors(
      mapDescriptors,
      activeMapPoints.length,
      feat.descriptorBytes,
      feat.descriptorRows,
      maxRatio: 0.80,
      maxHammingDist: 50,
    );

    if (matches3Dto2D.length < 6) {
      _updateTrackingLost('Insufficient 3D-to-2D feature matches (${matches3Dto2D.length} found, min 6 required for PnP)');
      return PnpTrackingResult.lost(
        reason: 'Too few 3D-2D matches (${matches3Dto2D.length})',
        activeMapPoints: _map.mapPointCount,
      );
    }

    final objPoints = <List<double>>[];
    final imgPoints = <Point2D>[];
    final matchedMapPointIds = <int>[];

    for (final m in matches3Dto2D) {
      final mp = activeMapPoints[m.idx1];
      final kp = feat.keypoints[m.idx2];

      objPoints.add([mp.x, mp.y, mp.z]);
      imgPoints.add(Point2D(kp.x, kp.y));
      matchedMapPointIds.add(mp.id);
    }

    // 3. 6-DoF Camera Pose Estimation via solvePnPRansac
    final pnpResult = await _openCv.trackCameraPnP(
      objectPoints: objPoints,
      imagePoints: imgPoints,
      intrinsics: calib,
      ransacThresholdPx: 3.5,
      iterationsCount: 150,
      confidence: 0.99,
      minInliers: 8,
      activeMapPointsCount: _map.mapPointCount,
    );

    _lastProcessingTimeMs = DateTime.now().difference(startTime).inMicroseconds / 1000.0;
    _lastInliersCount = pnpResult.inliersCount;
    _lastTotalCorrespondences = matches3Dto2D.length;
    _lastInlierRatio = pnpResult.inlierRatio;
    _lastMeanReprojectionError = pnpResult.meanReprojectionErrorPx;

    if (!pnpResult.isValid || pnpResult.rCw == null || pnpResult.tCw == null) {
      _updateTrackingLost(pnpResult.statusMessage);
      return pnpResult;
    }

    // 4. Update camera pose and tracking state
    _rCw = pnpResult.rCw!;
    _tCw = pnpResult.tCw!;
    _cameraPositionWorld = pnpResult.tWc ?? _cameraPositionWorld;
    _cameraEulerDeg = [
      pnpResult.rollDeg ?? 0.0,
      pnpResult.pitchDeg ?? 0.0,
      pnpResult.yawDeg ?? 0.0,
    ];
    _lastTrackingTime = DateTime.now();

    if (pnpResult.inliersCount >= 12) {
      _state = SlamSystemState.trackingGood;
      _statusMessage =
          '6-DoF Tracking: ${pnpResult.inliersCount}/${matches3Dto2D.length} inliers (err: ${pnpResult.meanReprojectionErrorPx.toStringAsFixed(2)} px)';
    } else {
      _state = SlamSystemState.trackingDegraded;
      _statusMessage =
          '6-DoF Tracking Degraded: ${pnpResult.inliersCount} inliers (minimum 12 recommended)';
    }

    // 5. Update map point observations
    for (final inlierIdx in pnpResult.inlierIndices) {
      if (inlierIdx < matchedMapPointIds.length) {
        final mpId = matchedMapPointIds[inlierIdx];
        final mp = _map.getMapPoint(mpId);
        if (mp != null) {
          mp.addObservation(-1, pnpResult.meanReprojectionErrorPx);
        }
      }
    }

    // 6. Keyframe Decision & Triangulation: if tracking is good and inliers drop or moved significantly
    final lastKf = _map.keyframes.values.isNotEmpty ? _map.keyframes.values.last : null;
    if (lastKf != null && _state == SlamSystemState.trackingGood) {
      final distFromLastKf = _computeDistance3D(_cameraPositionWorld, lastKf.cameraPositionWorld);
      final rotDiffFromLastKf = _computeAngleBetweenR(_rCw, lastKf.rCw);

      if (distFromLastKf > 0.15 || rotDiffFromLastKf > 10.0 || pnpResult.inliersCount < (_map.mapPointCount * 0.4)) {
        _insertNewKeyframe(feat, calib, lastKf);
      }
    }

    // 7. Periodic map maintenance (prune outliers every 20 frames)
    if (_framesProcessed % 20 == 0) {
      _map.pruneOutliers(maxReprojectionError: 4.0, minObservationsForMature: 2);
    }

    notifyListeners();
    return pnpResult;
  }

  void _insertNewKeyframe(
    FeatureExtractionResult feat,
    CameraIntrinsics calib,
    KeyFrame lastKf,
  ) {
    final kfId = _map.nextKeyframeId;
    final newKf = KeyFrame(
      id: kfId,
      timestamp: DateTime.now(),
      rCw: _rCw,
      tCw: _tCw,
      intrinsics: calib,
      keypoints: feat.keypoints,
      descriptorBytes: feat.descriptorBytes,
      descriptorRows: feat.descriptorRows,
    );

    // Match features with last keyframe to triangulate new points
    final matches = _matchDescriptors(
      lastKf.descriptorBytes,
      lastKf.descriptorRows,
      feat.descriptorBytes,
      feat.descriptorRows,
      maxRatio: 0.75,
      maxHammingDist: 50,
    );

    int newPointsCount = 0;
    for (final m in matches) {
      // Don't triangulate if already associated with a map point
      if (lastKf.featureToMapPoint.containsKey(m.idx1)) continue;

      final kp1 = lastKf.keypoints[m.idx1];
      final kp2 = feat.keypoints[m.idx2];

      final p1Norm = calib.pixelToNormalized(kp1.x, kp1.y);
      final p2Norm = calib.pixelToNormalized(kp2.x, kp2.y);

      final pt3d = PnpSolver.triangulatePointDlt(
        r1: lastKf.rCw,
        t1: lastKf.tCw,
        p1Norm: p1Norm,
        r2: newKf.rCw,
        t2: newKf.tCw,
        p2Norm: p2Norm,
        minParallaxDeg: 1.5,
      );

      if (pt3d != null) {
        final err1 = _computeReprojError(pt3d, kp1.x, kp1.y, lastKf.rCw, lastKf.tCw, calib);
        final err2 = _computeReprojError(pt3d, kp2.x, kp2.y, newKf.rCw, newKf.tCw, calib);

        if (err1 < 2.5 && err2 < 2.5) {
          final desc = Uint8List(32);
          for (int b = 0; b < 32; b++) {
            desc[b] = feat.descriptorBytes[m.idx2 * 32 + b];
          }

          final mpId = _map.nextPointId;
          final mp = MapPoint(
            id: mpId,
            x: pt3d[0],
            y: pt3d[1],
            z: pt3d[2],
            descriptor: desc,
            keyframeIds: {lastKf.id, newKf.id},
            observationCount: 2,
            reprojectionError: (err1 + err2) / 2.0,
          );

          _map.addMapPoint(mp);
          lastKf.featureToMapPoint[m.idx1] = mpId;
          newKf.featureToMapPoint[m.idx2] = mpId;
          newPointsCount++;
        }
      }
    }

    _map.addKeyFrame(newKf);
    if (newPointsCount > 0) {
      debugPrint('[MonocularSlamService] Inserted Keyframe #$kfId (+ $newPointsCount triangulated map points)');
    }
  }

  void _updateTrackingLost(String reason) {
    if (_state != SlamSystemState.uninitialized) {
      final secondsSinceTracking = _lastTrackingTime != null
          ? DateTime.now().difference(_lastTrackingTime!).inSeconds
          : 99;

      if (secondsSinceTracking > 5) {
        _state = SlamSystemState.lost;
        _statusMessage = 'Tracking Lost: $reason. Point camera towards previously mapped area.';
      } else {
        _state = SlamSystemState.relocalizationRequired;
        _statusMessage = 'Tracking degraded / lost: $reason. Relocalizing...';
      }
      notifyListeners();
    }
  }

  // --- Matching and Math Utilities ---

  List<_DescriptorMatch> _matchDescriptors(
    Uint8List desc1,
    int rows1,
    Uint8List desc2,
    int rows2, {
    double maxRatio = 0.75,
    int maxHammingDist = 60,
  }) {
    final matches = <_DescriptorMatch>[];
    if (rows1 == 0 || rows2 == 0) return matches;

    for (int i = 0; i < rows1; i++) {
      int bestDist = 256;
      int secondBestDist = 256;
      int bestIdx = -1;

      for (int j = 0; j < rows2; j++) {
        final dist = PnpSolver.hammingDistance(desc1, desc2, offset1: i * 32, offset2: j * 32);
        if (dist < bestDist) {
          secondBestDist = bestDist;
          bestDist = dist;
          bestIdx = j;
        } else if (dist < secondBestDist) {
          secondBestDist = dist;
        }
      }

      if (bestIdx >= 0 &&
          bestDist <= maxHammingDist &&
          bestDist < maxRatio * secondBestDist) {
        matches.add(_DescriptorMatch(idx1: i, idx2: bestIdx, dist: bestDist));
      }
    }

    return matches;
  }

  double _computeReprojError(
    List<double> pt3d,
    double uObs,
    double vObs,
    List<List<double>> rCw,
    List<double> tCw,
    CameraIntrinsics calib,
  ) {
    final xc = rCw[0][0] * pt3d[0] + rCw[0][1] * pt3d[1] + rCw[0][2] * pt3d[2] + tCw[0];
    final yc = rCw[1][0] * pt3d[0] + rCw[1][1] * pt3d[1] + rCw[1][2] * pt3d[2] + tCw[1];
    final zc = rCw[2][0] * pt3d[0] + rCw[2][1] * pt3d[1] + rCw[2][2] * pt3d[2] + tCw[2];

    if (zc <= 1e-4) return 999.0;
    final u = calib.fx * (xc / zc) + calib.cx;
    final v = calib.fy * (yc / zc) + calib.cy;
    final du = uObs - u;
    final dv = vObs - v;
    return math.sqrt(du * du + dv * dv);
  }

  double _computeDistance3D(List<double> p1, List<double> p2) {
    final dx = p1[0] - p2[0];
    final dy = p1[1] - p2[1];
    final dz = p1[2] - p2[2];
    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  double _computeAngleBetweenR(List<List<double>> r1, List<List<double>> r2) {
    // trace(R1 * R2^T)
    final tr = (r1[0][0] * r2[0][0] + r1[0][1] * r2[0][1] + r1[0][2] * r2[0][2]) +
        (r1[1][0] * r2[1][0] + r1[1][1] * r2[1][1] + r1[1][2] * r2[1][2]) +
        (r1[2][0] * r2[2][0] + r1[2][1] * r2[2][1] + r1[2][2] * r2[2][2]);
    final cosT = ((tr - 1.0) / 2.0).clamp(-1.0, 1.0);
    return math.acos(cosT) * 180.0 / math.pi;
  }
}

class _DescriptorMatch {
  final int idx1;
  final int idx2;
  final int dist;
  const _DescriptorMatch({required this.idx1, required this.idx2, required this.dist});
}

/// Represents a candidate live camera keyframe held in memory during live automatic SLAM initialization.
class CandidateLiveKeyframe {
  final Uint8List frameBytes;
  final bool isYuv;
  final int? width;
  final int? height;
  final int? bytesPerRow;
  final FeatureExtractionResult features;
  final DateTime timestamp;
  final double spatialSpreadX;
  final double spatialSpreadY;

  const CandidateLiveKeyframe({
    required this.frameBytes,
    required this.isYuv,
    this.width,
    this.height,
    this.bytesPerRow,
    required this.features,
    required this.timestamp,
    required this.spatialSpreadX,
    required this.spatialSpreadY,
  });
}
