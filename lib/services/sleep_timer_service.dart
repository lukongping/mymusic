import 'dart:async';

import 'package:flutter/foundation.dart';

/// 睡眠定时：到点停止播放。支持「倒计时」与「播完当前曲」两种模式。
class SleepTimerService {
  final VoidCallback onTimeUp;
  ValueNotifier<Duration?> remaining = ValueNotifier<Duration?>(null);
  Timer? _timer;
  bool _stopAfterTrack = false;

  SleepTimerService({required this.onTimeUp});

  bool get isActive => _timer != null || _stopAfterTrack;
  bool get stopAfterTrack => _stopAfterTrack;

  /// 设置倒计时（分钟）。<=0 取消。
  void start(Duration duration) {
    cancel();
    if (duration <= Duration.zero) return;
    remaining.value = duration;
    // tick 间隔取 1 秒与总时长的 1/10 中较小者，保证短倒计时也精确。
    final tick = duration ~/ 10 < const Duration(seconds: 1)
        ? duration ~/ 10
        : const Duration(seconds: 1);
    final effectiveTick = tick <= Duration.zero
        ? const Duration(milliseconds: 10)
        : tick;
    _timer = Timer.periodic(effectiveTick, (timer) {
      final next = (remaining.value ?? Duration.zero) - effectiveTick;
      if (next <= Duration.zero) {
        timer.cancel();
        _timer = null;
        remaining.value = null;
        onTimeUp();
      } else {
        remaining.value = next;
      }
    });
  }

  /// 播完当前曲后停止。
  void setStopAfterTrack(bool enabled) {
    _stopAfterTrack = enabled;
    if (enabled) {
      _timer?.cancel();
      _timer = null;
      remaining.value = null;
    }
  }

  /// 曲目播放完成时调用；若设置了「播完当前曲」，触发停止。
  void notifyTrackCompleted() {
    if (!_stopAfterTrack) return;
    _stopAfterTrack = false;
    onTimeUp();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _stopAfterTrack = false;
    remaining.value = null;
  }

  void dispose() {
    cancel();
    remaining.dispose();
  }
}
