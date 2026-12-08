import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/contracts/errors.dart';
import 'package:mymusic/domain/event_bus.dart';
import 'package:mymusic/services/network_monitor_service.dart';

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  group('NetworkMonitor Wave4', () {
    test('连续网络失败达阈值判定离线', () async {
      final bus = EventBus();
      final events = <NetworkStatusEvent>[];
      bus.stream
          .where((e) => e is NetworkStatusEvent)
          .cast<NetworkStatusEvent>()
          .listen(events.add);
      final monitor = NetworkMonitorService(
        eventBus: bus,
        failureThreshold: 2,
      );
      monitor.start();

      monitor.recordFailure();
      await _flush();
      expect(events, isEmpty, reason: '未达阈值不应判定离线');
      monitor.recordFailure();
      await _flush();
      expect(events.length, 1);
      expect(events.first.online, false);
      expect(monitor.isOnline, false);

      await monitor.dispose();
      bus.dispose();
    });

    test('成功后恢复在线', () async {
      final bus = EventBus();
      final events = <NetworkStatusEvent>[];
      bus.stream
          .where((e) => e is NetworkStatusEvent)
          .cast<NetworkStatusEvent>()
          .listen(events.add);
      final monitor = NetworkMonitorService(
        eventBus: bus,
        failureThreshold: 1,
      );
      monitor.start();

      monitor.recordFailure();
      await _flush();
      expect(monitor.isOnline, false);
      bus.emit(SearchCompletedEvent(requestId: 'r', resultCount: 0));
      await _flush();
      expect(monitor.isOnline, true);
      expect(events.length, 2);
      expect(events.last.online, true);

      await monitor.dispose();
      bus.dispose();
    });

    test('非网络错误不触发离线判定', () async {
      final bus = EventBus();
      final monitor = NetworkMonitorService(
        eventBus: bus,
        failureThreshold: 1,
      );
      monitor.start();
      bus.emit(
        SourceFailedEvent(
          sourceId: 's',
          error: const AppError(AppErrorCode.permissionDenied, 'no perm'),
        ),
      );
      await _flush();
      expect(monitor.isOnline, true, reason: '权限错误不应判定为断网');
      await monitor.dispose();
      bus.dispose();
    });
  });
}
