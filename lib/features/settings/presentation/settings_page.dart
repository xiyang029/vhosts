import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../core/services/app_update_service.dart';
import '../../../shared/widgets/nova_ui.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _checkingUpdate = false;
  double? _downloadProgress;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final colors = theme.colorScheme;
    final progress = _downloadProgress;
    final progressLabel = progress == null
        ? null
        : '下载中 ${(progress * 100).clamp(0, 100).round()}%';

    return SafeArea(
      child: ListView(
        padding: novaPagePadding,
        children: [
          const NovaPageHeader(title: '设置'),
          const SizedBox(height: 16),
          ShadCard(
            padding: EdgeInsets.zero,
            child: ShadButton.ghost(
              width: double.infinity,
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              expands: true,
              enabled: !_checkingUpdate,
              onPressed: _checkForUpdates,
              leading: Icon(
                LucideIcons.download,
                size: 16,
                color: colors.mutedForeground,
              ),
              trailing: _checkingUpdate
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        value: progress,
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                    )
                  : Icon(
                      LucideIcons.chevronRight,
                      size: 16,
                      color: colors.mutedForeground,
                    ),
              child: Text(
                progressLabel ?? (_checkingUpdate ? '检查中...' : '检查更新'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) {
      return;
    }
    setState(() {
      _checkingUpdate = true;
      _downloadProgress = null;
    });
    try {
      await AppUpdateService.instance.checkForUpdates(
        context,
        onDownloadProgress: (received, total) {
          if (!mounted || total == null || total <= 0) {
            return;
          }
          setState(() => _downloadProgress = received / total);
        },
      );
    } finally {
      if (mounted) {
        setState(() {
          _checkingUpdate = false;
          _downloadProgress = null;
        });
      }
    }
  }
}
