import 'package:flutter/material.dart';

/// Represents a physical building with multiple floors.
class Building {
  final String id;
  final String name;
  final String code;
  final String description;
  final double scalePixelsPerMeter;
  final int publishedVersion;
  final DateTime? publishedAt;
  final bool isDraft;
  final List<Floor> floors;
  final List<InterFloorConnection> interFloorConnections;

  const Building({
    required this.id,
    required this.name,
    required this.code,
    required this.description,
    required this.scalePixelsPerMeter,
    this.publishedVersion = 1,
    this.publishedAt,
    this.isDraft = false,
    required this.floors,
    required this.interFloorConnections,
  });

  Floor? getFloorById(String floorId) {
    for (final floor in floors) {
      if (floor.id == floorId) return floor;
      if (floorId == 'floor_0' && (floor.id == 'floor_g' || floor.level == 0)) return floor;
      if (floorId == 'floor_g' && (floor.id == 'floor_0' || floor.level == 0)) return floor;
    }
    return null;
  }

  Floor? getFloorByLevel(int level) {
    for (final floor in floors) {
      if (floor.level == level) return floor;
    }
    return null;
  }

  Destination? getDestinationById(String destId) {
    for (final floor in floors) {
      for (final dest in floor.destinations) {
        if (dest.id == destId) return dest;
      }
    }
    return null;
  }

  Building copyWith({
    String? id,
    String? name,
    String? code,
    String? description,
    double? scalePixelsPerMeter,
    int? publishedVersion,
    DateTime? publishedAt,
    bool? isDraft,
    List<Floor>? floors,
    List<InterFloorConnection>? interFloorConnections,
  }) {
    return Building(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      description: description ?? this.description,
      scalePixelsPerMeter: scalePixelsPerMeter ?? this.scalePixelsPerMeter,
      publishedVersion: publishedVersion ?? this.publishedVersion,
      publishedAt: publishedAt ?? this.publishedAt,
      isDraft: isDraft ?? this.isDraft,
      floors: floors ?? this.floors,
      interFloorConnections:
          interFloorConnections ?? this.interFloorConnections,
    );
  }

  factory Building.fromJson(Map<String, dynamic> json) {
    final buildingMap = json['building'] as Map<String, dynamic>? ?? json;
    return Building(
      id: buildingMap['id'] as String? ?? 'bld_1',
      name: buildingMap['name'] as String? ?? 'Campus Building',
      code: buildingMap['code'] as String? ?? 'BLD',
      description: buildingMap['description'] as String? ?? '',
      scalePixelsPerMeter: (buildingMap['scalePixelsPerMeter'] as num?)?.toDouble() ?? 10.0,
      publishedVersion: (buildingMap['publishedVersion'] as num?)?.toInt() ??
          (buildingMap['published_version'] as num?)?.toInt() ??
          1,
      publishedAt: buildingMap['publishedAt'] != null
          ? DateTime.tryParse(buildingMap['publishedAt'] as String)
          : (buildingMap['published_at'] != null
              ? DateTime.tryParse(buildingMap['published_at'] as String)
              : null),
      isDraft: buildingMap['isDraft'] as bool? ?? buildingMap['is_draft'] as bool? ?? false,
      floors: (buildingMap['floors'] as List<dynamic>?)
              ?.map((f) => Floor.fromJson(f as Map<String, dynamic>))
              .toList() ??
          [],
      interFloorConnections: (buildingMap['interFloorConnections'] as List<dynamic>?)
              ?.map((c) => InterFloorConnection.fromJson(c as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'description': description,
        'scalePixelsPerMeter': scalePixelsPerMeter,
        'publishedVersion': publishedVersion,
        'publishedAt': publishedAt?.toIso8601String(),
        'isDraft': isDraft,
        'floors': floors.map((f) => f.toJson()).toList(),
        'interFloorConnections':
            interFloorConnections.map((c) => c.toJson()).toList(),
      };
}

/// Represents one floor level inside a building.
class Floor {
  final String id;
  final String name;
  final String shortName;
  final int level;
  final double width;
  final double height;
  final String? mapImageUrl;
  final String? mapImagePath;
  final bool isDraft;
  final List<Room> rooms;
  final List<WallSegment> walls;
  final List<Destination> destinations;
  final List<RawNavNode> nodes;
  final List<RawNavEdge> edges;
  final List<VisualLandmark> landmarks;

  const Floor({
    required this.id,
    required this.name,
    required this.shortName,
    required this.level,
    required this.width,
    required this.height,
    this.mapImageUrl,
    this.mapImagePath,
    this.isDraft = false,
    required this.rooms,
    required this.walls,
    required this.destinations,
    required this.nodes,
    required this.edges,
    this.landmarks = const [],
  });

  Floor copyWith({
    String? id,
    String? name,
    String? shortName,
    int? level,
    double? width,
    double? height,
    String? mapImageUrl,
    String? mapImagePath,
    bool? isDraft,
    List<Room>? rooms,
    List<WallSegment>? walls,
    List<Destination>? destinations,
    List<RawNavNode>? nodes,
    List<RawNavEdge>? edges,
    List<VisualLandmark>? landmarks,
  }) {
    return Floor(
      id: id ?? this.id,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      level: level ?? this.level,
      width: width ?? this.width,
      height: height ?? this.height,
      mapImageUrl: mapImageUrl ?? this.mapImageUrl,
      mapImagePath: mapImagePath ?? this.mapImagePath,
      isDraft: isDraft ?? this.isDraft,
      rooms: rooms ?? this.rooms,
      walls: walls ?? this.walls,
      destinations: destinations ?? this.destinations,
      nodes: nodes ?? this.nodes,
      edges: edges ?? this.edges,
      landmarks: landmarks ?? this.landmarks,
    );
  }

  factory Floor.fromJson(Map<String, dynamic> json) {
    return Floor(
      id: json['id'] as String,
      name: json['name'] as String,
      shortName: json['shortName'] as String? ?? json['name'] as String,
      level: json['level'] as int? ?? 0,
      width: (json['width'] as num?)?.toDouble() ?? 700.0,
      height: (json['height'] as num?)?.toDouble() ?? 500.0,
      mapImageUrl: json['mapImageUrl'] as String? ?? json['map_image_url'] as String?,
      mapImagePath: json['mapImagePath'] as String? ?? json['map_image_path'] as String?,
      isDraft: json['isDraft'] as bool? ?? json['is_draft'] as bool? ?? false,
      rooms: (json['rooms'] as List<dynamic>?)
              ?.map((r) => Room.fromJson(r as Map<String, dynamic>))
              .toList() ??
          [],
      walls: (json['walls'] as List<dynamic>?)
              ?.map((w) => WallSegment.fromJson(w as Map<String, dynamic>))
              .toList() ??
          [],
      destinations: (json['destinations'] as List<dynamic>?)
              ?.map((d) => Destination.fromJson(d as Map<String, dynamic>))
              .toList() ??
          [],
      nodes: (json['nodes'] as List<dynamic>?)
              ?.map((n) => RawNavNode.fromJson(n as Map<String, dynamic>))
              .toList() ??
          [],
      edges: (json['edges'] as List<dynamic>?)
              ?.map((e) => RawNavEdge.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      landmarks: (json['landmarks'] as List<dynamic>?)
              ?.map((l) => VisualLandmark.fromJson(l as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'shortName': shortName,
        'level': level,
        'width': width,
        'height': height,
        'mapImageUrl': mapImageUrl,
        'mapImagePath': mapImagePath,
        'isDraft': isDraft,
        'rooms': rooms.map((r) => r.toJson()).toList(),
        'walls': walls.map((w) => w.toJson()).toList(),
        'destinations': destinations.map((d) => d.toJson()).toList(),
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'edges': edges.map((e) => e.toJson()).toList(),
        'landmarks': landmarks.map((l) => l.toJson()).toList(),
      };
}

/// Represents an indoor room, lab, or facility.
class Room {
  final String id;
  final String name;
  final String code;
  final String category;
  final double x;
  final double y;
  final double width;
  final double height;
  final double doorX;
  final double doorY;
  final Color color;

  const Room({
    required this.id,
    required this.name,
    required this.code,
    required this.category,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.doorX,
    required this.doorY,
    required this.color,
  });

  Rect get rect => Rect.fromLTWH(x, y, width, height);
  Offset get doorOffset => Offset(doorX, doorY);
  Offset get center => Offset(x + width / 2, y + height / 2);

  factory Room.fromJson(Map<String, dynamic> json) {
    Color parsedColor = Colors.blueGrey.shade50;
    if (json['color'] != null) {
      final hex = (json['color'] as String).replaceAll('#', '');
      if (hex.length == 6) {
        parsedColor = Color(int.parse('0xFF$hex'));
      } else if (hex.length == 8) {
        parsedColor = Color(int.parse('0x$hex'));
      }
    }

    return Room(
      id: json['id'] as String,
      name: json['name'] as String,
      code: json['code'] as String? ?? '',
      category: json['category'] as String? ?? 'general',
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      width: (json['width'] as num).toDouble(),
      height: (json['height'] as num).toDouble(),
      doorX: (json['doorX'] as num).toDouble(),
      doorY: (json['doorY'] as num).toDouble(),
      color: parsedColor,
    );
  }

  Room copyWith({
    String? id,
    String? name,
    String? code,
    String? category,
    double? x,
    double? y,
    double? width,
    double? height,
    double? doorX,
    double? doorY,
    Color? color,
  }) {
    return Room(
      id: id ?? this.id,
      name: name ?? this.name,
      code: code ?? this.code,
      category: category ?? this.category,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      doorX: doorX ?? this.doorX,
      doorY: doorY ?? this.doorY,
      color: color ?? this.color,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'category': category,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'doorX': doorX,
        'doorY': doorY,
        'color': '#${color.toARGB32().toRadixString(16).padLeft(8, '0')}',
      };
}

/// Represents an architectural wall segment.
class WallSegment {
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  const WallSegment({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  Offset get start => Offset(x1, y1);
  Offset get end => Offset(x2, y2);

  factory WallSegment.fromJson(Map<String, dynamic> json) {
    return WallSegment(
      x1: (json['x1'] as num).toDouble(),
      y1: (json['y1'] as num).toDouble(),
      x2: (json['x2'] as num).toDouble(),
      y2: (json['y2'] as num).toDouble(),
    );
  }

  WallSegment copyWith({
    double? x1,
    double? y1,
    double? x2,
    double? y2,
  }) {
    return WallSegment(
      x1: x1 ?? this.x1,
      y1: y1 ?? this.y1,
      x2: x2 ?? this.x2,
      y2: y2 ?? this.y2,
    );
  }

  Map<String, dynamic> toJson() => {'x1': x1, 'y1': y1, 'x2': x2, 'y2': y2};
}

/// Named points of interest (POI) users can select to navigate to.
class Destination {
  final String id;
  final String name;
  final String category;
  final String floorId;
  final String nodeId;
  final double x;
  final double y;
  final String description;
  final bool isDraft;

  const Destination({
    required this.id,
    required this.name,
    required this.category,
    required this.floorId,
    required this.nodeId,
    required this.x,
    required this.y,
    required this.description,
    this.isDraft = false,
  });

  Offset get offset => Offset(x, y);

  IconData get iconData {
    switch (category.toLowerCase()) {
      case 'entrance':
        return Icons.login_rounded;
      case 'laboratory':
        return Icons.biotech_rounded;
      case 'classroom':
        return Icons.school_rounded;
      case 'library':
        return Icons.local_library_rounded;
      case 'office':
        return Icons.business_center_rounded;
      case 'auditorium':
        return Icons.theater_comedy_rounded;
      case 'staircase':
        return Icons.stairs_rounded;
      case 'washroom':
        return Icons.wc_rounded;
      case 'facility':
        return Icons.water_drop_rounded;
      case 'lift':
        return Icons.elevator_rounded;
      default:
        return Icons.place_rounded;
    }
  }

  factory Destination.fromJson(Map<String, dynamic> json) {
    final parsedNodeId = (json['nodeId'] as String?) ??
        (json['node_id'] as String?) ??
        (json['associatedNodeId'] as String?) ??
        (json['associated_node_id'] as String?) ??
        '';
    return Destination(
      id: json['id'] as String,
      name: json['name'] as String,
      category: json['category'] as String? ?? 'general',
      floorId: json['floorId'] as String? ?? json['floor_id'] as String? ?? '',
      nodeId: parsedNodeId,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      description: json['description'] as String? ?? '',
      isDraft: json['isDraft'] as bool? ?? json['is_draft'] as bool? ?? false,
    );
  }

  Destination copyWith({
    String? id,
    String? name,
    String? category,
    String? floorId,
    String? nodeId,
    double? x,
    double? y,
    String? description,
    bool? isDraft,
  }) {
    return Destination(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      floorId: floorId ?? this.floorId,
      nodeId: nodeId ?? this.nodeId,
      x: x ?? this.x,
      y: y ?? this.y,
      description: description ?? this.description,
      isDraft: isDraft ?? this.isDraft,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'floorId': floorId,
        'nodeId': nodeId,
        'x': x,
        'y': y,
        'description': description,
        'isDraft': isDraft,
      };
}

/// Inter-floor vertical transportation (stairs and elevators).
class InterFloorConnection {
  final String id;
  final String name;
  final String type; // 'staircase' or 'lift'
  final String fromFloorId;
  final String toFloorId;
  final String fromNodeId;
  final String toNodeId;
  final bool bidirectional;
  final double travelCost;
  final String instruction;

  const InterFloorConnection({
    required this.id,
    required this.name,
    required this.type,
    required this.fromFloorId,
    required this.toFloorId,
    required this.fromNodeId,
    required this.toNodeId,
    required this.bidirectional,
    required this.travelCost,
    required this.instruction,
  });

  factory InterFloorConnection.fromJson(Map<String, dynamic> json) {
    return InterFloorConnection(
      id: json['id'] as String,
      name: json['name'] as String,
      type: json['type'] as String? ?? 'staircase',
      fromFloorId: json['fromFloorId'] as String,
      toFloorId: json['toFloorId'] as String,
      fromNodeId: json['fromNodeId'] as String,
      toNodeId: json['toNodeId'] as String,
      bidirectional: json['bidirectional'] as bool? ?? true,
      travelCost: (json['travelCost'] as num?)?.toDouble() ?? 10.0,
      instruction: json['instruction'] as String? ?? 'Transition floors',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'fromFloorId': fromFloorId,
        'toFloorId': toFloorId,
        'fromNodeId': fromNodeId,
        'toNodeId': toNodeId,
        'bidirectional': bidirectional,
        'travelCost': travelCost,
        'instruction': instruction,
      };
}

/// Node representation in JSON before graph compilation.
class RawNavNode {
  final String id;
  final double x;
  final double y;
  final String floorId;
  final String name;
  final String type;

  const RawNavNode({
    required this.id,
    required this.x,
    required this.y,
    required this.floorId,
    required this.name,
    required this.type,
  });

  factory RawNavNode.fromJson(Map<String, dynamic> json) {
    return RawNavNode(
      id: json['id'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      floorId: json['floorId'] as String,
      name: json['name'] as String? ?? '',
      type: json['type'] as String? ?? 'corridor',
    );
  }

  RawNavNode copyWith({
    String? id,
    double? x,
    double? y,
    String? floorId,
    String? name,
    String? type,
  }) {
    return RawNavNode(
      id: id ?? this.id,
      x: x ?? this.x,
      y: y ?? this.y,
      floorId: floorId ?? this.floorId,
      name: name ?? this.name,
      type: type ?? this.type,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': x,
        'y': y,
        'floorId': floorId,
        'name': name,
        'type': type,
      };
}

/// Edge representation in JSON before graph compilation.
class RawNavEdge {
  final String from;
  final String to;
  final bool walkable;

  const RawNavEdge({
    required this.from,
    required this.to,
    required this.walkable,
  });

  factory RawNavEdge.fromJson(Map<String, dynamic> json) {
    return RawNavEdge(
      from: json['from'] as String,
      to: json['to'] as String,
      walkable: json['walkable'] as bool? ?? true,
    );
  }

  RawNavEdge copyWith({
    String? from,
    String? to,
    bool? walkable,
  }) {
    return RawNavEdge(
      from: from ?? this.from,
      to: to ?? this.to,
      walkable: walkable ?? this.walkable,
    );
  }

  Map<String, dynamic> toJson() => {
        'from': from,
        'to': to,
        'walkable': walkable,
      };
}

/// A 2D feature keypoint extracted from an image.
class LandmarkKeypoint {
  final double x;
  final double y;
  final double size;
  final double angle;
  final double response;

  const LandmarkKeypoint({
    required this.x,
    required this.y,
    this.size = 10.0,
    this.angle = 0.0,
    this.response = 1.0,
  });

  factory LandmarkKeypoint.fromJson(Map<String, dynamic> json) {
    return LandmarkKeypoint(
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      size: (json['size'] as num?)?.toDouble() ?? 10.0,
      angle: (json['angle'] as num?)?.toDouble() ?? 0.0,
      response: (json['response'] as num?)?.toDouble() ?? 1.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'size': size,
        'angle': angle,
        'response': response,
      };
}

/// Visual Landmark pinned on a 2D floor map with associated OpenCV ORB features.
class VisualLandmark {
  final String id;
  final String name;
  final String floorId;
  final double x;
  final double y;
  final double facingAngleDeg; // Direction the landmark is observed from
  final String? imagePath;
  final String? imageUrl;
  final String? descriptorBase64;
  final int descriptorRows;
  final int descriptorCols;
  final int keypointCount;
  final List<LandmarkKeypoint> keypoints;
  final String category; // 'door', 'signboard', 'entrance', 'staircase', 'lift', 'general'
  final String? associatedNodeId;
  final bool isDraft;

  const VisualLandmark({
    required this.id,
    required this.name,
    required this.floorId,
    required this.x,
    required this.y,
    this.facingAngleDeg = 0.0,
    this.imagePath,
    this.imageUrl,
    this.descriptorBase64,
    this.descriptorRows = 0,
    this.descriptorCols = 32,
    this.keypointCount = 0,
    this.keypoints = const [],
    this.category = 'general',
    this.associatedNodeId,
    this.isDraft = false,
  });

  Offset get offset => Offset(x, y);

  VisualLandmark copyWith({
    String? id,
    String? name,
    String? floorId,
    double? x,
    double? y,
    double? facingAngleDeg,
    String? imagePath,
    String? imageUrl,
    String? descriptorBase64,
    int? descriptorRows,
    int? descriptorCols,
    int? keypointCount,
    List<LandmarkKeypoint>? keypoints,
    String? category,
    String? associatedNodeId,
    bool? isDraft,
  }) {
    return VisualLandmark(
      id: id ?? this.id,
      name: name ?? this.name,
      floorId: floorId ?? this.floorId,
      x: x ?? this.x,
      y: y ?? this.y,
      facingAngleDeg: facingAngleDeg ?? this.facingAngleDeg,
      imagePath: imagePath ?? this.imagePath,
      imageUrl: imageUrl ?? this.imageUrl,
      descriptorBase64: descriptorBase64 ?? this.descriptorBase64,
      descriptorRows: descriptorRows ?? this.descriptorRows,
      descriptorCols: descriptorCols ?? this.descriptorCols,
      keypointCount: keypointCount ?? this.keypointCount,
      keypoints: keypoints ?? this.keypoints,
      category: category ?? this.category,
      associatedNodeId: associatedNodeId ?? this.associatedNodeId,
      isDraft: isDraft ?? this.isDraft,
    );
  }

  factory VisualLandmark.fromJson(Map<String, dynamic> json) {
    return VisualLandmark(
      id: json['id'] as String,
      name: json['name'] as String,
      floorId: json['floorId'] as String? ?? json['floor_id'] as String? ?? '',
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      facingAngleDeg: (json['facingAngleDeg'] as num?)?.toDouble() ??
          (json['facing_angle_deg'] as num?)?.toDouble() ??
          0.0,
      imagePath: json['imagePath'] as String? ?? json['image_storage_path'] as String?,
      imageUrl: json['imageUrl'] as String? ?? json['image_url'] as String?,
      descriptorBase64: json['descriptorBase64'] as String? ?? json['descriptor_base64'] as String?,
      descriptorRows: json['descriptorRows'] as int? ?? json['descriptor_rows'] as int? ?? 0,
      descriptorCols: json['descriptorCols'] as int? ?? json['descriptor_cols'] as int? ?? 32,
      keypointCount: json['keypointCount'] as int? ?? json['keypoint_count'] as int? ?? 0,
      keypoints: (json['keypoints'] as List<dynamic>?)
              ?.map((k) => LandmarkKeypoint.fromJson(k as Map<String, dynamic>))
              .toList() ??
          (json['keypoints_json'] as List<dynamic>?)
              ?.map((k) => LandmarkKeypoint.fromJson(k as Map<String, dynamic>))
              .toList() ??
          [],
      category: json['category'] as String? ?? 'general',
      associatedNodeId: json['associatedNodeId'] as String? ?? json['associated_node_id'] as String?,
      isDraft: json['isDraft'] as bool? ?? json['is_draft'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'floorId': floorId,
        'x': x,
        'y': y,
        'facingAngleDeg': facingAngleDeg,
        'imagePath': imagePath,
        'imageUrl': imageUrl,
        'descriptorBase64': descriptorBase64,
        'descriptorRows': descriptorRows,
        'descriptorCols': descriptorCols,
        'keypointCount': keypointCount,
        'keypoints': keypoints.map((k) => k.toJson()).toList(),
        'category': category,
        'associatedNodeId': associatedNodeId,
        'isDraft': isDraft,
      };
}
