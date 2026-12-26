import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../app/app_state.dart';
import '../../../app/app_theme.dart';
import '../../../shared/widgets/labeled_field.dart';
import '../../../shared/widgets/nova_ui.dart';
import '../domain/host_rule.dart';

class HostsPage extends StatefulWidget {
  const HostsPage({super.key});

  @override
  State<HostsPage> createState() => _HostsPageState();
}

class _HostsPageState extends State<HostsPage> {
  final TextEditingController _searchController = TextEditingController();
  int _filterIndex = 0;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<HostRule> get _filteredRules {
    final app = AppScope.of(context);
    final query = _searchController.text.trim().toLowerCase();
    return app.hostRules.where((rule) {
      final matchesQuery =
          query.isEmpty ||
          rule.domain.toLowerCase().contains(query) ||
          rule.targetIp.toLowerCase().contains(query) ||
          rule.note.toLowerCase().contains(query);
      final matchesFilter = switch (_filterIndex) {
        1 => rule.enabled,
        2 => !rule.enabled,
        _ => true,
      };
      return matchesQuery && matchesFilter;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final rules = _filteredRules;

    return SafeArea(
      child: ListView(
        padding: novaPagePadding,
        children: [
          NovaPageHeader(
            title: 'Hosts',
            action: ShadButton(
              onPressed: _openRuleEditor,
              leading: const Icon(LucideIcons.plus, size: 16),
              child: const Text('新增规则'),
            ),
          ),
          const SizedBox(height: 16),
          ShadInput(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            leading: const Icon(LucideIcons.search, size: 16),
            placeholder: const Text('搜索域名、IP 或备注'),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: ShadTabs<int>(
              scrollable: true,
              physics: const NeverScrollableScrollPhysics(),
              tabBarConstraints: const BoxConstraints.tightFor(height: 26),
              value: _filterIndex,
              onChanged: (value) {
                setState(() => _filterIndex = value);
              },
              tabs: [
                for (final tab in _filterTabs)
                  ShadTab(value: tab.value, height: 26, child: Text(tab.label)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (rules.isEmpty)
            NovaEmpty(
              icon: LucideIcons.inbox,
              title: '没有找到规则',
              description: app.hostRules.isEmpty
                  ? '还没有 Hosts 规则，点击右上角按钮新增。'
                  : '试试调整搜索关键词或筛选条件。',
            )
          else
            ...rules.map((rule) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _HostRuleCard(
                  rule: rule,
                  onToggle: (value) {
                    app.setHostRuleEnabled(rule.id, value);
                  },
                  onEdit: () => _openRuleEditor(existing: rule),
                  onDelete: () => _confirmDeleteRule(rule),
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _openRuleEditor({HostRule? existing}) async {
    final app = AppScope.of(context);
    final result = await showShadSheet<HostRule>(
      context: context,
      side: ShadSheetSide.bottom,
      builder: (context) => _RuleEditorSheet(existing: existing),
    );

    if (result != null) {
      app.upsertHostRule(result);
    }
  }

  Future<void> _confirmDeleteRule(HostRule rule) async {
    final app = AppScope.of(context);
    final confirmed = await showNovaConfirmDialog(
      context,
      title: '删除规则',
      description: '确认删除 ${rule.domain} 吗？此操作无法撤销。',
      confirmLabel: '删除',
    );

    if (!confirmed) {
      return;
    }

    app.deleteHostRule(rule.id);
    if (!mounted) {
      return;
    }

    showVhostsToast(context, '已删除 ${rule.domain}');
  }
}

const List<({int value, String label})> _filterTabs = [
  (value: 0, label: '全部'),
  (value: 1, label: '启用'),
  (value: 2, label: '禁用'),
];

class _HostRuleCard extends StatelessWidget {
  const _HostRuleCard({
    required this.rule,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final HostRule rule;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final note = rule.note.trim();

    return ShadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            rule.domain,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.p.copyWith(
                              fontSize: 16,
                              height: 24 / 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _MatchTypeBadge(matchType: rule.matchType),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      rule.targetIp,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.muted.copyWith(
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ShadSwitch(value: rule.enabled, onChanged: onToggle),
            ],
          ),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              note,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.muted.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NovaIconButton(
                  icon: LucideIcons.pencil,
                  tooltip: '编辑',
                  onPressed: onEdit,
                ),
                const SizedBox(width: 2),
                NovaIconButton(
                  icon: LucideIcons.trash2,
                  tooltip: '删除',
                  onPressed: onDelete,
                  destructive: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MatchTypeBadge extends StatelessWidget {
  const _MatchTypeBadge({required this.matchType});

  final HostRuleMatchType matchType;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.muted,
        borderRadius: vhostsRadiusSm,
      ),
      child: Text(
        matchType.label,
        style: theme.textTheme.small.copyWith(
          fontSize: 12,
          height: 16 / 12,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
    );
  }
}

class _RuleEditorSheet extends StatefulWidget {
  const _RuleEditorSheet({this.existing});

  final HostRule? existing;

  @override
  State<_RuleEditorSheet> createState() => _RuleEditorSheetState();
}

class _RuleEditorSheetState extends State<_RuleEditorSheet> {
  late final TextEditingController _domainController;
  late final TextEditingController _ipController;
  late final TextEditingController _noteController;
  late bool _enabled;
  late HostRuleMatchType _matchType;
  String? _domainError;
  String? _ipError;
  String? _noteError;

  @override
  void initState() {
    super.initState();
    _domainController = TextEditingController(
      text: widget.existing?.domain ?? '',
    );
    _ipController = TextEditingController(
      text: widget.existing?.targetIp ?? '',
    );
    _noteController = TextEditingController(text: widget.existing?.note ?? '');
    _enabled = widget.existing?.enabled ?? true;
    _matchType = widget.existing?.matchType ?? HostRuleMatchType.exact;
  }

  @override
  void dispose() {
    _domainController.dispose();
    _ipController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ShadSheet(
      title: Text(widget.existing == null ? '新增规则' : '编辑规则'),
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
            label: '域名',
            description: '填写完整域名，例如 example.com',
            errorText: _domainError,
            child: ShadInput(
              controller: _domainController,
              placeholder: const Text('example.com'),
              decoration: novaErrorDecoration(_domainError != null),
              onChanged: (_) {
                if (_domainError != null) {
                  setState(() => _domainError = null);
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: '匹配方式',
            description: switch (_matchType) {
              HostRuleMatchType.exact => '只匹配填写的完整域名',
              HostRuleMatchType.suffix => '同时匹配该域名和所有子域名',
            },
            child: Align(
              alignment: Alignment.centerLeft,
              child: ShadTabs<HostRuleMatchType>(
                tabBarConstraints: const BoxConstraints.tightFor(height: 32),
                value: _matchType,
                onChanged: (value) => setState(() => _matchType = value),
                tabs: [
                  for (final type in HostRuleMatchType.values)
                    ShadTab(
                      value: type,
                      height: 32,
                      child: Text(type.label),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: '目标 IP',
            errorText: _ipError,
            child: ShadInput(
              controller: _ipController,
              placeholder: const Text('例如 127.0.0.1'),
              decoration: novaErrorDecoration(_ipError != null),
              onChanged: (_) {
                if (_ipError != null) {
                  setState(() => _ipError = null);
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: '备注',
            errorText: _noteError,
            child: ShadInput(
              controller: _noteController,
              placeholder: const Text('可选，最多 40 个字符'),
              decoration: novaErrorDecoration(_noteError != null),
              onChanged: (_) {
                if (_noteError != null) {
                  setState(() => _noteError = null);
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
        ],
      ),
    );
  }

  void _save() {
    final domain = _domainController.text.trim();
    final ip = _ipController.text.trim();
    final note = _noteController.text.trim();

    final domainError = domain.isEmpty
        ? '请输入域名'
        : !_isValidDomain(domain)
        ? '请输入有效的域名，例如 example.com'
        : null;
    final ipError = ip.isEmpty
        ? '请输入目标 IP'
        : InternetAddress.tryParse(ip) == null
        ? '请输入有效的 IPv4 或 IPv6 地址'
        : null;
    final noteError = note.length > 40 ? '备注请控制在 40 个字符以内' : null;

    setState(() {
      _domainError = domainError;
      _ipError = ipError;
      _noteError = noteError;
    });
    if (domainError != null || ipError != null || noteError != null) {
      return;
    }

    final now = DateTime.now();
    Navigator.of(context).pop(
      HostRule(
        id: widget.existing?.id ?? 'hr_${now.millisecondsSinceEpoch}',
        domain: domain,
        matchType: _matchType,
        targetIp: ip,
        enabled: _enabled,
        note: note,
        createdAt: widget.existing?.createdAt ?? now,
        updatedAt: now,
      ),
    );
  }
}

bool _isValidDomain(String domain) {
  if (domain.contains('*')) {
    return false;
  }
  final host = domain.endsWith('.')
      ? domain.substring(0, domain.length - 1)
      : domain;
  if (host.isEmpty || host.length > 253) {
    return false;
  }
  return host.split('.').every(
    (label) =>
        label.isNotEmpty &&
        label.length <= 63 &&
        !label.contains(RegExp(r'\s')),
  );
}
