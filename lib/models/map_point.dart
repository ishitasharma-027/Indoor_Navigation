import 'dart:typed_data';

/// Represents a persistent 3D sparse landmark in the monocular SLAM world coordinate frame.
///
/// World coordinate frame convention:
/// - Coincides with the camera reference frame of Keyframe 1 ($C_1$).
/// - $+X$ points right, $+Y$ points down, $+Z$ points forward into the scene.
/// - Metric scale is scale-free / unit-arbitrary until Milestone 4 scale alignment.
class MapPoint {
  final int id;
  double x;
  double y;
  double z;
  final Uint8List descriptor; // 32-byte ORB descriptor
  final Set<int> keyframeIds; // Keyframes that have observed this 3D point
  int observationCount;
  double reprojectionError;
  bool isValid;
  final DateTime createdAt;
  DateTime lastObservedAt;

  MapPoint({
    required this.id,
    required this.x,
    required this.y,
    required this.z,
    required this.descriptor,
    Set<int>? keyframeIds,
    this.observationCount = 1,
    this.reprojectionError = 0.0,
    this.isValid = true,
    DateTime? createdAt,
    DateTime? lastObservedAt,
  })  : keyframeIds = keyframeIds ?? <int>{},
        createdAt = createdAt ?? DateTime.now(),
        lastObservedAt = lastObservedAt ?? DateTime.now();

  List<double> get position => [x, y, z];

  void updatePosition(double newX, double newY, double newZ) {
    x = newX;
    y = newY;
    z = newZ;
  }

  void addObservation(int keyframeId, double err) {
    keyframeIds.add(keyframeId);
    observationCount++;
    // Running average of reprojection error
    reprojectionError = (reprojectionError * (observationCount - 1) + err) / observationCount;
    lastObservedAt = DateTime.now();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'z': z,
        'descriptorBytes': descriptor.toList(),
        'keyframeIds': keyframeIds.toList(),
        'observationCount': observationCount,
        'reprojectionError': reprojectionError,
        'isValid': isValid,
        'createdAt': createdAt.toIso8601String(),
        'lastObservedAt': lastObservedAt.toIso8601String(),
      };

  factory MapPoint.fromJson(Map<String, dynamic> json) {
    return MapPoint(
      id: json['id'] as int,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      z: (json['z'] as num).toDouble(),
      descriptor: Uint8List.fromList(
          (json['descriptorBytes'] as List<dynamic>).cast<int>()),
      keyframeIds: (json['keyframeIds'] as List<dynamic>?)?.cast<int>().toSet(),
      observationCount: json['observationCount'] as int? ?? 1,
      reprojectionError: (json['reprojectionError'] as num?)?.toDouble() ?? 0.0,
      isValid: json['isValid'] as bool? ?? true,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String)
          : null,
      lastObservedAt: json['lastObservedAt'] != null
          ? DateTime.tryParse(json['lastObservedAt'] as String)
          : null,
    );
  }

  @override
  String toString() =>
      'MapPoint(#$id: [$x, $y, $z], obs: $observationCount, err: ${reprojectionError.toStringAsFixed(2)}px, valid: $isValid)';
}
