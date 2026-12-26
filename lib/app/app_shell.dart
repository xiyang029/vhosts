import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/dns/presentation/dns_page.dart';
import '../features/hosts/presentation/hosts_page.dart';
import '../features/settings/presentation/settings_page.dart';
import 'app_theme.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  static const List<Widget> _pages = [
    DashboardPage(),
    HostsPage(),
    DnsPage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.background,
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(index: _index, children: _pages),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.background,
              border: Border(top: BorderSide(color: theme.colorScheme.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    for (var i = 0; i < _destinations.length; i++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: _NavItem(
                            destination: _destinations[i],
                            selected: i == _index,
                            onTap: () => setState(() => _index = i),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final ({String label, IconData icon}) destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final colors = theme.colorScheme;

    return ShadButton.ghost(
      width: double.infinity,
      height: 48,
      padding: EdgeInsets.zero,
      onPressed: onTap,
      backgroundColor: selected ? colors.accent : const Color(0x00000000),
      hoverBackgroundColor: colors.accent,
      pressedBackgroundColor: colors.accent,
      foregroundColor: selected ? colors.foreground : colors.mutedForeground,
      hoverForegroundColor: colors.foreground,
      pressedForegroundColor: colors.foreground,
      decoration: ShadDecoration(
        border: ShadBorder.all(radius: vhostsRadius, width: 0),
        focusedBorder: ShadBorder.all(
          color: const Color(0x00000000),
          width: 1,
          radius: vhostsRadius,
        ),
        secondaryBorder: ShadBorder.none,
        secondaryFocusedBorder: ShadBorder.all(
          color: vhostsRingSoft,
          width: 3,
          radius: vhostsRadius,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(destination.icon, size: 20),
          const SizedBox(height: 2),
          Text(
            destination.label,
            style: TextStyle(
              fontSize: 11,
              height: 16 / 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

const List<({String label, IconData icon})> _destinations = [
  (label: '首页', icon: LucideIcons.house),
  (label: 'Hosts', icon: LucideIcons.braces),
  (label: 'DNS', icon: LucideIcons.globe),
  (label: '设置', icon: LucideIcons.settings),
];
