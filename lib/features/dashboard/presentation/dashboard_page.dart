import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../app/app_state.dart';
import '../../../app/app_theme.dart';
import '../../../core/platform/vpn_status.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final status = app.vpnStatus;

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _VpnToggleCircle(status: status, onPressed: app.toggleVpn),
              const SizedBox(height: 18),
              _VpnHint(status: status),
            ],
          ),
        ),
      ),
    );
  }
}

class _VpnToggleCircle extends StatefulWidget {
  const _VpnToggleCircle({required this.status, required this.onPressed});

  final VpnStatus status;
  final Future<void> Function() onPressed;

  @override
  State<_VpnToggleCircle> createState() => _VpnToggleCircleState();
}

class _VpnToggleCircleState extends State<_VpnToggleCircle> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final enabled = !status.isTransitioning;
    final baseColor = _circleColor(status);
    final backgroundColor = _pressed
        ? Color.lerp(baseColor, const Color(0xFF000000), .12)!
        : _hovered
        ? Color.lerp(baseColor, const Color(0xFFFFFFFF), .2)!
        : baseColor;

    return FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (value) => setState(() => _hovered = value),
      onShowFocusHighlight: (value) => setState(() => _focused = value),
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (enabled) {
              widget.onPressed();
            }
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        enabled: enabled,
        label: _vpnActionLabel(status),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          onTap: enabled ? widget.onPressed : null,
          child: AnimatedScale(
            scale: _pressed ? .98 : 1,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              width: 168,
              height: 168,
              decoration: BoxDecoration(
                color: backgroundColor,
                shape: BoxShape.circle,
                boxShadow: [
                  if (_focused)
                    const BoxShadow(color: vhostsRingSoft, spreadRadius: 3),
                  if (_hovered && enabled)
                    BoxShadow(
                      color: baseColor.withValues(alpha: .25),
                      blurRadius: 24,
                      spreadRadius: 4,
                      offset: const Offset(0, 8),
                    ),
                ],
              ),
              child: AnimatedOpacity(
                opacity: enabled ? 1 : .5,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  status.icon,
                  color: vhostsPrimaryForeground,
                  size: 48,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VpnHint extends StatelessWidget {
  const _VpnHint({required this.status});

  final VpnStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Text(
      _vpnHintText(status),
      style: theme.textTheme.muted.copyWith(
        color: theme.colorScheme.mutedForeground,
      ),
      textAlign: TextAlign.center,
    );
  }
}

Color _circleColor(VpnStatus status) {
  return switch (status) {
    VpnStatus.running => vhostsSuccess,
    VpnStatus.unauthorized => vhostsWarning,
    VpnStatus.starting || VpnStatus.stopping => vhostsMutedForeground,
    VpnStatus.error => vhostsDestructive,
    VpnStatus.idle => vhostsPrimary,
  };
}

String _vpnActionLabel(VpnStatus status) {
  return switch (status) {
    VpnStatus.running => '停止 VPN',
    VpnStatus.starting => 'VPN 正在启动',
    VpnStatus.stopping => 'VPN 正在停止',
    VpnStatus.unauthorized || VpnStatus.error || VpnStatus.idle => '启动 VPN',
  };
}

String _vpnHintText(VpnStatus status) {
  return switch (status) {
    VpnStatus.running => '点击停止 VPN',
    VpnStatus.starting => 'VPN 正在启动',
    VpnStatus.stopping => 'VPN 正在停止',
    VpnStatus.unauthorized => '点击授权并启动',
    VpnStatus.error => '点击重试 VPN',
    VpnStatus.idle => '点击启动 VPN',
  };
}
