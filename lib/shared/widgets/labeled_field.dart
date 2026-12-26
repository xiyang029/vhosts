import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.child,
    this.description,
    this.errorText,
  });

  final String label;
  final Widget child;
  final String? description;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final decoration = theme.decoration;
    final helperText = errorText ?? description;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: decoration.labelStyle ?? theme.textTheme.small),
        const SizedBox(height: 8),
        child,
        if (helperText != null) ...[
          const SizedBox(height: 6),
          Text(
            helperText,
            style: errorText != null
                ? decoration.errorStyle ??
                      theme.textTheme.muted.copyWith(
                        color: theme.colorScheme.destructive,
                      )
                : decoration.descriptionStyle ?? theme.textTheme.muted,
          ),
        ],
      ],
    );
  }
}
