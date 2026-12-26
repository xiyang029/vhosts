import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show CircularProgressIndicator;
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../app/app_state.dart';
import '../../../app/app_theme.dart';
import '../../../shared/utils/app_utils.dart';
import '../../../shared/widgets/labeled_field.dart';
import '../../../shared/widgets/nova_ui.dart';
import '../domain/dns_profile.dart';

class DnsPage extends StatefulWidget {
  const DnsPage({super.key});

  @override
  State<DnsPage> createState() => _DnsPageState();
}

class _DnsPageState extends State<DnsPage> {
  final Set<String> _testingProfileIds = <String>{};

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);

    return SafeArea(
      child: ListView(
        padding: novaPagePadding,
        children: [
          const NovaPageHeader(title: 'DNS 配置'),
          const SizedBox(height: 16),
          ...app.dnsProfiles.map(
            (profile) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _DnsProfileCard(
                profile: profile,
                isProtected: app.isProtectedDnsProfile(profile.id),
                testing: _testingProfileIds.contains(profile.id),
                onTest: () => _testProfile(profile),
                onActivate: () => app.setActiveDnsProfile(profile.id),
                onEdit: () => _openProfileEditor(profile),
                onDelete: () => _confirmDeleteProfile(profile),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _testProfile(DnsProfile profile) async {
    if (_testingProfileIds.contains(profile.id)) {
      return;
    }
    final app = AppScope.of(context);
    setState(() => _testingProfileIds.add(profile.id));
    try {
      final result = await app.testDnsProfile(profile.id);
      if (!mounted) {
        return;
      }
      showVhostsToast(
        context,
        result == null || !result.success
            ? '${profile.name} 测试失败：${result?.detail ?? '平台不支持'}'
            : '${profile.name} 测试完成，${result.latencyMs} ms',
      );
    } finally {
      if (mounted) {
        setState(() => _testingProfileIds.remove(profile.id));
      }
    }
  }

  Future<void> _openProfileEditor(DnsProfile existing) async {
    final app = AppScope.of(context);
    final result = await showShadSheet<DnsProfile>(
      context: context,
      side: ShadSheetSide.bottom,
      builder: (context) => _ProfileEditorSheet(existing: existing),
    );

    if (result != null) {
      app.upsertDnsProfile(result);
    }
  }

  Future<void> _confirmDeleteProfile(DnsProfile profile) async {
    final app = AppScope.of(context);
    final confirmed = await showNovaConfirmDialog(
      context,
      title: '删除 DNS 配置',
      description: '确认删除 ${profile.name} 吗？此操作无法撤销。',
      confirmLabel: '删除',
    );

    if (!confirmed) {
      return;
    }

    app.deleteDnsProfile(profile.id);
    if (!mounted) {
      return;
    }
    showVhostsToast(context, '已删除 ${profile.name}');
  }
}

class _DnsProfileCard extends StatelessWidget {
  const _DnsProfileCard({
    required this.profile,
    required this.isProtected,
    required this.testing,
    required this.onTest,
    required this.onActivate,
    required this.onEdit,
    required this.onDelete,
  });

  final DnsProfile profile;
  final bool isProtected;
  final bool testing;
  final VoidCallback onTest;
  final VoidCallback onActivate;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final colors = theme.colorScheme;
    final mutedStyle = theme.textTheme.muted.copyWith(
      color: colors.mutedForeground,
    );
    const iconSize = 16.0;

    return ShadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: colors.muted,
                  borderRadius: vhostsRadius,
                ),
                child: Icon(
                  LucideIcons.globe,
                  size: iconSize,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.p.copyWith(
                        fontSize: 16,
                        height: 24 / 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text('Plain DNS', style: mutedStyle),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (profile.enabled)
                const ShadBadge(child: Text('已启用'))
              else
                const ShadBadge.outline(child: Text('未启用')),
            ],
          ),
          const SizedBox(height: 12),
          _ServerRow(label: '主服务器', value: profile.server),
          if (profile.secondaryServer.isNotEmpty) ...[
            const SizedBox(height: 6),
            _ServerRow(label: '备用服务器', value: profile.secondaryServer),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!profile.enabled)
                ShadButton.ghost(
                  onPressed: onActivate,
                  leading: const Icon(LucideIcons.zap, size: iconSize),
                  child: const Text('启用'),
                ),
              ShadButton.ghost(
                enabled: !testing,
                onPressed: onTest,
                leading: testing
                    ? SizedBox.square(
                        dimension: iconSize,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.mutedForeground,
                        ),
                      )
                    : const Icon(LucideIcons.bolt, size: iconSize),
                child: Text(testing ? '测试中...' : '测试'),
              ),
              if (!isProtected) ...[
                ShadButton.ghost(
                  onPressed: onEdit,
                  leading: const Icon(LucideIcons.pencil, size: iconSize),
                  child: const Text('编辑'),
                ),
                ShadButton.ghost(
                  onPressed: onDelete,
                  foregroundColor: vhostsDestructive,
                  hoverForegroundColor: vhostsDestructive,
                  pressedForegroundColor: vhostsDestructive,
                  hoverBackgroundColor: vhostsDestructive.withValues(alpha: .1),
                  pressedBackgroundColor: vhostsDestructive.withValues(
                    alpha: .1,
                  ),
                  leading: const Icon(LucideIcons.trash2, size: iconSize),
                  child: const Text('删除'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  const _ServerRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.muted.copyWith(
              color: theme.colorScheme.mutedForeground,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.p,
          ),
        ),
      ],
    );
  }
}

class _ProfileEditorSheet extends StatefulWidget {
  const _ProfileEditorSheet({required this.existing});

  final DnsProfile existing;

  @override
  State<_ProfileEditorSheet> createState() => _ProfileEditorSheetState();
}

class _ProfileEditorSheetState extends State<_ProfileEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _serverController;
  late final TextEditingController _secondaryController;
  late final TextEditingController _timeoutController;
  late final TextEditingController _retryController;
  late bool _enabled;
  String? _nameError;
  String? _serverError;
  String? _secondaryError;
  String? _timeoutError;
  String? _retryError;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing.name);
    _serverController = TextEditingController(text: existing.server);
    _secondaryController = TextEditingController(
      text: existing.secondaryServer,
    );
    _timeoutController = TextEditingController(
      text: existing.timeoutMs.toString(),
    );
    _retryController = TextEditingController(
      text: existing.retryCount.toString(),
    );
    _enabled = existing.enabled;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _serverController.dispose();
    _secondaryController.dispose();
    _timeoutController.dispose();
    _retryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ShadSheet(
      title: const Text('编辑 DNS'),
      constraints: const BoxConstraints(maxWidth: 560),
      actions: [
        ShadButton(
          width: double.infinity,
          onPressed: _save,
          child: const Text('保存'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LabeledField(
            label: '配置名称',
            errorText: _nameError,
            child: ShadInput(
              controller: _nameController,
              placeholder: const Text('例如 家庭 DNS'),
              decoration: novaErrorDecoration(_nameError != null),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: '主服务器',
            errorText: _serverError,
            child: ShadInput(
              controller: _serverController,
              placeholder: const Text('例如 223.5.5.5（默认端口 53）'),
              decoration: novaErrorDecoration(_serverError != null),
              onChanged: (_) {
                if (_serverError != null) {
                  setState(() => _serverError = null);
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: '备用服务器',
            errorText: _secondaryError,
            child: ShadInput(
              controller: _secondaryController,
              placeholder: const Text('可选，例如 223.6.6.6（默认端口 53）'),
              decoration: novaErrorDecoration(_secondaryError != null),
              onChanged: (_) {
                if (_secondaryError != null) {
                  setState(() => _secondaryError = null);
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          NovaSwitchField(
            label: '立即启用',
            value: _enabled,
            onChanged: (value) => setState(() => _enabled = value),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: LabeledField(
                  label: '超时 (ms)',
                  errorText: _timeoutError,
                  child: ShadInput(
                    keyboardType: TextInputType.number,
                    controller: _timeoutController,
                    placeholder: const Text('1500'),
                    decoration: novaErrorDecoration(_timeoutError != null),
                    onChanged: (_) {
                      if (_timeoutError != null) {
                        setState(() => _timeoutError = null);
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LabeledField(
                  label: '重试次数',
                  errorText: _retryError,
                  child: ShadInput(
                    keyboardType: TextInputType.number,
                    controller: _retryController,
                    placeholder: const Text('2'),
                    decoration: novaErrorDecoration(_retryError != null),
                    onChanged: (_) {
                      if (_retryError != null) {
                        setState(() => _retryError = null);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _save() {
    final name = _nameController.text.trim();
    final server = _serverController.text.trim();
    final secondary = _secondaryController.text.trim();

    final nameError = name.isEmpty
        ? '请输入配置名称'
        : name.length > 32
        ? '配置名称请控制在 32 个字符以内'
        : null;
    final serverError = isValidDnsServer(server)
        ? null
        : '请输入有效的服务器地址，例如 223.5.5.5';
    final secondaryError = secondary.isEmpty || isValidDnsServer(secondary)
        ? null
        : '请输入有效的备用服务器地址';

    final timeoutMs = int.tryParse(_timeoutController.text.trim()) ?? 1500;
    final retryCount = int.tryParse(_retryController.text.trim()) ?? 2;
    final timeoutError = timeoutMs < 300 || timeoutMs > 10000
        ? '需在 300 到 10000 ms 之间'
        : null;
    final retryError = retryCount < 1 || retryCount > 5 ? '需在 1 到 5 之间' : null;

    setState(() {
      _nameError = nameError;
      _serverError = serverError;
      _secondaryError = secondaryError;
      _timeoutError = timeoutError;
      _retryError = retryError;
    });
    if (nameError != null ||
        serverError != null ||
        secondaryError != null ||
        timeoutError != null ||
        retryError != null) {
      return;
    }

    Navigator.of(context).pop(
      DnsProfile(
        id: widget.existing.id,
        name: name,
        server: server,
        secondaryServer: secondary,
        timeoutMs: timeoutMs,
        retryCount: retryCount,
        enabled: _enabled,
      ),
    );
  }
}
