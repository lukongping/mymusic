import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import '../contracts/errors.dart';
import '../core/lyric.dart';
import '../core/track.dart';
import '../services/app_container.dart';
import 'lyrics_protocol.dart';

/// 主窗口侧的桌面歌词控制器：创建歌词浮窗、同步歌词与进度。
/// 遵循六层架构：归属 platform 能力，通过 AppContainer 门面访问业务服务。
class DesktopLyricsService {
  final AppContainer container;
  WindowController? _window;
  final List<StreamSubscription> _subs = [];
  bool _open = false;
  List<String> _lines = const [];
  int _lastIndex = -2;

  /// 最近一次打开/同步失败原因；UI 必须如实展示，不再静默吞掉。
  String? lastError;

  // 主窗口与歌词子窗口需要双向收发（主→子推歌词，子→主报 ready/关闭），
  // 必须用 bidirectional：unidirectional 只允许一个引擎注册 handler，
  // 子窗口注册会报 CHANNEL_LIMIT_REACHED，导致歌词永远推不到浮窗。
  static const channel = WindowMethodChannel(
    LyricsProtocol.channelName,
    mode: ChannelMode.bidirectional,
  );

  DesktopLyricsService({required this.container});

  bool get isOpen => _open;

  Future<void> initialize() async {
    // 主窗口注册为单向通道的监听者，接收歌词窗口的 ready / 关闭请求。
    try {
      await channel.setMethodCallHandler((call) async {
        if (call.method == LyricsProtocol.methodReady) {
          await _pushAll();
        } else if (call.method == LyricsProtocol.methodRequestClose) {
          await close();
        }
        return null;
      });
    } catch (e) {
      lastError = '歌词通道注册失败: $e';
      // ignore: avoid_print
      print('[desktop_lyrics] $lastError');
    }
  }

  Future<void> open() async {
    if (_open) {
      await _window?.show();
      return;
    }
    try {
      // 子窗口只创建一次，之后隐藏/复用以避免 Flutter engine 泄漏。
      _window ??= await WindowController.create(
        WindowConfiguration(
          arguments: LyricsProtocol.windowArg,
          hiddenAtLaunch: true,
        ),
      );
      await _window!.show();

      if (_subs.isEmpty) {
        _subs.add(
          container.playback.queue.currentStream.listen(_onTrackChanged),
        );
        _subs.add(
          container.playback.progressStream.listen(_onProgress, onError: (_) {}),
        );
      }
      _open = true;
      lastError = null;
      // 恢复用户保存的字体/颜色/透明度到歌词窗口；样式失败不应让窗口消失。
      try {
        await applySavedStyle();
      } catch (e) {
        lastError = '歌词样式同步失败: $e';
      }

      final current = container.playback.queue.current;
      if (current != null) await _loadLyrics(current);

      // 兜底：即使歌词窗口 ready 消息丢失，也延时推送一次。
      Timer(const Duration(milliseconds: 800), () async {
        if (_open) await _pushAll();
      });
    } catch (e) {
      _open = false;
      _window = null;
      lastError = '桌面歌词打开失败: $e';
      // ignore: avoid_print
      print('[desktop_lyrics] $lastError');
    }
  }

  Future<void> close() async {
    if (!_open) return;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    try {
      // 由主窗口直接控制子窗口；子引擎不注册 window_manager。
      await _window?.hide();
    } catch (_) {}
    _open = false;
    lastError = null;
  }

  Future<void> toggle() => _open ? close() : open();

  /// 设置歌词窗口样式（字号/颜色/透明度），打通此前无人发送的 methodSetStyle。
  Future<void> setStyle({
    required double fontSize,
    required int color,
    required double opacity,
  }) async {
    await _send(LyricsProtocol.methodSetStyle, {
      'fontSize': fontSize,
      'color': color,
      'opacity': opacity,
    });
  }

  /// 用持久化的样式初始化歌词窗口（打开时调用一次）。
  Future<void> applySavedStyle() async {
    final fontSize = await container.prefs.lyricFontSize();
    final color = await container.prefs.lyricColor();
    final opacity = await container.prefs.lyricOpacity();
    await setStyle(fontSize: fontSize, color: color, opacity: opacity);
  }

  /// 歌词加载序号：快速切歌时旧曲目的异步解析结果不得覆盖新曲目歌词。
  int _lyricEpoch = 0;

  Future<void> _onTrackChanged(Track? track) async {
    if (track != null) await _loadLyrics(track);
  }

  Future<void> _loadLyrics(Track track) async {
    final epoch = ++_lyricEpoch;
    Lyric? lyric;
    // 优先本地缓存的原文（含同名 lrc 文件）。
    final raw = container.lyric.getRaw(track.id);
    if (raw != null && raw.isNotEmpty) {
      lyric = container.lyric.parseLocal(raw);
    }
    lyric ??= await container.lyric.fetchFromPlugins(track);
    if (epoch != _lyricEpoch) return; // 期间已切歌，丢弃过期结果
    _currentLyric = lyric;
    _lines = lyric?.lines.map((l) => l.text).toList() ?? const [];
    _lastIndex = -2;
    await _pushLyrics();
  }

  void _onProgress(ProgressEvent event) {
    final lyric = _currentLyric;
    if (lyric == null) return;
    final index = lyric.indexAt(event.position);
    if (index == _lastIndex) return;
    _lastIndex = index;
    _send(LyricsProtocol.methodUpdatePosition, {'index': index});
  }

  Lyric? _currentLyric;

  Future<void> _pushAll() async {
    await _pushLyrics();
    await _send(LyricsProtocol.methodUpdatePosition, {'index': _lastIndex});
  }

  Future<void> _pushLyrics() async {
    await _send(LyricsProtocol.methodUpdateLyrics, {
      'lines': jsonEncode(_lines),
      'index': _lastIndex,
    });
  }

  Future<void> _send(String method, Object? args) async {
    if (!_open) return;
    try {
      await channel.invokeMethod(method, args);
    } catch (_) {
      // 歌词窗口可能尚未就绪，忽略；ready 回调会重推。
    }
  }

  Future<void> dispose() async {
    await close();
    try {
      await channel.setMethodCallHandler(null);
    } catch (_) {}
  }
}
