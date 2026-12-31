class AuditLogEntry {
  final String id;
  final String itemId;
  final String barcode;
  final String itemName;
  final String action;
  final double? oldQuantity;
  final double? newQuantity;
  final DateTime createdAt;

  const AuditLogEntry({
    required this.id,
    required this.itemId,
    required this.barcode,
    required this.itemName,
    required this.action,
    this.oldQuantity,
    this.newQuantity,
    required this.createdAt,
  });

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'item_id': itemId,
      'barcode': barcode,
      'item_name': itemName,
      'action': action,
      'old_quantity': oldQuantity,
      'new_quantity': newQuantity,
      'created_at': createdAt.toUtc().toIso8601String(),
    };
  }

  factory AuditLogEntry.fromMap(Map<String, Object?> map) {
    return AuditLogEntry(
      id: map['id'] as String,
      itemId: map['item_id'] as String,
      barcode: (map['barcode'] as String?) ?? '',
      itemName: (map['item_name'] as String?) ?? '',
      action: (map['action'] as String?) ?? '',
      oldQuantity: (map['old_quantity'] as num?)?.toDouble(),
      newQuantity: (map['new_quantity'] as num?)?.toDouble(),
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}
