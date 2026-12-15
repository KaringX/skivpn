// ignore_for_file: empty_catches, unused_catch_stack

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:libclash_vpn_service/vpn_service.dart';
import 'package:nativeapi/nativeapi.dart';
import 'package:provider/provider.dart';
import 'package:skivpn/app/modules/biz.dart';
import 'package:skivpn/app/modules/setting_manager.dart';
import 'package:skivpn/app/utils/app_args.dart';
import 'package:skivpn/app/utils/app_lifecycle_state_notify.dart';
import 'package:skivpn/app/utils/log.dart';
import 'package:skivpn/app/utils/move_to_background_utils.dart';
import 'package:skivpn/app/utils/platform_utils.dart';
import 'package:skivpn/app/utils/window_message_utils.dart';
import 'package:skivpn/i18n/strings.g.dart';
import 'package:skivpn/screens/home_screen.dart';
import 'package:skivpn/screens/launch_failed_screen.dart';
import 'package:skivpn/screens/theme_data_dark.dart';
import 'package:skivpn/screens/themes.dart';
import 'package:skivpn/screens/widgets/routes.dart';
import 'package:skivpn/tray.dart';
import 'package:skivpn/windows_bounds.dart';

class MyApp extends StatefulWidget {
  final List<String> args;
  final StartFailedReason? startFailedReason;
  final String? startFailedReasonDesc;
  const MyApp({
    super.key,
    required this.args,
    required this.startFailedReason,
    required this.startFailedReasonDesc,
  });
  @override
  State<MyApp> createState() => MyAppState();
}

class MyAppState extends State<MyApp> with WidgetsBindingObserver {
  bool _launchAtStartup = false;
  bool _windowVisibleForMac = false;
  Tray? _tray;
  ListenerId _windowListenerId = 0;
  StreamSubscription<AppLocale>? _localeSub;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (PlatformUtils.isPC()) {
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        _windowListenerId = window.addListener(onWindowEvent);
      }

      _tray = Tray();
      _tray!.init(
        openExitOnly: widget.startFailedReason != null,
        onOpen: () async {
          final window = WindowManager.instance.getCurrent();
          if (window != null) {
            if (window.isMinimized) {
              window.restore();
            } else {
              window.show();
              onWindowRestore();
            }
          }
        },
        onExit: () async {
          await _quit();
        },
      );
    }
    AppLifecycleStateNofity.init();
    String launchStartupArg = widget.args.firstWhere(
      (element) => element == AppArgs.launchStartup,
      orElse: () => '',
    );
    _launchAtStartup = launchStartupArg.isNotEmpty;

    AppLifecycleStateNofity.stateLaunch(_launchAtStartup);
    _init();
  }

  @override
  void dispose() {
    _localeSub?.cancel();
    _localeSub = null;
    AppLifecycleStateNofity.uninit();
    WidgetsBinding.instance.removeObserver(this);
    if (PlatformUtils.isPC()) {
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        window.removeListener(_windowListenerId);
      }
      _tray?.dispose();
      _tray = null;
    }

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    switch (state) {
      case AppLifecycleState.resumed:
        AppLifecycleStateNofity.stateResumed("resumed");
        break;
      case AppLifecycleState.inactive:
        AppLifecycleStateNofity.stateInactive("inactive");
        break;
      case AppLifecycleState.detached:
        break;
      case AppLifecycleState.paused:
        AppLifecycleStateNofity.statePaused("paused");
        break;
      case AppLifecycleState.hidden:
        AppLifecycleStateNofity.stateInactive("hidden");
        break;
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _quit();
    return AppExitResponse.cancel;
  }

  @override
  void didHaveMemoryPressure() {
    Log.w("memoryPressure");
  }

  @override
  Widget build(BuildContext context) {
    List<NavigatorObserver> observers = [];

    observers.add(AppRouteObserver.instance);

    return MultiProvider(
      providers: [ChangeNotifierProvider.value(value: Themes())],
      child: Consumer<Themes>(
        builder: (context, appTheme, _) {
          Provider.of<Themes>(
            context,
          ).setTheme(SettingManager.getConfig().ui.theme, false);
          return Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.select):
                  ActivateIntent(), // for android tv OK/Select button
            },
            child: MaterialApp(
              //showSemanticsDebugger: false,
              debugShowCheckedModeBanner: false,
              locale: TranslationProvider.of(context).flutterLocale,
              supportedLocales: AppLocaleUtils.supportedLocales,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              navigatorObservers: observers,
              // Deep links delivered by the engine arrive as route names; without
              // this fallback Flutter crashes in _onUnknownRoute. The placeholder
              // dispatches skivpn:// URLs to SchemeHandler and is then removed.
              onUnknownRoute: (settings) => !Platform.isAndroid
                  ? null
                  : PageRouteBuilder<void>(
                      settings: settings,
                      opaque: false,
                      transitionDuration: Duration.zero,
                      reverseTransitionDuration: Duration.zero,
                      pageBuilder: (context, _, _) {
                        final name = settings.name ?? '';
                        final route = ModalRoute.of(context);
                        Log.w(
                          'onUnknownRoute: name:$name args: ${settings.arguments} \n',
                        );
                        WidgetsBinding.instance.addPostFrameCallback((_) async {
                          final navigator = Navigator.maybeOf(context);
                          if (name.startsWith("skivpn://") &&
                              context.mounted) {}
                          if (navigator != null &&
                              route != null &&
                              route.isActive) {
                            navigator.removeRoute(route);
                          }
                        });
                        return const SizedBox.shrink();
                      },
                    ),
              home: PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, result) {
                  if (Platform.isAndroid || Platform.isIOS) {
                    MoveToBackgroundUtils.moveToBackground();
                  }
                },
                child: widget.startFailedReason != null
                    ? LaunchFailedScreen(
                        startFailedReason: widget.startFailedReason!,
                        startFailedReasonDesc: widget.startFailedReasonDesc,
                      )
                    : HomeScreen(),
              ),
              builder: SettingManager.getConfig().ui.disableFontScaler
                  ? (context, widget) {
                      return MediaQuery(
                        data: MediaQuery.of(
                          context,
                        ).copyWith(textScaler: TextScaler.noScaling),
                        child: widget!,
                      );
                    }
                  : null,
              themeMode: appTheme.themeMode(),
              theme: appTheme.themeData(context),
              darkTheme: ThemeDataDark.theme(context),
            ),
          );
        },
      ),
    );
  }

  void onWindowEvent(WindowEvent event) {
    if (event is WindowFocusedEvent) {
      if (Platform.isMacOS) {
        if (!_windowVisibleForMac) {
          Log.d("onWindowFocus");
          _windowVisibleForMac = true;
          AppLifecycleStateNofity.stateResumed("restore");
        }
      }
    } else if (event is WindowBlurredEvent) {
    } else if (event is WindowMinimizedEvent) {
      Log.d("onWindowMinimize");
      _windowVisibleForMac = false;
      AppLifecycleStateNofity.statePaused("minimize");
      WindowBounds.saveWindowBounds();
    } else if (event is WindowMaximizedEvent) {
      WindowBounds.updateWindowBounds();
    } else if (event is WindowRestoredEvent) {
      onWindowRestore();
      WindowBounds.updateWindowBounds();
    } else if (event is WindowMovedEvent) {
      WindowBounds.updateWindowBounds();
    } else if (event is WindowResizedEvent) {
      WindowBounds.updateWindowBounds();
    } else if (event is WindowCloseRequestedEvent) {
      event.request.cancel();
      Log.d("onWindowClose");
      _windowVisibleForMac = false;
      AppLifecycleStateNofity.statePaused("close");
      WindowBounds.saveWindowBounds();

      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        window.hide();
      }
    } else if (event is WindowClosedEvent) {
      Log.d("onWindowClosed");
      _windowVisibleForMac = false;
      AppLifecycleStateNofity.statePaused("close");
      WindowBounds.saveWindowBounds();
    }
  }

  void onWindowRestore() {
    _windowVisibleForMac = true;
    Log.d("onWindowRestore");
    AppLifecycleStateNofity.stateResumed("restore");
  }

  void firstShowWindow(bool forceShow) {
    if (!PlatformUtils.isPC()) {
      return;
    }
    final setting = SettingManager.getConfig();
    if (Platform.isMacOS && setting.hideDockIcon) {
      FlutterVpnService.hideDockIcon(true);
    }
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      return;
    }
    if (forceShow || !setting.ui.hideAfterLaunch) {
      window.show();
      onWindowRestore();
    } else {
      window.hide();
    }
  }

  Future<void> _init() async {
    Biz.onEventExit = (() {
      _quit();
    });

    Biz.onEventVPNStateChanged = ((bool connected) {
      if (PlatformUtils.isPC()) {
        _tray?.setConnected(connected);
      }
    });
    if (widget.startFailedReason == null) {
      Biz.onEventInitHomeFinish.add(() {
        firstShowWindow(false);
      });

      await Biz.init(_launchAtStartup);
    } else {
      firstShowWindow(true);
    }
    if (Platform.isWindows) {
      WindowMessageUtils.setMessageEventCallback(
        WindowMessageUtils.WTS_CONSOLE_DISCONNECT,
        (message, wparam, lparam) async {
          await _quit();
        },
      );
      WindowMessageUtils.setMessageEventCallback(
        WindowMessageUtils.WM_WTSSESSION_CHANGE,
        (message, wparam, lparam) async {
          if (WindowMessageUtils.WTS_CONSOLE_DISCONNECT == wparam) {
            await _quit();
          }
        },
      );
    }
  }

  Future<void> _uninit() async {
    if (PlatformUtils.isPC()) {
      WindowMessageUtils.cancelAllMessageEventCallback();

      await WindowBounds.saveWindowBounds();
      final window = WindowManager.instance.getCurrent();
      if (window != null) {
        window.hide();
      }
    }
    if (widget.startFailedReason == null) {
      await Biz.uninit();
    }
  }

  Future<void> _quit() async {
    await _uninit();
    Future.delayed(const Duration(seconds: 0), () async {
      await Log.uninit();
      await ServicesBinding.instance.exitApplication(AppExitType.required);
    });
  }
}
