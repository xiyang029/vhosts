enum HostRuleMatchType {
  exact('exact', '精准'),
  suffix('suffix', '后缀');

  const HostRuleMatchType(this.value, this.label);

  final String value;
  final String label;

  static HostRuleMatchType fromValue(String? value) {
    return HostRuleMatchType.values.firstWhere(
      (type) => type.value == value,
      orElse: () => HostRuleMatchType.exact,
    );
  }
}

class HostRule {
  const HostRule({
    required this.id,
    required this.domain,
    required this.matchType,
    required this.targetIp,
    required this.enabled,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String domain;
  final HostRuleMatchType matchType;
  final String targetIp;
  final bool enabled;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory HostRule.fromJson(Map<dynamic, dynamic> json) {
    final rawDomain = json['domain'] as String;
    final legacyWildcard = rawDomain.startsWith('*.');
    return HostRule(
      id: json['id'] as String,
      domain: legacyWildcard ? rawDomain.substring(2) : rawDomain,
      matchType: HostRuleMatchType.fromValue(
        json['matchType'] as String? ??
            (legacyWildcard ? HostRuleMatchType.suffix.value : null),
      ),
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
      matchType: matchType,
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
      'matchType': matchType.value,
      'targetIp': targetIp,
      'enabled': enabled,
      'note': note,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }
}