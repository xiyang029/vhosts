import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app/app_theme.dart';

const EdgeInsets novaPagePadding = EdgeInsets.fromLTRB(16, 16, 16, 24);

ShadDecoration novaErrorDecoration(bool hasError) {
  return ShadDecoration(hasError: hasError);
}

class NovaPageHeader extends StatelessWidget {
  const NovaPageHeader({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(title, style: ShadTheme.of(context).textTheme.h4)),
        ?action,
      ],
    );
  }
}

class NovaSwitchField extends StatelessWidget {
  const NovaSwitchField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: ShadTheme.of(context).decoration.labelStyle,
          ),
        ),
        const SizedBox(width: 8),
        ShadSwitch(value: value, onChanged: onChanged),
      ],
    );
  }
}

class NovaIconButton extends StatelessWidget {
  const NovaIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final destructiveForeground = destructive ? vhostsDestructive : null;
    final destructiveBackground = destructive
        ? vhostsDestructive.withValues(alpha: .1)
        : null;
    return ShadTooltip(
      builder: (context) => Text(
        tooltip,
        style: const TextStyle(
          fontSize: 12,
          height: 16 / 12,
          color: vhostsBackground,
        ),
      ),
      child: ShadButton.ghost(
        width: 32,
        height: 32,
        padding: EdgeInsets.zero,
        onPressed: onPressed,
        foregroundColor: destructiveForeground,
        hoverForegroundColor: destructiveForeground,
        pressedForegroundColor: destructiveForeground,
        hoverBackgroundColor: destructiveBackground,
        pressedBackgroundColor: destructiveBackground,
        child: Icon(icon, size: 16),
      ),
    );
  }
}

class NovaEmpty extends StatelessWidget {
  const NovaEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.description,
  });

  final IconData icon;
  final String title;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: theme.colorScheme.muted,
              borderRadius: vhostsRadius,
            ),
            child: Icon(icon, size: 16, color: theme.colorScheme.foreground),
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.small),
          if (description != null) ...[
            const SizedBox(height: 6),
            Text(
              description!,
              textAlign: TextAlign.center,
              style: theme.textTheme.muted.copyWith(
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool> showNovaConfirmDialog(
  BuildContext context, {
  required String title,
  required String description,
  required String confirmLabel,
}) async {
  return await showShadDialog<bool>(
        context: context,
        builder: (dialogContext) => ShadDialog.alert(
          title: Text(title),
          description: Text(description),
          actions: [
            ShadButton.outline(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            ShadButton.destructive(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ==
      true;
}
