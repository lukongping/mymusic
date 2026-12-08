/// 统一错误码：所有插件/适配器的异常都必须归一到此类错误，
/// 领域层只处理这套标准错误，不感知底层实现差异。
enum AppErrorCode {
  unknown,
  networkTimeout,
  networkError,
  httpError,
  permissionDenied,
  protocolIncompatible,
  pluginNotFound,
  pluginDisabled,
  pluginCrashed,
  parseError,
  normalizeError,
  noSourceAvailable,
  decodeError,
  unsupportedFormat,
  storageError,
  migrationError,
  cancelled,
}

class AppError implements Exception {
  final AppErrorCode code;
  final String message;
  final String? sourceId;
  final Object? cause;
  final StackTrace? stackTrace;

  const AppError(
    this.code,
    this.message, {
    this.sourceId,
    this.cause,
    this.stackTrace,
  });

  /// 是否可重试（网络类失败通常可重试，权限/协议类不可）。
  bool get isRetryable => switch (code) {
    AppErrorCode.networkTimeout ||
    AppErrorCode.networkError ||
    AppErrorCode.httpError ||
    AppErrorCode.pluginCrashed ||
    AppErrorCode.noSourceAvailable => true,
    _ => false,
  };

  @override
  String toString() =>
      'AppError($code, $message${sourceId != null ? ', source=$sourceId' : ''})';
}

/// 播放状态标准枚举：所有播放引擎实现必须把自身状态映射到这套枚举。
enum PlaybackState { idle, loading, playing, paused, stopped, completed, error }

/// 标准进度事件。
class ProgressEvent {
  final Duration position;
  final Duration duration;
  final double buffered;

  const ProgressEvent({
    required this.position,
    required this.duration,
    this.buffered = 0.0,
  });
}
