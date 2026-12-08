import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 桌面歌词跨窗口通道的回归约束。
///
/// 背景（真实闪退/歌词不显示事故）：
/// 主窗口与歌词子窗口曾用 `ChannelMode.unidirectional` 注册同名通道。
/// native 侧 ChannelRegistry 对 unidirectional 只允许一个 handler：
/// 主窗口先注册后，子窗口 `setMethodCallHandler` 抛
/// `CHANNEL_LIMIT_REACHED`，子窗口永远收不到歌词推送。
/// 修复为 bidirectional（两个引擎配对后可互相收发），并要求子窗口
/// 先注册 handler 再发 ready（否则自身未入 pair，invoke 抛
/// `CHANNEL_UNREGISTERED`）。
void main() {
  const root = 'lib/desktop_lyrics';
  final service = File('$root/desktop_lyrics_service.dart').readAsStringSync();
  final window = File('$root/lyrics_window_app.dart').readAsStringSync();

  test('主窗口与子窗口通道均为 bidirectional', () {
    for (final src in [service, window]) {
      expect(
        src,
        contains('mode: ChannelMode.bidirectional'),
        reason: '歌词通道必须用双向模式，否则子窗口 handler 注册失败',
      );
    }
    expect(service, isNot(contains('ChannelMode.unidirectional')));
    expect(window, isNot(contains('ChannelMode.unidirectional')));
  });

  test('子窗口先注册 handler 再发 ready', () {
    expect(
      window,
      contains('await _bindChannel();'),
      reason: '必须先注册 handler 进入配对',
    );
    expect(
      window,
      contains('await _initWindow();'),
      reason: 'ready 通知必须在注册 handler 之后',
    );
    final bindPos = window.indexOf('await _bindChannel();');
    final initPos = window.indexOf('await _initWindow();');
    expect(bindPos, greaterThan(0));
    expect(initPos, greaterThan(bindPos));
  });

  test('歌词行索引访问带负下标守卫', () {
    expect(
      window,
      contains('_currentIndex >= 0 && _currentIndex + 1 < _lines.length'),
      reason: '_currentIndex 初始为 -1，直接取 _lines[index+1] 会越界崩溃',
    );
  });
}
