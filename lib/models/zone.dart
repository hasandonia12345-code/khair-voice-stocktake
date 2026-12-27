class Zone {
  final String id;
  final String name;
  final DateTime createdAt;

  const Zone({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  Zone copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
  }) {
    return Zone(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'name': name,
      'created_at': createdAt.toUtc().toIso8601String(),
    };
  }

  factory Zone.fromMap(Map<String, Object?> map) {
    return Zone(
      id: map['id'] as String,
      name: map['name'] as String,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

class ZoneSummary {
  final Zone zone;
  final int itemCount;
  final double totalPieces;
  final int pendingAudioCount;
  final int parsedCount;

  const ZoneSummary({
    required this.zone,
    required this.itemCount,
    required this.totalPieces,
    required this.pendingAudioCount,
    this.parsedCount = 0,
  });
}
