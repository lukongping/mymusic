import '../contracts/music_source.dart';
import '../core/track.dart';
import '../domain/failure_recovery.dart';
import '../domain/plugin_manager.dart';

/// 音源服务：封装单个音源的搜索/取流/歌词调用，统一健康分记录。
class MusicSourceService {
  final PluginManager pluginManager;
  final FailureRecovery failureRecovery;

  MusicSourceService({
    required this.pluginManager,
    required this.failureRecovery,
  });

  Future<List<Track>> search(
    String sourceId,
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    final entry = pluginManager.get(sourceId);
    if (entry == null || !entry.enabled) return [];
    try {
      final result = await entry.source.search(
        query,
        shouldCancel: shouldCancel,
      );
      entry.recordSuccess();
      return result;
    } catch (_) {
      entry.recordFailure();
      rethrow;
    }
  }

  /// 解析播放地址（带失效切换）。
  Future<ResolvedPlayable?> resolvePlayUrl(Track track) =>
      failureRecovery.resolvePlayable(track);

  Future<LyricResult?> getLyric(String sourceId, Track track) async {
    final entry = pluginManager.get(sourceId);
    if (entry == null || !entry.enabled) return null;
    if (!entry.source.meta.supports('lyric')) return null;
    try {
      final result = await entry.source.getLyric(track);
      entry.recordSuccess();
      return result;
    } catch (_) {
      entry.recordFailure();
      return null;
    }
  }
}
