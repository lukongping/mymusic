import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'lyrics_protocol.dart';

/// 桌面歌词浮窗（运行在独立 Flutter engine）。
///
/// 透明、无边框、置顶，仅显示当前歌词行；通过 WindowMethodChannel
/// 接收主窗口推送的歌词与进度。点击关闭图标时通知主窗口一并收起。
class LyricsWindowApp extends StatefulWidget {
  /// 写入子引擎日志的标识，便于区分桌面歌词与其他子窗口。
  final String diagnosticTag;

  const LyricsWindowApp({super.key, this.diagnosticTag = 'desktop_lyrics'});

  @override
  State<LyricsWindowApp> createState() => _LyricsWindowAppState();
}

class _LyricsWindowAppState extends State<LyricsWindowApp> {
  List<String> _lines = const [];
  int _currentIndex = -1;
  double _fontSize = 28;
  double _opacity = 0.9;
  Color _color = Colors.white;

  // 与主窗口配对双向通信：子窗口注册 handler 接收歌词/样式，
  // 同时通过 invokeMethod 上报 ready / 关闭请求。
  // 不能用 unidirectional（只允许一个 handler，此处会注册失败）。
  static const channel = WindowMethodChannel(
    LyricsProtocol.channelName,
    mode: ChannelMode.bidirectional,
  );

  /// 子窗口自身的原生能力（拖动）由 runner 直连，不经过 window_manager。
  static const MethodChannel _nativeChannel =
      MethodChannel('mymusic/lyrics_window');

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  /// 顺序至关重要：bidirectional 通道要求双方都注册后才可互相 invoke。
  /// 必须先注册自身 handler（进入配对），再发 ready；否则 ready 会抛
  /// CHANNEL_UNREGISTERED，主窗口收不到通知，歌词不会推送。
  Future<void> _initialize() async {
    await _bindChannel();
    await _initWindow();
  }

  Future<void> _initWindow() async {
    // 窗口样式/置顶/位置由 runner 在创建子窗口时直接设置；子引擎不注册
    // window_manager，避免旧版插件的全局 MethodChannel 覆盖主引擎。
    try {
      // 通知主窗口：歌词窗口已就绪，可以开始推送数据。
      if (Platform.environment['MM_TEST_SKIP_READY'] != '1') {
        await channel.invokeMethod(LyricsProtocol.methodReady);
        LyricsProtocol.selftestLog('CHILD ready sent');
      }
    } catch (e) {
      LyricsProtocol.selftestLog('CHILD ready FAILED: $e');
      // ignore: avoid_print
      print('[${widget.diagnosticTag}] window init failed: $e');
    }
  }

  Future<void> _bindChannel() async {
    try {
      await _bindChannelImpl();
      LyricsProtocol.selftestLog('CHILD handler registered');
    } catch (e) {
      LyricsProtocol.selftestLog('CHILD handler FAILED: $e');
      // ignore: avoid_print
      print('[${widget.diagnosticTag}] channel bind failed: $e');
    }
  }

  Future<void> _bindChannelImpl() async {
    await channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case LyricsProtocol.methodUpdateLyrics:
          final data = call.arguments;
          if (data is Map) {
            final rawLines = data['lines'];
            final parsed = rawLines is String
                ? _decodeLines(rawLines)
                : rawLines;
            if (!mounted) return null;
            setState(() {
              _lines =
                  (parsed as List?)?.map((e) => e.toString()).toList() ??
                  const [];
              _currentIndex = (data['index'] as num?)?.toInt() ?? -1;
            });
            LyricsProtocol.selftestLog(
              'CHILD got lyrics lines=${_lines.length}',
            );
          }
          break;
        case LyricsProtocol.methodUpdatePosition:
          final data = call.arguments;
          if (data is Map) {
            if (!mounted) return null;
            setState(() {
              _currentIndex = (data['index'] as num?)?.toInt() ?? _currentIndex;
            });
          }
          break;
        case LyricsProtocol.methodSetStyle:
          final data = call.arguments;
          if (data is Map) {
            if (!mounted) return null;
            setState(() {
              _fontSize = (data['fontSize'] as num?)?.toDouble() ?? _fontSize;
              _opacity = (data['opacity'] as num?)?.toDouble() ?? _opacity;
              final colorValue = data['color'] as int?;
              if (colorValue != null) _color = Color(colorValue);
            });
          }
          break;
        // 显示/隐藏/关闭由主窗口的 WindowController 直接操作子窗口，
        // 子引擎不再通过 window_manager 控制自身。
      }
      return null;
    });
  }

  List<String> _decodeLines(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => e.toString()).toList();
    } catch (_) {}
    return raw.split('\n');
  }

  @override
  Widget build(BuildContext context) {
    final current = (_currentIndex >= 0 && _currentIndex < _lines.length)
        ? _lines[_currentIndex]
        : (_lines.isNotEmpty ? _lines.first : '🎵 桌面歌词已开启');
    final next = (_currentIndex >= 0 && _currentIndex + 1 < _lines.length)
        ? _lines[_currentIndex + 1]
        : '';

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Listener(
          onPointerDown: (event) {
            if (event.buttons == 1 && event.kind == PointerDeviceKind.mouse) {
              _nativeChannel.invokeMethod<void>('startDragging').catchError((
                _,
              ) {});
            }
          },
          child: Opacity(
            opacity: _opacity,
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0x80000000),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        current,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: _fontSize,
                          fontWeight: FontWeight.bold,
                          color: _color,
                          shadows: const [
                            Shadow(blurRadius: 6, color: Colors.black),
                          ],
                        ),
                      ),
                      if (next.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            next,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: _fontSize * 0.6,
                              color: _color.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                    ],
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: IconButton(
                      icon: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.white70,
                      ),
                      tooltip: '关闭桌面歌词',
                      onPressed: () async {
                        await channel.invokeMethod(
                          LyricsProtocol.methodRequestClose,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    channel.setMethodCallHandler(null);
    super.dispose();
  }
}
