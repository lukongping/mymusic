import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/services/play_stats_service.dart';
import 'package:mymusic/services/sleep_timer_service.dart';

void main() {
  group('SleepTimer Wave6', () {
    test('倒计时到点触发停止', () async {
      var stopped = 0;
      final timer = SleepTimerService(onTimeUp: () => stopped++);
      timer.start(const Duration(milliseconds: 50));
      expect(timer.isActive, true);
      // 用轮询等待条件成立，而非固定 sleep：全量并发时定时器调度会被
      // 其他测试延迟，固定 250ms 等待会造成偶发失败（flaky）。
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (stopped == 0 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(stopped, 1);
      expect(timer.isActive, false);
      timer.dispose();
    });

    test('取消后不触发', () async {
      var stopped = 0;
      final timer = SleepTimerService(onTimeUp: () => stopped++);
      timer.start(const Duration(milliseconds: 50));
      timer.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(stopped, 0);
      timer.dispose();
    });

    test('播完当前曲模式在完成时停止且只触发一次', () {
      var stopped = 0;
      final timer = SleepTimerService(onTimeUp: () => stopped++);
      timer.setStopAfterTrack(true);
      expect(timer.isActive, true);
      timer.notifyTrackCompleted();
      timer.notifyTrackCompleted(); // 第二次不应重复触发
      expect(stopped, 1);
      expect(timer.isActive, false);
      timer.dispose();
    });
  });

  group('PlayStats Wave6', () {
    test('播放次数累计', () {
      final stats = PlayStatsService();
      stats.recordPlay();
      stats.recordPlay();
      expect(stats.totalPlays.value, 2);
      stats.dispose();
    });

    test('进度增量累计时长，seek 跳变不计入', () async {
      final stats = PlayStatsService();
      final controller = StreamController<Duration>.broadcast();
      stats.startCounting(controller.stream);

      controller.add(const Duration(seconds: 1));
      controller.add(const Duration(seconds: 2)); // +1
      controller.add(const Duration(seconds: 3)); // +1
      controller.add(Duration.zero); // seek 回退，不计
      controller.add(const Duration(seconds: 100)); // 跳变 >3s，不计
      await Future<void>.delayed(Duration.zero);

      expect(stats.todaySeconds, 3, reason: '1→2→3 各 +1，回退与跳变不计');
      await controller.close();
      stats.dispose();
    });

    test('序列化往返保留统计', () {
      final stats = PlayStatsService();
      stats.recordPlay();
      final data = stats.toJson();
      final restored = PlayStatsService();
      restored.restore(data);
      expect(restored.totalPlays.value, 1);
      stats.dispose();
      restored.dispose();
    });
  });
}
