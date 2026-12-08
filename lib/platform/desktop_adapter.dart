import 'dart:io';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../contracts/errors.dart';
import '../services/app_container.dart';

/// 桌面适配层：只放系统基础能力（托盘、窗口）。
/// 严禁在此放置播放、音源等业务逻辑——业务动作只通过 AppContainer 门面转发。
class DesktopAdapter with TrayListener, WindowListener {
  static final DesktopAdapter instance = DesktopAdapter._();
  DesktopAdapter._();

  bool _initialized = false;
  bool _exiting = false;
  AppContainer? _container;

  bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  Future<void> initialize(AppContainer container) async {
    if (_initialized || !_isDesktop) return;
    _container = container;
    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    trayManager.addListener(this);
    await _setupTray();
    _initialized = true;
  }

  Future<void> _setupTray() async {
    // 工作目录可能是项目根或 Release 目录，逐个尝试，任一成功即可。
    final candidates = Platform.isWindows
        ? const ['windows/runner/resources/app_icon.ico', 'app_icon.ico']
        : const ['assets/tray_icon.png'];
    var iconSet = false;
    for (final path in candidates) {
      try {
        await trayManager.setIcon(path);
        iconSet = true;
        break;
      } catch (_) {
        // 尝试下一个候选路径。
      }
    }
    if (!iconSet) {
      // 图标资源缺失时托盘菜单仍可用，仅图标为默认。
    }
    await trayManager.setToolTip('MyMusic');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'show', label: '显示窗口'),
          MenuItem(key: 'play_pause', label: '播放 / 暂停'),
          MenuItem(key: 'previous', label: '上一曲'),
          MenuItem(key: 'next', label: '下一曲'),
          MenuItem.separator(),
          MenuItem(key: 'quit', label: '退出'),
        ],
      ),
    );
  }

  @override
  void onTrayIconMouseDown() => toggleWindow();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final container = _container;
    switch (menuItem.key) {
      case 'show':
        windowManager.show();
        windowManager.focus();
        break;
      case 'play_pause':
        if (container != null) {
          if (container.playback.state == PlaybackState.playing) {
            container.playback.pause();
          } else {
            container.playback.play();
          }
        }
        break;
      case 'previous':
        container?.playback.previous();
        break;
      case 'next':
        container?.playback.next();
        break;
      case 'quit':
        _quit();
        break;
    }
  }

  /// 点击窗口关闭按钮：按偏好决定「最小化到托盘」或「退出」。
  /// 默认退出（与旧版一致，避免用户误以为卡死）；用户可在设置中开启最小化到托盘。
  @override
  void onWindowClose() async {
    if (_exiting) return;
    final minimize = _container != null
        ? await _container!.prefs.minimizeToTray()
        : false;
    if (minimize) {
      await windowManager.hide();
    } else {
      await _quit();
    }
  }

  Future<void> _quit() async {
    if (_exiting) return;
    _exiting = true;
    try {
      await _container?.savePlaybackSnapshot();
      await _container?.dispose();
      await trayManager.destroy();
    } catch (_) {
      // 退出路径不能因为单个资源释放失败而卡住。
    } finally {
      try {
        await windowManager.setPreventClose(false);
        await windowManager.close();
      } catch (_) {}
      exit(0);
    }
  }

  Future<void> hideToTray() => windowManager.hide();

  Future<void> toggleWindow() async {
    if (await windowManager.isVisible()) {
      await windowManager.hide();
    } else {
      await windowManager.show();
      await windowManager.focus();
    }
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    await trayManager.destroy();
    _initialized = false;
  }
}
