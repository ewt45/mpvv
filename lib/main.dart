import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:audio_service/audio_service.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as sqflite_ffi;
import 'package:window_manager/window_manager.dart';
import 'controllers/player_controller.dart';
import 'screens/home_screen.dart';
import 'services/audio_handler.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    sqflite_ffi.sqfliteFfiInit();
    sqflite.databaseFactory = sqflite_ffi.databaseFactoryFfi;
  }

  final controller = AuraPlayerController();
  await controller.initialize();

  if (Platform.isAndroid && controller.preferences.backgroundAudioEnabled) {
    try {
      final handler = await AudioService.init(
        builder: () => AuraAudioHandler(controller.player),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.aurampv.player.channel.audio',
          androidNotificationChannelName: 'AuraMPV 后台媒体播放',
          androidNotificationOngoing: true,
        ),
      );
      controller.audioHandler = handler;
    } catch (_) {}
  }

  final (initialLightDynamic, initialDarkDynamic) =
      await _resolveInitialDynamicSchemes();

  String? initialMediaPath;
  for (final arg in args) {
    final trimmed = arg.trim();
    if (trimmed.isNotEmpty && !trimmed.startsWith('-')) {
      initialMediaPath = trimmed;
      break;
    }
  }

  runApp(
    AuraMpvApp(
      controller: controller,
      initialLightDynamic: initialLightDynamic,
      initialDarkDynamic: initialDarkDynamic,
      initialMediaPath: initialMediaPath,
    ),
  );
}

Future<(ColorScheme?, ColorScheme?)> _resolveInitialDynamicSchemes() async {
  try {
    final corePalette = await DynamicColorPlugin.getCorePalette().timeout(
      const Duration(milliseconds: 500),
      onTimeout: () => null,
    );
    if (corePalette != null) {
      return (
        corePalette.toColorScheme(),
        corePalette.toColorScheme(brightness: Brightness.dark),
      );
    }
  } catch (_) {}

  try {
    final accentColor = await DynamicColorPlugin.getAccentColor().timeout(
      const Duration(milliseconds: 500),
      onTimeout: () => null,
    );
    if (accentColor != null) {
      return (
        ColorScheme.fromSeed(
          seedColor: accentColor,
          brightness: Brightness.light,
        ),
        ColorScheme.fromSeed(
          seedColor: accentColor,
          brightness: Brightness.dark,
        ),
      );
    }
  } catch (_) {}

  return (null, null);
}

class AuraMpvApp extends StatefulWidget {
  final AuraPlayerController controller;
  final ColorScheme? initialLightDynamic;
  final ColorScheme? initialDarkDynamic;
  final String? initialMediaPath;

  const AuraMpvApp({
    super.key,
    required this.controller,
    this.initialLightDynamic,
    this.initialDarkDynamic,
    this.initialMediaPath,
  });

  @override
  State<AuraMpvApp> createState() => _AuraMpvAppState();
}

class _AuraMpvAppState extends State<AuraMpvApp> {
  AppLifecycleListener? _lifecycleListener;
  bool _closingWindow = false;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        await widget.controller.shutdown();
        return AppExitResponse.exit;
      },
    );

    if (Platform.isLinux) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _attachLinuxWindowHooks();
      });
    }
  }

  void _attachLinuxWindowHooks() {
    try {
      final window = WindowManager.instance.getCurrent();
      if (window == null) return;

      window.title = 'AuraMPV';
      window.minimumSize = const Size(720, 480).toNative();
      window.setSize(const Size(1280, 760).toNative(), false);

      window.addListener((event) {
        if (event is WindowCloseRequestedEvent) {
          if (widget.controller.isDisposed) {
            return;
          }
          // Cancel immediate GTK/OpenGL teardown while libmpv & Video texture
          // are gracefully released, then re-issue window.close().
          event.request.cancel();
          if (!_closingWindow) {
            _closingWindow = true;
            unawaited(_shutdownAndCloseWindow());
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _shutdownAndCloseWindow() async {
    try {
      await widget.controller.shutdown();
    } finally {
      try {
        WindowManager.instance.getCurrent()?.close();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<(int, bool)>(
      valueListenable: widget.controller.themeConfigNotifier,
      child: HomeScreen(
        controller: widget.controller,
        initialMediaPath: widget.initialMediaPath,
      ),
      builder: (context, themeCfg, homeChild) {
        final (seedValue, useDarkTheme) = themeCfg;
        final seed = Color(seedValue);
        return DynamicColorBuilder(
          builder: (lightDynamic, darkDynamic) {
            final effectiveLightDynamic =
                lightDynamic ?? widget.initialLightDynamic;
            final effectiveDarkDynamic =
                darkDynamic ?? widget.initialDarkDynamic;
            final lightScheme = effectiveLightDynamic ??
                ColorScheme.fromSeed(
                  seedColor: seed,
                  brightness: Brightness.light,
                );
            final darkScheme = effectiveDarkDynamic ??
                ColorScheme.fromSeed(
                  seedColor: seed,
                  brightness: Brightness.dark,
                );

            return MaterialApp(
              title: 'AuraMPV',
              debugShowCheckedModeBanner: true,
              themeMode: useDarkTheme ? ThemeMode.dark : ThemeMode.light,
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: lightScheme,
              ),
              darkTheme: ThemeData(
                useMaterial3: true,
                colorScheme: darkScheme,
              ),
              home: homeChild,
            );
          },
        );
      },
    );
  }
}
