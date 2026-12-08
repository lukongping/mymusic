import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/track.dart';

/// 在线歌单摘要（分类页展示用）。
class OnlinePlaylist {
  final String id;
  final String name;
  final String coverUrl;
  final String category;
  final int playCount;
  final String description;

  const OnlinePlaylist({
    required this.id,
    required this.name,
    required this.coverUrl,
    required this.category,
    required this.playCount,
    required this.description,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'coverUrl': coverUrl,
    'category': category,
    'playCount': playCount,
    'description': description,
  };

  factory OnlinePlaylist.fromJson(Map<String, dynamic> json) => OnlinePlaylist(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '未命名歌单',
    coverUrl: json['coverUrl']?.toString() ?? '',
    category: json['category']?.toString() ?? '',
    playCount: json['playCount'] is num ? (json['playCount'] as num).toInt() : 0,
    description: json['description']?.toString() ?? '',
  );
}

/// 官方榜单：固定歌单 ID，均为实测返回真实曲目的接口。
/// 榜单列表不需要额外接口，避免 /api/top/list 返回空响应的问题。
class MusicRanking {
  final String id;
  final String name;
  final String description;
  final int color;

  const MusicRanking({
    required this.id,
    required this.name,
    required this.description,
    required this.color,
  });
}

/// 歌单数据缓存：网络失败时兜底，不让整个功能因为单次接口升级而失效。
abstract class PlaylistCache {
  Future<Map<String, dynamic>?> read(String key);
  Future<void> write(String key, Map<String, dynamic> payload);
}

/// 测试用内存缓存。
class MemoryPlaylistCache implements PlaylistCache {
  final Map<String, Map<String, dynamic>> _data = {};

  @override
  Future<Map<String, dynamic>?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, Map<String, dynamic> payload) async =>
      _data[key] = payload;
}

/// 生产缓存：应用数据目录下的单个 JSON 文件，损坏时静默忽略。
class FilePlaylistCache implements PlaylistCache {
  static const _fileName = 'online_playlists.json';
  static const _maxEntries = 40;

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File(
      '${dir.path}${Platform.pathSeparator}mymusic_data'
      '${Platform.pathSeparator}$_fileName',
    );
  }

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    try {
      final file = await _file();
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final value = decoded[key];
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, Map<String, dynamic> payload) async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      final all = <String, dynamic>{};
      if (file.existsSync()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            all[entry.key.toString()] = entry.value;
          }
        }
      }
      all[key] = payload;
      // 防止长期积累导致文件无限增大。
      while (all.length > _maxEntries) {
        all.remove(all.keys.first);
      }
      await file.writeAsString(jsonEncode(all));
    } catch (_) {
      // 缓存写入失败不能影响正常显示。
    }
  }
}

/// 分类歌单与排行榜服务。
///
/// 健壮性策略：
///  1. 主域名 music.163.com → 备用域名 api.music.163.com（两处均为实测可用的公开接口）；
///  2. 两处都失败时读取磁盘缓存，并在 UI 明确标注"缓存数据 + 最后一次成功时间"；
///  3. 缓存也没有才抛错，绝不返回假数据。
/// 曲目只是元数据，播放仍需用户已启用的 LX / MusicFree 音源。
class OnlinePlaylistService {
  static const _hosts = ['music.163.com', 'api.music.163.com'];
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MyMusic/0.2.0';

  /// 官方分类名。这里只列常用且接口返回稳定的分类。
  static const categories = [
    '华语',
    '流行',
    '摇滚',
    '民谣',
    '电子',
    '轻音乐',
    '古典',
    'ACG',
  ];

  /// 榜单：id 为网易云官方榜单歌单 ID，color 用于卡片渐变（0xAARRGGBB）。
  static const rankings = [
    MusicRanking(
      id: '19723756',
      name: '飙升榜',
      description: '当日上升最快的歌曲',
      color: 0xFFF0505B,
    ),
    MusicRanking(
      id: '3779629',
      name: '新歌榜',
      description: '最新上架的热门单曲',
      color: 0xFF3B82F6,
    ),
    MusicRanking(
      id: '3778678',
      name: '热歌榜',
      description: '全站播放量最高的歌曲',
      color: 0xFFEC4899,
    ),
    MusicRanking(
      id: '2884035',
      name: '原创榜',
      description: '原创音乐作品排行',
      color: 0xFF8B5CF6,
    ),
    MusicRanking(
      id: '2250011882',
      name: '抖音榜',
      description: '短视频平台热门音乐',
      color: 0xFF14B8A6,
    ),
    MusicRanking(
      id: '71384707',
      name: '古典榜',
      description: '古典音乐精选排行',
      color: 0xFFF59E0B,
    ),
    MusicRanking(
      id: '4395559',
      name: '华语金曲榜',
      description: '经典华语歌曲排行',
      color: 0xFF6366F1,
    ),
  ];

  final http.Client _client;
  final PlaylistCache _cache;

  /// 本次结果来自网络还是缓存；UI 必须展示，避免把旧数据当实时数据。
  bool lastFromCache = false;
  DateTime? lastCachedAt;
  String? lastWarning;

  OnlinePlaylistService({
    http.Client? client,
    PlaylistCache? cache,
  })  : _client = client ?? http.Client(),
        _cache = cache ?? MemoryPlaylistCache();

  Map<String, String> get _headers => const {
    'User-Agent': _ua,
    'Referer': 'https://music.163.com/',
  };

  Future<List<OnlinePlaylist>> fetchCategory(
    String category, {
    int limit = 12,
    int offset = 0,
  }) async {
    final rows = await _fetchRows(
      path: '/api/playlist/list',
      query: {'cat': category, 'limit': '$limit', 'offset': '$offset'},
      cacheKey: 'category:$category:$offset:$limit',
      rowsOf: (decoded) => decoded['playlists'],
      normalize: (row) => OnlinePlaylist(
        id: row['id']?.toString() ?? '',
        name: row['name']?.toString() ?? '未命名歌单',
        coverUrl: _normalizedCover(row['coverImgUrl']?.toString()) ?? '',
        category: category,
        playCount: row['playCount'] is num
            ? (row['playCount'] as num).toInt()
            : 0,
        description: row['description']?.toString() ?? '',
      ).toJson(),
    );
    return rows
        .whereType<Map>()
        .map((row) => OnlinePlaylist.fromJson(Map<String, dynamic>.from(row)))
        .where((p) => p.id.isNotEmpty)
        .toList();
  }

  /// 拉取歌单详情里的曲目。限制 [maxTracks] 防止超大歌单卡 UI。
  Future<List<Track>> fetchTracks(
    String playlistId, {
    int maxTracks = 100,
  }) async {
    final rows = await _fetchRows(
      path: '/api/playlist/detail',
      query: {'id': playlistId},
      cacheKey: 'tracks:$playlistId',
      rowsOf: (decoded) {
        final result = decoded['result'];
        return result is Map ? result['tracks'] : null;
      },
    );
    final output = <Track>[];
    for (final row in rows.take(maxTracks)) {
      if (row is! Map) continue;
      final map = Map<String, dynamic>.from(row);
      final rawId = map['id']?.toString();
      final title = map['name']?.toString();
      if (rawId == null || rawId.isEmpty || title == null || title.isEmpty) {
        continue;
      }
      output.add(
        Track.online(
          sourceId: 'wy',
          rawId: rawId,
          title: title,
          artist: _names(map['artists']),
          album: map['album'] is Map ? map['album']['name']?.toString() : null,
          duration: map['duration'] is num
              ? Duration(milliseconds: (map['duration'] as num).toInt())
              : Duration.zero,
          artworkUrl: map['album'] is Map
              ? _normalizedCover(map['album']['picUrl']?.toString())
              : null,
        ),
      );
    }
    return output;
  }

  /// 主域名 → 备用域名 → 缓存。每一步都只使用真实接口数据。
  Future<List<dynamic>> _fetchRows({
    required String path,
    required Map<String, String> query,
    required String cacheKey,
    required Object? Function(Map<String, dynamic> decoded) rowsOf,
    Map<String, dynamic> Function(Map<String, dynamic> row)? normalize,
  }) async {
    lastFromCache = false;
    lastCachedAt = null;
    lastWarning = null;

    Object? lastError;
    for (final host in _hosts) {
      try {
        final uri = Uri.https(host, path, query);
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          throw StateError('$host 请求失败：HTTP ${response.statusCode}');
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! Map) {
          throw const FormatException('接口返回格式异常');
        }
        final rows = rowsOf(Map<String, dynamic>.from(decoded));
        if (rows is! List || rows.isEmpty) {
          throw const FormatException('接口返回空列表');
        }
        // 缓存前先转成稳定模型 JSON：接口字段名升级时旧缓存仍可解析。
        final normalized = normalize == null
            ? rows
            : rows
                .whereType<Map>()
                .map(
                  (row) => normalize(Map<String, dynamic>.from(row)),
                )
                .toList();
        await _cache.write(cacheKey, {
          'updatedAt': DateTime.now().toIso8601String(),
          'rows': normalized,
        });
        return normalized;
      } catch (e) {
        lastError = e;
      }
    }

    final cached = await _cache.read(cacheKey);
    final rows = cached?['rows'];
    if (cached != null && rows is List && rows.isNotEmpty) {
      lastFromCache = true;
      lastCachedAt = DateTime.tryParse(cached['updatedAt']?.toString() ?? '');
      lastWarning = '在线接口暂不可用（$lastError），已显示缓存的上次成功数据';
      return rows;
    }
    throw StateError('歌单接口全部失败：$lastError');
  }

  static String _names(Object? value) {
    if (value is! List) return '';
    return value
        .whereType<Map>()
        .map((m) => m['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .join(' / ');
  }

  static String? _normalizedCover(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('//')) return 'https:$url';
    // 网易云封面 URL 常带 imageView 参数，保留即可，不影响加载。
    return url;
  }

  void dispose() => _client.close();
}
