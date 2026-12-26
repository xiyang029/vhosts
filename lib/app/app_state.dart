import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../core/platform/app_storage_platform_service.dart';
import '../core/platform/dns_vpn_platform_service.dart';
import '../core/platform/vpn_status.dart';
import '../features/dns/domain/dns_profile.dart';
import '../features/hosts/domain/host_rule.dart';
import '../shared/utils/app_utils.dart';

const String _googleDefaultDnsProfileId = 'dp_default_google_plain';
const String _cloudflareDefaultDnsProfileId = 'dp_default_cloudflare_plain';
const String _aliyunDefaultDnsProfileId = 'dp_default_alidns_plain';
const String _dns114DefaultDnsProfileId = 'dp_default_114_plain';

const Set<String> _protectedDnsProfileIds = <String>{
  _googleDefaultDnsProfileId,
  _cloudflareDefaultDnsProfileId,
  _aliyunDefaultDnsProfileId,
  _dns114DefaultDnsProfileId,
};

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({
    super.key,
    required AppState super.notifier,
    required super.child,
  });

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found in widget tree');
    return scope!.notifier!;
  }
}

List<DnsProfile> _defaultDnsProfiles() => const [
  _aliyunDefaultDnsProfile,
  _cloudflareDefaultDnsProfile,
  _googleDefaultDnsProfile,
  _dns114DefaultDnsProfile,
];

List<T> _replaceOrPrepend<T>(
  List<T> items,
  bool Function(T item) matches,
  T value,
) {
  final index = items.indexWhere(matches);
  if (index < 0) {
    return [value, ...items];
  }

  final next = [...items];
  next[index] = value;
  return next;
}

class AppState extends ChangeNotifier {
  AppState()
    : _vpnStatus = VpnStatus.idle,
      _hostRules = const <HostRule>[],
      _dnsProfiles = _defaultDnsProfiles() {
    _vpnStateSubscription = DnsVpnPlatformService.statusStream.listen(
      _applyVpnState,
      onError: (_) {},
    );
  }

  VpnStatus _vpnStatus;
  bool _vpnAuthorized = false;
  List<HostRule> _hostRules;
  List<DnsProfile> _dnsProfiles;
  StreamSubscription<String>? _vpnStateSubscription;
  bool _disposed = false;
  bool _pendingRestart = false;

  VpnStatus get vpnStatus => _vpnStatus;
  UnmodifiableListView<HostRule> get hostRules =>
      UnmodifiableListView(_hostRules);
  UnmodifiableListView<DnsProfile> get dnsProfiles =>
      UnmodifiableListView(_dnsProfiles);

  bool isProtectedDnsProfile(String id) {
    return _protectedDnsProfileIds.contains(id);
  }

  DnsProfile get activeDnsProfile => _dnsProfiles.firstWhere(
    (profile) => profile.enabled,
    orElse: () => _dnsProfiles.first,
  );

  Future<void> toggleVpn() async {
    if (_vpnStatus.isTransitioning) {
      return;
    }

    if (_vpnStatus == VpnStatus.running) {
      await _stopVpn();
      return;
    }

    if (!_vpnAuthorized && !await _requestVpnPermission()) {
      return;
    }

    await _launchVpn();
  }

  Future<void> hydrate() async {
    final raw = await AppStoragePlatformService.load();
    if (raw == null || raw.trim().isEmpty) {
      _setDefaultConfiguration();
      unawaited(_persist());
      notifyListeners();
      return;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('Invalid root payload');
      }

      final hostRulesJson = decoded['hostRules'] as List<dynamic>;
      final dnsProfilesJson = decoded['dnsProfiles'] as List<dynamic>;
      _hostRules = hostRulesJson
          .map((item) => HostRule.fromJson(item as Map))
          .toList(growable: false);
      final storedProfiles = dnsProfilesJson
          .map((item) => DnsProfile.fromJson(item as Map))
          .where((profile) => !isProtectedDnsProfile(profile.id))
          // 过滤掉无法识别的遗留服务器地址。
          .where((profile) => isValidDnsServer(profile.server));
      _dnsProfiles = [..._defaultDnsProfiles(), ...storedProfiles];
      // 默认 DNS 条目不写入存储，只有记录了当前选中项才能还原上次的选择。
      _normalizeActiveDnsProfiles(
        selectedId: decoded['activeDnsProfileId'] as String?,
      );
    } catch (_) {
      _setDefaultConfiguration();
    }

    unawaited(_persist());
    notifyListeners();
  }

  Future<bool> _requestVpnPermission() async {
    final granted = await DnsVpnPlatformService.requestPermission();
    _vpnAuthorized = granted;
    if (!granted) {
      _setVpnStatus(VpnStatus.unauthorized);
    } else if (_vpnStatus == VpnStatus.unauthorized) {
      _setVpnStatus(VpnStatus.idle);
    }
    return granted;
  }

  Future<void> _launchVpn() async {
    _setVpnStatus(VpnStatus.starting);
    final started = await DnsVpnPlatformService.start(
      profile: activeDnsProfile,
      hostRules: _hostRules,
    );
    if (!started && _vpnStatus == VpnStatus.starting) {
      _setVpnStatus(VpnStatus.error);
    }
  }

  Future<void> _stopVpn() async {
    _pendingRestart = false;
    _setVpnStatus(VpnStatus.stopping);
    if (!await DnsVpnPlatformService.stop()) {
      _setVpnStatus(VpnStatus.error);
    }
  }

  bool _sameDnsRuntimeConfig(DnsProfile a, DnsProfile b) {
    return a.server == b.server &&
        a.secondaryServer == b.secondaryServer &&
        a.timeoutMs == b.timeoutMs &&
        a.retryCount == b.retryCount;
  }

  void _applyRuntimeConfigIfRunning() {
    if (_vpnStatus == VpnStatus.running) {
      unawaited(_launchVpn());
    } else if (_vpnStatus == VpnStatus.starting) {
      _pendingRestart = true;
    }
  }

  void upsertHostRule(HostRule rule) {
    _hostRules = _replaceOrPrepend(
      _hostRules,
      (item) => item.id == rule.id,
      rule,
    );
    unawaited(_persist());
    notifyListeners();
    _applyRuntimeConfigIfRunning();
  }

  void deleteHostRule(String id) {
    if (!_hostRules.any((rule) => rule.id == id)) {
      return;
    }
    _hostRules = _hostRules
        .where((rule) => rule.id != id)
        .toList(growable: false);
    unawaited(_persist());
    notifyListeners();
    _applyRuntimeConfigIfRunning();
  }

  void setHostRuleEnabled(String id, bool enabled) {
    final index = _hostRules.indexWhere((rule) => rule.id == id);
    if (index < 0 || _hostRules[index].enabled == enabled) {
      return;
    }

    _hostRules[index] = _hostRules[index].copyWith(
      enabled: enabled,
      updatedAt: DateTime.now(),
    );
    unawaited(_persist());
    notifyListeners();
    _applyRuntimeConfigIfRunning();
  }

  void upsertDnsProfile(DnsProfile profile) {
    if (isProtectedDnsProfile(profile.id)) {
      return;
    }
    final previousActive = activeDnsProfile;
    _dnsProfiles = _replaceOrPrepend(
      _dnsProfiles,
      (item) => item.id == profile.id,
      profile,
    );
    _normalizeActiveDnsProfiles(
      selectedId: profile.enabled ? profile.id : null,
    );
    unawaited(_persist());
    notifyListeners();
    if (!_sameDnsRuntimeConfig(previousActive, activeDnsProfile)) {
      _applyRuntimeConfigIfRunning();
    }
  }

  void setActiveDnsProfile(String id) {
    final previousActive = activeDnsProfile;
    if (!_normalizeActiveDnsProfiles(selectedId: id)) {
      return;
    }

    unawaited(_persist());
    notifyListeners();
    if (!_sameDnsRuntimeConfig(previousActive, activeDnsProfile)) {
      _applyRuntimeConfigIfRunning();
    }
  }

  void deleteDnsProfile(String id) {
    if (isProtectedDnsProfile(id) || !_dnsProfiles.any((p) => p.id == id)) {
      return;
    }
    final previousActive = activeDnsProfile;
    _dnsProfiles = _dnsProfiles
        .where((profile) => profile.id != id)
        .toList(growable: false);
    _normalizeActiveDnsProfiles();
    unawaited(_persist());
    notifyListeners();
    if (!_sameDnsRuntimeConfig(previousActive, activeDnsProfile)) {
      _applyRuntimeConfigIfRunning();
    }
  }

  Future<DnsTestResult?> testDnsProfile(String id) async {
    final profile = _dnsProfiles.where((item) => item.id == id).firstOrNull;
    if (profile == null) {
      return null;
    }

    return DnsVpnPlatformService.test(profile);
  }

  bool _normalizeActiveDnsProfiles({String? selectedId}) {
    final selectedExists =
        selectedId != null &&
        _dnsProfiles.any((profile) => profile.id == selectedId);
    final activeId = selectedExists ? selectedId : activeDnsProfile.id;
    var changed = false;
    for (var index = 0; index < _dnsProfiles.length; index += 1) {
      final profile = _dnsProfiles[index];
      final enabled = profile.id == activeId;
      if (profile.enabled == enabled) {
        continue;
      }

      _dnsProfiles[index] = profile.copyWith(enabled: enabled);
      changed = true;
    }

    return changed;
  }

  Future<void> _persist() async {
    final appStateJson = jsonEncode(<String, dynamic>{
      'activeDnsProfileId': activeDnsProfile.id,
      'hostRules': _hostRules
          .map((rule) => rule.toJson())
          .toList(growable: false),
      'dnsProfiles': _dnsProfiles
          .where((profile) => !isProtectedDnsProfile(profile.id))
          .map((profile) => profile.toJson())
          .toList(growable: false),
    });
    await AppStoragePlatformService.save(appStateJson);
  }

  void _setDefaultConfiguration() {
    _hostRules = const <HostRule>[];
    _dnsProfiles = _defaultDnsProfiles();
  }

  void _applyVpnState(String state) {
    if (_disposed) {
      return;
    }

    final previousAuthorized = _vpnAuthorized;
    final previousStatus = _vpnStatus;
    var restartAfterStart = false;

    if (state == 'started') {
      _vpnAuthorized = true;
      _vpnStatus = VpnStatus.running;
      restartAfterStart = _pendingRestart;
      _pendingRestart = false;
    } else if (state == 'starting') {
      _vpnAuthorized = true;
      _vpnStatus = VpnStatus.starting;
    } else if (state == 'stopping') {
      _pendingRestart = false;
      _vpnStatus = VpnStatus.stopping;
    } else if (state == 'error') {
      _pendingRestart = false;
      _vpnStatus = VpnStatus.error;
    } else {
      _pendingRestart = false;
      _vpnStatus = VpnStatus.idle;
    }

    if (_vpnAuthorized != previousAuthorized || _vpnStatus != previousStatus) {
      notifyListeners();
    }
    if (restartAfterStart) {
      unawaited(_launchVpn());
    }
  }

  void _setVpnStatus(VpnStatus status) {
    if (_disposed || _vpnStatus == status) {
      return;
    }

    _vpnStatus = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_vpnStateSubscription?.cancel());
    super.dispose();
  }
}

const DnsProfile _aliyunDefaultDnsProfile = DnsProfile(
  id: _aliyunDefaultDnsProfileId,
  name: '阿里云 DNS',
  server: '223.5.5.5',
  secondaryServer: '223.6.6.6',
  timeoutMs: 1500,
  retryCount: 2,
  enabled: true,
);

const DnsProfile _cloudflareDefaultDnsProfile = DnsProfile(
  id: _cloudflareDefaultDnsProfileId,
  name: 'Cloudflare DNS',
  server: '1.1.1.1',
  secondaryServer: '1.0.0.1',
  timeoutMs: 1500,
  retryCount: 2,
  enabled: false,
);

const DnsProfile _googleDefaultDnsProfile = DnsProfile(
  id: _googleDefaultDnsProfileId,
  name: 'Google DNS',
  server: '8.8.8.8',
  secondaryServer: '8.8.4.4',
  timeoutMs: 1500,
  retryCount: 2,
  enabled: false,
);

const DnsProfile _dns114DefaultDnsProfile = DnsProfile(
  id: _dns114DefaultDnsProfileId,
  name: '114 DNS',
  server: '114.114.114.114',
  secondaryServer: '114.114.115.115',
  timeoutMs: 1500,
  retryCount: 2,
  enabled: false,
);
