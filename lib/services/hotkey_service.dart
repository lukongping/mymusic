import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

import '../contracts/errors.dart';
import 'playback_service.dart';

/// 全局快捷键服务：系统级播放/切歌/音量控制。
/// 使用 Ctrl+Alt 组合避免与常见应用冲突；快捷键只调用 PlaybackService 门面。
class HotkeyService {
  final PlaybackService playback;
  final List<HotKey> _registered = [];
  bool _initialized = false;

  /// 显示/隐藏窗口回调（由平台层注入，避免 services 依赖 platform 具体实现）。
  Future<void> Function()? onToggleWindow;

  HotkeyService({required this.playback});

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      await HotKeyManager.instance.unregisterAll();
      await _register(
        key: LogicalKeyboardKey.space,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => _togglePlayPause(),
      );
      await _register(
        key: LogicalKeyboardKey.arrowRight,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => playback.next(),
      );
      await _register(
        key: LogicalKeyboardKey.arrowLeft,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => playback.previous(),
      );
      await _register(
        key: LogicalKeyboardKey.arrowUp,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => _changeVolume(0.1),
      );
      await _register(
        key: LogicalKeyboardKey.arrowDown,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => _changeVolume(-0.1),
      );
      // Ctrl+Alt+H：显示 / 隐藏窗口（回调由平台层注入）。
      await _register(
        key: LogicalKeyboardKey.keyH,
        modifiers: [HotKeyModifier.control, HotKeyModifier.alt],
        handler: () => onToggleWindow?.call() ?? Future.value(),
      );
      _initialized = true;
    } catch (_) {
      // 平台不支持全局快捷键时静默降级。
    }
  }

  Future<void> _register({
    required KeyboardKey key,
    required List<HotKeyModifier> modifiers,
    required Future<void> Function() handler,
  }) async {
    final hotKey = HotKey(key: key, modifiers: modifiers);
    await HotKeyManager.instance.register(
      hotKey,
      keyDownHandler: (_) => handler(),
    );
    _registered.add(hotKey);
  }

  Future<void> _togglePlayPause() async {
    if (playback.state == PlaybackState.playing) {
      await playback.pause();
    } else {
      await playback.play();
    }
  }

  Future<void> _changeVolume(double delta) async {
    final current = playback.volume;
    final next = (current + delta).clamp(0.0, 1.0);
    await playback.setVolume(next);
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    try {
      await HotKeyManager.instance.unregisterAll();
    } catch (_) {}
    _registered.clear();
    _initialized = false;
  }
}
