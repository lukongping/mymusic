import 'dart:async';

import '../contracts/music_source.dart';
import '../core/lyric.dart';
import '../core/track.dart';
import '../domain/lyric_matcher.dart';
import '../domain/plugin_manager.dart';

/// 歌词服务：来源优先级 本地同名文件 -> 内嵌标签 -> 插件 -> 缓存。
/// 此处实现插件 + 缓存两级，本地文件由 LocalLibraryService 注入。
class LyricService {
  final PluginManager pluginManager;
  final Map<String, Lyric> _cache = {};
  final Map<String, String> _rawCache = {};

  LyricService({required this.pluginManager});

  /// 从插件获取歌词（按健康分排序尝试），命中后缓存。
  Future<Lyric?> fetchFromPlugins(Track track) async {
    final cacheKey = '${track.sourceId}:${track.rawId ?? track.id}';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    final sources = pluginManager.rankedSources(capability: 'lyric');
    for (final entry in sources) {
      try {
        final result = await entry.source.getLyric(track);
        final lyric = LyricMatcher.fromResult(result);
        if (lyric != null && !lyric.isEmpty) {
          _cache[cacheKey] = lyric;
          entry.recordSuccess();
          return lyric;
        }
        entry.recordFailure();
      } catch (_) {
        entry.recordFailure();
      }
    }
    return null;
  }

  /// 手动搜索歌词候选：从具备 search 能力的音源按关键词找曲目，
  /// 用 bestMatch 按与 [target] 的相似度排序，去重后返回。
  Future<List<Track>> searchCandidates(Track target, String keyword) async {
    if (keyword.trim().isEmpty) return const [];
    final sources = pluginManager.rankedSources(capability: 'search');
    final all = <Track>[];
    for (final entry in sources) {
      try {
        final tracks = await entry.source.search(
          SearchQuery(keyword: keyword.trim()),
        );
        all.addAll(tracks);
      } catch (_) {
        // 单源搜索失败不影响其它源。
      }
    }
    // 去重（按 id），再按与目标曲目的匹配度排序（bestMatch 的 isMatch/相似度）。
    final seen = <String>{};
    final unique = all.where((t) => seen.add(t.id)).toList();
    final matched = LyricMatcher.bestMatch(target, unique);
    unique.sort((a, b) {
      final aMatch = LyricMatcher.isMatch(target, a) ? 1 : 0;
      final bMatch = LyricMatcher.isMatch(target, b) ? 1 : 0;
      if (aMatch != bMatch) return bMatch - aMatch;
      if (a.id == matched?.id) return -1;
      if (b.id == matched?.id) return 1;
      return 0;
    });
    return unique.take(30).toList();
  }

  /// 指定音源取歌词（用于手动切换歌词源）。命中后缓存。
  Future<Lyric?> fetchFromSource(String sourceId, Track track) async {
    final entry = pluginManager.get(sourceId);
    if (entry == null) return null;
    try {
      final result = await entry.source.getLyric(track);
      final lyric = LyricMatcher.fromResult(result);
      if (lyric != null && !lyric.isEmpty) {
        final cacheKey = '${track.sourceId}:${track.rawId ?? track.id}';
        _cache[cacheKey] = lyric;
        entry.recordSuccess();
        return lyric;
      }
      entry.recordFailure();
    } catch (_) {
      entry.recordFailure();
    }
    return null;
  }

  /// 当前具备歌词能力的音源列表（供手动切换源选择）。
  List<String> lyricSourceIds() =>
      pluginManager.rankedSources(capability: 'lyric').map((e) => e.id).toList();

  /// 解析本地歌词文件原文（同名 .lrc / .qrc）。
  Lyric? parseLocal(String raw) {
    if (raw.trim().isEmpty) return null;
    return LyricMatcher.parse(raw);
  }

  /// 直接解析插件返回的歌词结果。
  Lyric? fromResult(LyricResult? result) => LyricMatcher.fromResult(result);

  void cache(String key, Lyric lyric) => _cache[key] = lyric;
  void cacheRaw(String key, String raw) => _rawCache[key] = raw;
  String? getRaw(String key) => _rawCache[key];

  void clearCache() {
    _cache.clear();
    _rawCache.clear();
  }
}
