import 'dart:async';

import '../contracts/errors.dart';

/// 领域事件：所有插件抛出的错误、音源失效、状态变更统一走这里，
/// 由 FailureRecovery / UI 订阅处理。
sealed class DomainEvent {
  final DateTime timestamp;

  DomainEvent() : timestamp = DateTime.now();
}

class SourceFailedEvent extends DomainEvent {
  final String sourceId;
  final AppError error;

  SourceFailedEvent({required this.sourceId, required this.error});
}

class SourceRecoveredEvent extends DomainEvent {
  final String sourceId;

  SourceRecoveredEvent({required this.sourceId});
}

class PlaybackFailedEvent extends DomainEvent {
  final String engineId;
  final AppError error;

  PlaybackFailedEvent({required this.engineId, required this.error});
}

class SearchCompletedEvent extends DomainEvent {
  final String requestId;
  final int resultCount;

  SearchCompletedEvent({required this.requestId, required this.resultCount});
}

class LibraryChangedEvent extends DomainEvent {}

/// 网络状态变化：连续请求失败判定为离线，恢复成功则回到在线。
class NetworkStatusEvent extends DomainEvent {
  final bool online;
  NetworkStatusEvent({required this.online});
}

/// 进程内事件总线。
class EventBus {
  final StreamController<DomainEvent> _controller =
      StreamController<DomainEvent>.broadcast();

  Stream<DomainEvent> get stream => _controller.stream;

  void emit(DomainEvent event) {
    if (_controller.isClosed) return;
    _controller.add(event);
  }

  void dispose() => _controller.close();
}
