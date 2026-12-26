import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'app/app_shell.dart';
import 'app/app_state.dart';
import 'app/app_theme.dart';
import 'core/services/app_update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VhostsApp());
}

class VhostsApp extends StatefulWidget {
  const VhostsApp({super.key});

  @override
  State<VhostsApp> createState() => _VhostsAppState();
}

class _VhostsAppState extends State<VhostsApp> with WidgetsBindingObserver {
  late final AppState _appState = AppState();
  late final Future<void> _bootstrapFuture;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrapFuture = _appState.hydrate();
    _bootstrapFuture.then((_) {
      if (!mounted) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_runStartupUpdateCheck());
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appState.dispose();
    AppUpdateService.instance.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      return;
    }
    final context = _navigatorKey.currentContext;
    if (context != null && context.mounted) {
      unawaited(AppUpdateService.instance.resumePendingInstall(context));
    }
  }

  Future<void> _runStartupUpdateCheck() async {
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      return;
    }
    await AppUpdateService.instance.checkForUpdates(context);
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      notifier: _appState,
      child: ShadApp.custom(
        theme: buildVhostsShadTheme(),
        appBuilder: (context) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            navigatorKey: _navigatorKey,
            title: 'vhosts',
            theme: Theme.of(context),
            localizationsDelegates: const [
              GlobalShadLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
            ],
            builder: (context, child) => ShadAppBuilder(child: child!),
            home: FutureBuilder<void>(
              future: _bootstrapFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const SizedBox.shrink();
                }
                return const AppShell();
              },
            ),
          );
        },
      ),
    );
  }
}
