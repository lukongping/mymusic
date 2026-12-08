import 'dart:async';

import '../contracts/errors.dart';
import '../domain/event_bus.dart';

/// 网络状态感知（被动判定）：
/// - 连续 N 次网络类失败（超时/网络错误/HTTP 5xx）判定为离线；
/// - 任意一次成功（搜索完成 / 播放开始）立即恢复在线。
/// 不引入 connectivity 依赖，避免平台权限与包体开销；
/// 判定依据来自真实请求结果，比单纯「有无网卡」更贴近音源可用性。
class NetworkMonitorService {
  final EventBus eventBus;
  final Future<void> Function(bool offline)? onOfflineSuggested;

  /// 连续失败多少次判定离线。
  final int failureThreshold;

  NetworkMonitorService({
    required this.eventBus,
    this.onOfflineSuggested,
    this.failureThreshold = 3,
  });

  StreamSubscription<DomainEvent>? _sub;
  int _consecutiveFailures = 0;
  bool _online = true;

  bool get isOnline => _online;

  void start() {
    if (_sub != null) return;
    _sub = eventBus.stream.listen(_onEvent);
  }

  void _onEvent(DomainEvent event) {
    if (event is SearchCompletedEvent) {
      recordSuccess();
      return;
    }
    if (event is SourceFailedEvent) {
      if (_isNetworkError(event.error)) recordFailure();
      return;
    }
    if (event is PlaybackFailedEvent) {
      if (_isNetworkError(event.error)) recordFailure();
    }
  }

  static bool _isNetworkError(AppError error) =>
      error.code == AppErrorCode.networkTimeout ||
      error.code == AppErrorCode.networkError ||
      error.code == AppErrorCode.httpError;

  /// 记录一次网络失败；达到阈值则判定离线并发事件。
  void recordFailure() {
    _consecutiveFailures++;
    if (_online && _consecutiveFailures >= failureThreshold) {
      _online = false;
      eventBus.emit(NetworkStatusEvent(online: false));
      onOfflineSuggested?.call(true);
    }
  }

  /// 记录一次成功；立即恢复在线并发事件。
  void recordSuccess() {
    _consecutiveFailures = 0;
    if (!_online) {
      _online = true;
      eventBus.emit(NetworkStatusEvent(online: true));
    }
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
