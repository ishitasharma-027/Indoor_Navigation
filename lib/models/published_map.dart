/// Model representing a published map version and synchronization state.
class PublishedMapVersion {
  final int version;
  final String buildingId;
  final String? changeSummary;
  final DateTime publishedAt;
  final String? publishedBy;
  final Map<String, dynamic> snapshotJson;

  const PublishedMapVersion({
    required this.version,
    required this.buildingId,
    this.changeSummary,
    required this.publishedAt,
    this.publishedBy,
    required this.snapshotJson,
  });

  factory PublishedMapVersion.fromJson(Map<String, dynamic> json) {
    return PublishedMapVersion(
      version: (json['version'] as num?)?.toInt() ?? 1,
      buildingId: json['building_id'] as String? ?? json['buildingId'] as String? ?? '',
      changeSummary: json['change_summary'] as String? ?? json['changeSummary'] as String?,
      publishedAt: json['published_at'] != null
          ? DateTime.tryParse(json['published_at'] as String) ?? DateTime.now()
          : (json['publishedAt'] != null
              ? DateTime.tryParse(json['publishedAt'] as String) ?? DateTime.now()
              : DateTime.now()),
      publishedBy: json['published_by'] as String? ?? json['publishedBy'] as String?,
      snapshotJson: json['snapshot_json'] as Map<String, dynamic>? ??
          json['snapshotJson'] as Map<String, dynamic>? ??
          {},
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'building_id': buildingId,
        'change_summary': changeSummary,
        'published_at': publishedAt.toIso8601String(),
        'published_by': publishedBy,
        'snapshot_json': snapshotJson,
      };
}

/// Status of backend data synchronization on the client.
enum SyncStatus {
  idle,
  checking,
  downloading,
  upToDate,
  updated,
  offlineCached,
  error,
}

extension SyncStatusLabel on SyncStatus {
  String get label {
    switch (this) {
      case SyncStatus.idle:
        return 'Ready';
      case SyncStatus.checking:
        return 'Checking for updates...';
      case SyncStatus.downloading:
        return 'Downloading published map...';
      case SyncStatus.upToDate:
        return 'Up to date';
      case SyncStatus.updated:
        return 'Map updated!';
      case SyncStatus.offlineCached:
        return 'Offline (Using local cache)';
      case SyncStatus.error:
        return 'Sync error';
    }
  }
}
