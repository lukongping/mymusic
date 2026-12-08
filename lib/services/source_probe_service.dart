import '../contracts/music_source.dart';
import '../core/track.dart';
import '../domain/plugin_manager.dart';

/// 单个音源的自检结果。
class SourceProbeResult {
  final String sourceId;
  final String sourceName;
  final bool initialized;
  final bool searchSupported;
  final int searchCount;
  final String? searchError;
  final bool playUrlSupported;
  final String? playUrl;
  final String? playUrlError;
  final Duration elapsed;
  final double healthScore;
  final bool isInCooldown;

  const SourceProbeResult({
    required this.sourceId,
    required this.sourceName,
    required this.initialized,
    required this.searchSupported,
    required this.searchCount,
    required this.playUrlSupported,
    required this.elapsed,
    required this.healthScore,
    required this.isInCooldown,
    this.searchError,
    this.playUrl,
    this.playUrlError,
  });

  bool get ok {
    if (!initialized) return false;
    if (playUrlSupported && playUrl != null && playUrl!.isNotEmpty) return true;
    if (!playUrlSupported && searchSupported && searchCount > 0) return true;
    return false;
  }

  /// 给用户看的一句话结论。
  String get summary {
    if (!initialized) return '脚本加载失败';
    final parts = <String>[];
    if (searchSupported) {
      parts.add(
        searchError != null
            ? '搜索失败：$searchError'
            : '搜索到 $searchCount 首',
      );
    } else {
      parts.add('不支持搜索（LX 协议无此能力）');
    }
    if (playUrlSupported) {
      if (playUrlError != null) {
        parts.add('取流失败：$playUrlError');
      } else if (playUrl != null && playUrl!.isNotEmpty) {
        parts.add('取流成功');
      } else {
        parts.add('取流无结果');
      }
    }
    return parts.join('；');
  }
}

/// 音源自检服务：真实调用音源的 search / getPlayUrl，输出可观察证据。
///
/// 不写健康分（探测用的固定曲目不代表真实用户行为），但会读取健康分用于展示。
class SourceProbeService {
  /// 探测用的固定曲目：网易云「后来」，e2e 已验证过该 ID 可取流。
  static final Track probeTrack = Track.online(
    sourceId: 'wy',
    rawId: '1416840490',
    title: '后来',
    artist: '刘若英',
  );

  static const Duration perStepTimeout = Duration(seconds: 15);

  final PluginManager manager;

  SourceProbeService({required this.manager});

  Future<SourceProbeResult> probe(String sourceId) async {
    final started = DateTime.now();
    final entry = manager.get(sourceId);
    if (entry == null) {
      return SourceProbeResult(
        sourceId: sourceId,
        sourceName: sourceId,
        initialized: false,
        searchSupported: false,
        searchCount: 0,
        playUrlSupported: false,
        elapsed: DateTime.now().difference(started),
        healthScore: 0,
        isInCooldown: false,
      );
    }

    final source = entry.source;
    final meta = source.meta;
    final searchSupported = meta.supports('search');
    final playUrlSupported = meta.supports('playUrl');

    var searchCount = 0;
    String? searchError;
    if (searchSupported) {
      try {
        final tracks = await source
            .search(const SearchQuery(keyword: '后来', page: 1))
            .timeout(perStepTimeout);
        searchCount = tracks.length;
      } catch (e) {
        searchError = _short(e);
      }
    }

    String? url;
    String? playUrlError;
    if (playUrlSupported) {
      try {
        final result = await source
            .getPlayUrl(probeTrack)
            .timeout(perStepTimeout);
        if (result == null || result.url.isEmpty) {
          playUrlError = '未返回播放地址';
        } else {
          url = result.url;
        }
      } catch (e) {
        playUrlError = _short(e);
      }
    }

    return SourceProbeResult(
      sourceId: sourceId,
      sourceName: meta.name,
      initialized: true,
      searchSupported: searchSupported,
      searchCount: searchCount,
      searchError: searchError,
      playUrlSupported: playUrlSupported,
      playUrl: url,
      playUrlError: playUrlError,
      elapsed: DateTime.now().difference(started),
      healthScore: entry.healthScore,
      isInCooldown: entry.isInCooldown,
    );
  }

  /// 探测全部启用且有 playUrl 能力的音源。
  Future<List<SourceProbeResult>> probeAll() async {
    final results = <SourceProbeResult>[];
    for (final entry in manager.rankedSources(capability: 'playUrl')) {
      results.add(await probe(entry.id));
    }
    return results;
  }

  static String _short(Object e) {
    final text = e.toString();
    const prefix = 'Bad state: ';
    final trimmed = text.startsWith(prefix) ? text.substring(prefix.length) : text;
    return trimmed.length > 90 ? '${trimmed.substring(0, 90)}…' : trimmed;
  }
}
