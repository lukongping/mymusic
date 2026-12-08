import 'dart:io';

/// 桌面歌词窗口通信协议：主窗口与歌词子窗口（独立 Flutter engine）共享。
class LyricsProtocol {
  LyricsProtocol._();

  /// 自测诊断：同步写文件，避免进程被强杀时 stdout 缓冲丢失。
  ///正常运行时不产生任何文件。
  static void selftestLog(String line) {
    if (Platform.environment['MYMUSIC_SELFTEST_LYRICS'] != '1') return;
    try {
      File(
        '${Directory.current.path}${Platform.pathSeparator}lyrics_selftest.log',
      ).writeAsStringSync(
        '${DateTime.now().toIso8601String()} $line\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  /// 窗口启动参数标识：主窗口无此参数，歌词窗口携带 'desktop_lyrics'。
  static const String windowArg = 'desktop_lyrics';

  /// 跨 engine 方法通道名。
  static const String channelName = 'mymusic.desktop_lyrics';

  // 主窗口 → 歌词窗口
  static const String methodUpdateLyrics = 'updateLyrics';
  static const String methodUpdatePosition = 'updatePosition';
  static const String methodSetVisible = 'setVisible';
  static const String methodSetStyle = 'setStyle';
  static const String methodClose = 'close';

  // 歌词窗口 → 主窗口
  static const String methodReady = 'ready';
  static const String methodRequestClose = 'requestClose';
}
