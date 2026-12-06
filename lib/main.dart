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
import 'services/audio_handler.dart';
import 'ui/home/home_screen.dart';
import 'ui/home/viewmodels/home_viewmodel.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    sqflite_ffi.sqfliteFfiInit();
    sqflite.databaseFactory = sqflite_ffi.databaseFactoryFfi;
  }

  final viewModel = HomeViewModel();
  await viewModel.initialize();

  if (Platform.isAndroid && viewModel.preferences.backgroundAudioEnabled) {
    try {
      final handler = await AudioService.init(
        builder: () => AuraAudioHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.aurampv.player.channel.audio',
          androidNotificationChannelName: 'AuraMPV 后台媒体播放',
          androidNotificationOngoing: true,
        ),
      );
      viewModel.audioHandler = handler;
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
      viewModel: viewModel,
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
  final HomeViewModel viewModel;
  final ColorScheme? initialLightDynamic;
  final ColorScheme? initialDarkDynamic;
  final String? initialMediaPath;

  const AuraMpvApp({
    super.key,
    required this.viewModel,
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
        await widget.viewModel.shutdown();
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
          if (widget.viewModel.isDisposed) {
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
      await widget.viewModel.shutdown();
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
      valueListenable: widget.viewModel.themeConfigNotifier,
      child: HomeScreen(
        viewModel: widget.viewModel,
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
