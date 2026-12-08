import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_lyrics/lyrics_protocol.dart';
import 'desktop_lyrics/lyrics_window_app.dart';
import 'platform/desktop_adapter.dart';
import 'services/app_container.dart';
import 'ui/app_shell.dart';
import 'ui/theme.dart';

/// 调试日志开关：容器初始化后按用户偏好更新；启动阶段默认开启以保留排障信息。
bool _logErrors = true;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // desktop_multi_window 给子引擎传入 ['multi_window', windowId, arguments]。
  // 直接按参数分派：既省掉主窗口 2 秒探测，也避免探测失败时在歌词子引擎
  // 里重复初始化整个 AppContainer（曾导致子窗口崩溃）。
  final isSubEngine = args.isNotEmpty && args.first == 'multi_window';
  final isLyricsEngine = isSubEngine &&
      args.length >= 3 &&
      args[2] == LyricsProtocol.windowArg;
  _installErrorHandlers(subEngine: isSubEngine);
  if (isSubEngine) {
    // 目前只有一种子窗口：桌面歌词。未知子窗口也走轻量 UI，绝不初始化
    // 第二份曲库/播放引擎。
    runApp(LyricsWindowApp(
      diagnosticTag: isLyricsEngine ? 'desktop_lyrics' : 'unknown',
    ));
    return;
  }

  // 先渲染启动页再初始化：此前窗口 show() 之前要等窗口探测、Hive、
  // mpv 引擎、媒体会话等串行完成，用户实测白屏约 2 秒。
  // 现在窗口一显示就是有内容的启动页，初始化完成后原子切换到主界面。
  final boot = ValueNotifier<BootState>(BootState());
  runApp(BootApp(boot: boot));

  AppContainer? container;
  String? startupError;
  try {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(1280, 800),
      minimumSize: Size(960, 640),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.normal,
    );
    // 初始化阶段先拦截关闭；DesktopAdapter 接管后 X 会真正退出进程。
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });

    container = AppContainer.instance;
    await container.initialize();
    _logErrors = await container.prefs.debugLogging();
    await DesktopAdapter.instance.initialize(container);
    // 显示/隐藏窗口快捷键回调（platform 单例 → services，避免反向依赖）。
    container.hotkeys.onToggleWindow =
        () => DesktopAdapter.instance.toggleWindow();
  } catch (e, stack) {
    // 初始化失败时绝不能把半成品容器交给 UI：late 字段未初始化会让
    // LibraryScreen 等页面在重建时抛错，看起来像随机崩溃。
    container = null;
    startupError = '$e\n$stack';
    _writeStartupLog('Startup failed: $startupError');
    // 初始化失败时必须解除关闭拦截，否则窗口看起来像“卡死无法关闭”。
    try {
      await windowManager.setPreventClose(false);
    } catch (_) {}
  }

  boot.value = BootState(container: container, error: startupError);
}

/// 启动状态：未就绪 = 启动页；有容器 = 主界面；有错误 = 可见错误页。
class BootState {
  final AppContainer? container;
  final String? error;

  const BootState({this.container, this.error});
}

/// 启动页与初始化完成后的主界面共用一个 MaterialApp 壳，
/// 避免切换瞬间黑屏。
class BootApp extends StatelessWidget {
  final ValueNotifier<BootState> boot;

  const BootApp({super.key, required this.boot});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BootState>(
      valueListenable: boot,
      builder: (context, state, _) {
        // 错误优先：即使 container 已赋值，只要初始化抛过错就展示错误页，
        // 避免部分初始化的容器进入 UI 造成 late 字段崩溃。
        if (state.error != null) {
          return ProviderScope(child: StartupErrorApp(message: state.error!));
        }
        if (state.container != null) {
          return ProviderScope(child: MyMusicApp(container: state.container!));
        }
        return MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.system,
          home: const StartupSplash(),
        );
      },
    );
  }
}

class StartupSplash extends StatelessWidget {
  const StartupSplash({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 18),
            Text(
              'MyMusic',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '正在准备曲库与播放引擎…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: 180,
              child: LinearProgressIndicator(
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全局错误捕获必须在 runApp 之前安装，否则歌词子引擎的错误无处可查。
void _installErrorHandlers({required bool subEngine}) {
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (_logErrors) {
      _writeStartupLog(
        'FlutterError: ${details.exception}\n${details.stack}',
        subEngine: subEngine,
      );
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    if (_logErrors) {
      _writeStartupLog('Uncaught: $error\n$stack', subEngine: subEngine);
    }
    return true;
  };
}

void _writeStartupLog(String text, {bool subEngine = false}) {
  try {
    final name = subEngine ? 'lyrics_window_error.log' : 'startup_error.log';
    final file = File(
      '${Directory.current.path}${Platform.pathSeparator}$name',
    );
    file.writeAsStringSync(
      '${DateTime.now()}\n$text\n\n',
      mode: FileMode.append,
    );
  } catch (_) {
    // 日志写入失败时不影响主流程。
  }
}

Future<void> _exitApp() async {
  try {
    await windowManager.setPreventClose(false);
    await windowManager.close();
  } catch (_) {
    // 窗口服务不可用时直接退出进程。
  }
  exit(0);
}

/// 启动失败时的可见错误页，替代白屏，便于用户反馈问题。
class StartupErrorApp extends StatelessWidget {
  final String message;
  const StartupErrorApp({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 48),
                const SizedBox(height: 16),
                const Text(
                  '启动失败',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text('错误详情已写入 startup_error.log，请将该文件反馈给开发者。'),
                const SizedBox(height: 16),
                SizedBox(
                  height: 200,
                  child: SingleChildScrollView(
                    child: SelectableText(
                      message,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _exitApp,
                  icon: const Icon(Icons.exit_to_app),
                  label: const Text('退出程序'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MyMusicApp extends StatelessWidget {
  final AppContainer container;

  const MyMusicApp({super.key, required this.container});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: container.fontScale,
      builder: (context, scale, _) => MaterialApp(
        title: 'MyMusic',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light.copyWith(
          textTheme: _scaleText(AppTheme.light.textTheme, scale),
        ),
        darkTheme: AppTheme.dark.copyWith(
          textTheme: _scaleText(AppTheme.dark.textTheme, scale),
        ),
        themeMode: ThemeMode.system,
        home: AppShell(container: container),
      ),
    );
  }

  /// 按用户字体缩放调整各字号（仅在非 1.0 时重建 TextTheme）。
  static TextTheme _scaleText(TextTheme base, double scale) {
    if ((scale - 1.0).abs() < 0.01) return base;
    return base.copyWith(
      displayLarge: base.displayLarge?.copyWith(fontSize: _sz(base.displayLarge?.fontSize, scale)),
      displayMedium: base.displayMedium?.copyWith(fontSize: _sz(base.displayMedium?.fontSize, scale)),
      displaySmall: base.displaySmall?.copyWith(fontSize: _sz(base.displaySmall?.fontSize, scale)),
      headlineLarge: base.headlineLarge?.copyWith(fontSize: _sz(base.headlineLarge?.fontSize, scale)),
      headlineMedium: base.headlineMedium?.copyWith(fontSize: _sz(base.headlineMedium?.fontSize, scale)),
      headlineSmall: base.headlineSmall?.copyWith(fontSize: _sz(base.headlineSmall?.fontSize, scale)),
      titleLarge: base.titleLarge?.copyWith(fontSize: _sz(base.titleLarge?.fontSize, scale)),
      titleMedium: base.titleMedium?.copyWith(fontSize: _sz(base.titleMedium?.fontSize, scale)),
      titleSmall: base.titleSmall?.copyWith(fontSize: _sz(base.titleSmall?.fontSize, scale)),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: _sz(base.bodyLarge?.fontSize, scale)),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: _sz(base.bodyMedium?.fontSize, scale)),
      bodySmall: base.bodySmall?.copyWith(fontSize: _sz(base.bodySmall?.fontSize, scale)),
      labelLarge: base.labelLarge?.copyWith(fontSize: _sz(base.labelLarge?.fontSize, scale)),
      labelMedium: base.labelMedium?.copyWith(fontSize: _sz(base.labelMedium?.fontSize, scale)),
      labelSmall: base.labelSmall?.copyWith(fontSize: _sz(base.labelSmall?.fontSize, scale)),
    );
  }

  static double? _sz(double? size, double scale) =>
      size == null ? null : size * scale;
}
