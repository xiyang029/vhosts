enum HostRuleMatchType {
  exact('精准'),
  suffix('后缀');

  const HostRuleMatchType(this.label);

  final String label;
}

class HostRule {
  const HostRule({
    required this.id,
    required this.domain,
    required this.matchType,
    required this.targetIp,
    required this.enabled,
    required this.note,
  });

  final String id;
  final String domain;
  final HostRuleMatchType matchType;
  final String targetIp;
  final bool enabled;
  final String note;

  factory HostRule.fromJson(Map<dynamic, dynamic> json) {
    final domain = json['domain'] as String;
    if (domain.contains('*')) {
      throw const FormatException('Hosts domains cannot contain wildcards');
    }
    final matchType = switch (json['matchType']) {
      'exact' => HostRuleMatchType.exact,
      'suffix' => HostRuleMatchType.suffix,
      _ => throw const FormatException('Invalid hosts match type'),
    };
    return HostRule(
      id: json['id'] as String,
      domain: domain,
      matchType: matchType,
      targetIp: json['targetIp'] as String,
      enabled: json['enabled'] as bool,
      note: json['note'] as String,
    );
  }

  HostRule copyWith({required bool enabled}) {
    return HostRule(
      id: id,
      domain: domain,
      matchType: matchType,
      targetIp: targetIp,
      enabled: enabled,
      note: note,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'domain': domain,
      'matchType': matchType.name,
      'targetIp': targetIp,
      'enabled': enabled,
      'note': note,
    };
  }
}
