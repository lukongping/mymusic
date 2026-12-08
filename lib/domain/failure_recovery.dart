import '../contracts/errors.dart';
import '../contracts/music_source.dart';
import '../core/track.dart';
import 'event_bus.dart';
import 'plugin_manager.dart';

/// 解析结果：成功的播放地址 + 使用的源。
class ResolvedPlayable {
  final String url;
  final Map<String, String> headers;
  final String sourceId;
  final TrackQuality quality;

  const ResolvedPlayable({
    required this.url,
    required this.headers,
    required this.sourceId,
    this.quality = TrackQuality.unknown,
  });
}

/// 失败恢复：按健康分排序依次尝试音源，取流失败自动切换下一个。
///
/// 完整降级链（Wave 1）：
///   备选音质（high→medium→low）× 音源（自身优先→健康分排序），
///   每个候选带超时与一次重试；已过期地址跳过；全部失败返回 null。
/// 引擎降级由 reportPlaybackFailure 记事件，PlaybackService 决定切引擎重试。
class FailureRecovery {
  final PluginManager pluginManager;
  final EventBus eventBus;

  /// 单个音源单次取流的超时。防止脚本/网络卡死导致永久 loading。
  final Duration perAttemptTimeout;
  /// 单个候选（音源×音质）失败后的重试次数。网络抖动恢复用。
  final int retriesPerCandidate;

  /// 用户首选音质覆盖：由 AppContainer 注入，返回从高到低的完整降级链。
  /// null 时沿用各音源自身声明的 supportedQualities。
  List<TrackQuality> Function()? qualityOrderProvider;

  FailureRecovery({
    required this.pluginManager,
    required this.eventBus,
    this.perAttemptTimeout = const Duration(seconds: 12),
    this.retriesPerCandidate = 1,
    this.qualityOrderProvider,
  });

  /// 为曲目解析播放地址。
  ///
  /// [qualities] 可覆盖音质降级顺序；null 时取各音源自身声明的 supportedQualities。
  /// [shouldCancel] 取消令牌：返回 true 时立刻中止（切歌/暂停场景）。
  Future<ResolvedPlayable?> resolvePlayable(
    Track track, {
    List<TrackQuality>? qualities,
    bool Function()? shouldCancel,
  }) async {
    if (track.origin == TrackOrigin.local && track.playableUrl != null) {
      return ResolvedPlayable(
        url: track.playableUrl!,
        headers: const {},
        sourceId: 'local',
      );
    }

    final candidates = pluginManager.rankedSources(capability: 'playUrl');
    // 在线曲目优先尝试声明了自身平台的源，避免无关脚本先被调用并返回错配 URL。
    final preferred = track.sourceId?.trim().toLowerCase();
    if (preferred != null && preferred.isNotEmpty && candidates.length > 1) {
      final self =
          candidates
              .where((e) => e.source.declaresPlatform(preferred))
              .toList();
      if (self.isNotEmpty) {
        final rest =
            candidates
                .where((e) => !e.source.declaresPlatform(preferred))
                .toList();
        candidates
          ..clear()
          ..addAll([...self, ...rest]);
      }
    }

    AppError? lastError;
    for (final entry in candidates) {
      if (shouldCancel?.call() ?? false) return null;
      final qualityOrder = switch (qualityOrderProvider) {
        final provider? => provider(),
        null => qualities ?? entry.source.supportedQualities,
      };
      // 音质列表为空是契约异常，至少尝试一次默认取流。
      final effectiveQualities =
          qualityOrder.isEmpty ? const [TrackQuality.high] : qualityOrder;

      for (final quality in effectiveQualities) {
        if (shouldCancel?.call() ?? false) return null;
        for (var attempt = 0; attempt <= retriesPerCandidate; attempt++) {
          if (shouldCancel?.call() ?? false) return null;
          try {
            final result = await _resolveOnce(entry.source, track, quality);
            // await 期间用户可能已切歌/暂停：此时丢弃结果，避免回调泄漏。
            if (shouldCancel?.call() ?? false) return null;
            if (result == null) {
              entry.recordFailure();
              lastError = AppError(
                AppErrorCode.noSourceAvailable,
                '音源 ${entry.id} 未提供「${track.title}」的播放地址',
                sourceId: entry.id,
              );
              break; // 该音质无结果，换下一个音质
            }
            if (result.isExpired) {
              entry.recordFailure();
              lastError = AppError(
                AppErrorCode.networkError,
                '音源 ${entry.id} 返回的播放地址已过期',
                sourceId: entry.id,
              );
              break; // 地址过期，换音质重新解析
            }
            if (result.url.isEmpty) {
              entry.recordFailure();
              break;
            }
            entry.recordSuccess();
            return ResolvedPlayable(
              url: result.url,
              headers: result.headers,
              sourceId: entry.id,
              quality: quality,
            );
          } catch (e) {
            entry.recordFailure();
            final error = e is AppError
                ? e
                : AppError(
                    AppErrorCode.networkError,
                    '音源 ${entry.id} 取流失败: $e',
                    sourceId: entry.id,
                  );
            lastError = error;
            eventBus.emit(
              SourceFailedEvent(sourceId: entry.id, error: error),
            );
            // 仅可重试类错误才重试；权限/协议类直接换下一个候选。
            if (!error.isRetryable) break;
          }
        }
      }
    }
    if (lastError != null) {
      eventBus.emit(
        SourceFailedEvent(sourceId: 'all', error: lastError),
      );
    }
    return null;
  }

  /// 单次取流（带超时），把超时归一为 networkTimeout 错误。
  Future<PlayableResult?> _resolveOnce(
    MusicSource source,
    Track track,
    TrackQuality quality,
  ) async {
    final future = quality == TrackQuality.high
        ? source.getPlayUrl(track)
        : source.getPlayUrlWithQuality(track, quality);
    return future.timeout(
      perAttemptTimeout,
      onTimeout: () => throw AppError(
        AppErrorCode.networkTimeout,
        '取流超时（${perAttemptTimeout.inSeconds}s）',
      ),
    );
  }

  /// 播放引擎报告失败：记录事件。PlaybackService 依据 isRetryable 决定重试策略。
  void reportPlaybackFailure(String engineId, AppError error) {
    eventBus.emit(PlaybackFailedEvent(engineId: engineId, error: error));
  }
}
