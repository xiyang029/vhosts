class HostRule {
  const HostRule({
    required this.id,
    required this.domain,
    required this.targetIp,
    required this.enabled,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String domain;
  final String targetIp;
  final bool enabled;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory HostRule.fromJson(Map<dynamic, dynamic> json) {
    return HostRule(
      id: json['id'] as String,
      domain: json['domain'] as String,
      targetIp: json['targetIp'] as String,
      enabled: json['enabled'] as bool,
      note: json['note'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }

  HostRule copyWith({bool? enabled, DateTime? updatedAt}) {
    return HostRule(
      id: id,
      domain: domain,
      targetIp: targetIp,
      enabled: enabled ?? this.enabled,
      note: note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'domain': domain,
      'targetIp': targetIp,
      'enabled': enabled,
      'note': note,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }
}
