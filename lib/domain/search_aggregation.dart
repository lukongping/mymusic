import 'dart:async';

import '../contracts/errors.dart';
import '../contracts/music_source.dart';
import '../core/track.dart';
import 'event_bus.dart';
import 'plugin_manager.dart';

/// 搜索聚合结果：含曲目、各源耗时、失败源列表。
class AggregatedResult {
  final List<Track> tracks;
  final Map<String, int> sourceDurationsMs;
  final List<String> failedSources;

  /// 参与本次搜索的“支持关键词搜索”的音源数量。
  /// 0 表示用户只导入了 LX 等不支持搜索的协议，需要给出明确引导。
  final int availableSources;

  const AggregatedResult({
    required this.tracks,
    this.sourceDurationsMs = const {},
    this.failedSources = const [],
    this.availableSources = 0,
  });
}

/// 搜索聚合：并发调用各音源，归一化 -> 去重 -> 优先级排序 -> 失败降级。
/// 取消机制：requestId + shouldCancel 回调，过期请求直接丢弃结果。
class SearchAggregation {
  final PluginManager pluginManager;
  final EventBus eventBus;

  int _requestCounter = 0;

  SearchAggregation({required this.pluginManager, required this.eventBus});

  /// 发起聚合搜索。返回 null 表示请求已被更新请求取消。
  Future<AggregatedResult?> search(SearchQuery query) async {
    final requestId = 'search-${++_requestCounter}';
    var cancelled = false;
    void shouldCancelCheck() {
      if (requestId != 'search-$_requestCounter') cancelled = true;
    }

    final sources = pluginManager.rankedSources(capability: 'search');
    final results = <String, List<Track>>{};
    final durations = <String, int>{};
    final failed = <String>[];

    await Future.wait(
      sources.map((entry) async {
        final source = entry.source;
        final sw = Stopwatch()..start();
        try {
          final tracks = await source.search(
            query,
            shouldCancel: () {
              shouldCancelCheck();
              return cancelled;
            },
          );
          sw.stop();
          durations[entry.id] = sw.elapsedMilliseconds;
          if (cancelled) return;
          results[entry.id] = tracks;
          entry.recordSuccess();
        } catch (e) {
          sw.stop();
          durations[entry.id] = sw.elapsedMilliseconds;
          entry.recordFailure();
          failed.add(entry.id);
          final error = e is AppError
              ? e
              : AppError(
                  AppErrorCode.pluginCrashed,
                  '音源 ${entry.id} 搜索异常: $e',
                  sourceId: entry.id,
                );
          eventBus.emit(SourceFailedEvent(sourceId: entry.id, error: error));
        }
      }),
    );

    if (cancelled) {
      eventBus.emit(SearchCompletedEvent(requestId: requestId, resultCount: 0));
      return null;
    }

    // 按源优先级合并（rankedSources 已按优先级+健康分排序）
    final merged = <Track>[];
    for (final entry in sources) {
      final tracks = results[entry.id];
      if (tracks != null) merged.addAll(tracks);
    }

    final deduped = deduplicate(merged);
    eventBus.emit(
      SearchCompletedEvent(requestId: requestId, resultCount: deduped.length),
    );
    return AggregatedResult(
      tracks: deduped,
      sourceDurationsMs: durations,
      failedSources: failed,
      availableSources: sources.length,
    );
  }

  /// 去重：指纹相同（标题+艺人+时长秒）只保留第一条（优先级最高的源）。
  /// 时长容差 1 秒：指纹以四舍五入到秒计算已覆盖大部分场景。
  List<Track> deduplicate(List<Track> tracks) {
    final seen = <String>{};
    final result = <Track>[];
    for (final track in tracks) {
      final key = track.fingerprint;
      if (seen.add(key)) result.add(track);
    }
    return result;
  }

  /// 取消当前所有搜索。
  void cancelAll() => _requestCounter++;
}
