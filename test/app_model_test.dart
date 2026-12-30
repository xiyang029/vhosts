import 'package:flutter_test/flutter_test.dart';

import 'package:vhosts/features/dns/domain/dns_profile.dart';
import 'package:vhosts/features/hosts/domain/host_rule.dart';
import 'package:vhosts/shared/utils/app_utils.dart';

void main() {
  group('isValidDnsServer', () {
    test('accepts traditional DNS server addresses', () {
      expect(isValidDnsServer('223.5.5.5'), isTrue);
      expect(isValidDnsServer('dns.google'), isTrue);
      expect(isValidDnsServer('  dns://223.6.6.6  '), isTrue);
    });

    test('rejects DoH URLs and malformed addresses', () {
      expect(isValidDnsServer('https://dns.alidns.com/dns-query'), isFalse);
      expect(isValidDnsServer('http://dns.google/dns-query'), isFalse);
      expect(isValidDnsServer('not a server'), isFalse);
      expect(isValidDnsServer(''), isFalse);
    });
  });

  test('HostRule serializes exact and suffix match types', () {
    final exact = HostRule.fromJson(<String, dynamic>{
      'id': 'hr_1',
      'domain': 'example.com',
      'matchType': 'exact',
      'targetIp': '1.2.3.4',
      'enabled': true,
      'note': '',
      'createdAt': '2026-01-01T00:00:00.000',
      'updatedAt': '2026-01-01T00:00:00.000',
    });
    expect(exact.matchType, HostRuleMatchType.exact);
    final json = exact.toJson();
    expect(json['matchType'], 'exact');
    expect(json.containsKey('createdAt'), isFalse);
    expect(json.containsKey('updatedAt'), isFalse);

    final suffix = HostRule.fromJson(<String, dynamic>{
      'id': 'hr_2',
      'domain': 'example.com',
      'matchType': 'suffix',
      'targetIp': '1.2.3.4',
      'enabled': true,
      'note': '',
    });
    expect(suffix.matchType, HostRuleMatchType.suffix);
    expect(suffix.toJson()['matchType'], 'suffix');
  });

  test('HostRule rejects removed formats', () {
    final rule = <String, dynamic>{
      'id': 'hr_1',
      'domain': '*.example.com',
      'targetIp': '1.2.3.4',
      'enabled': true,
      'note': '',
    };
    rule['matchType'] = 'suffix';
    expect(() => HostRule.fromJson(rule), throwsFormatException);
    rule['domain'] = 'example.com';
    rule.remove('matchType');
    expect(() => HostRule.fromJson(rule), throwsFormatException);
  });

  test(
    'DnsProfile copyWith updates enabled flag without touching other fields',
    () {
      const profile = DnsProfile(
        id: 'dp_1',
        name: '阿里云 DNS',
        server: '223.5.5.5',
        secondaryServer: '223.6.6.6',
        timeoutMs: 1500,
        retryCount: 2,
        enabled: false,
      );

      final enabled = profile.copyWith(enabled: true);

      expect(enabled.enabled, isTrue);
      expect(enabled.id, profile.id);
      expect(enabled.server, profile.server);
      expect(enabled.secondaryServer, profile.secondaryServer);
      expect(enabled.timeoutMs, profile.timeoutMs);
      expect(enabled.retryCount, profile.retryCount);
      final json = enabled.toJson();
      expect(json.containsKey('enabled'), isFalse);
      expect(DnsProfile.fromJson({...json, 'enabled': true}).enabled, isFalse);
    },
  );
}
