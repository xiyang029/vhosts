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

  test('HostRule ignores legacy matchType and drops it from JSON', () {
    final rule = HostRule.fromJson(<String, dynamic>{
      'id': 'hr_1',
      'domain': '*.example.com',
      'matchType': 'suffix',
      'targetIp': '1.2.3.4',
      'enabled': true,
      'note': '',
      'createdAt': '2026-01-01T00:00:00.000',
      'updatedAt': '2026-01-01T00:00:00.000',
    });

    final json = rule.toJson();

    expect(rule.domain, '*.example.com');
    expect(json.containsKey('matchType'), isFalse);
    expect(json['domain'], '*.example.com');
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
    },
  );
}
