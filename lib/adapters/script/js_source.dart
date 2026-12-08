import 'package:http/http.dart' as http;

import '../../contracts/music_source.dart';
import '../../core/track.dart';
import 'js_runtime.dart';
import 'script_header.dart';

/// 基于 QuickJS 的脚本音源适配器。
///
/// 支持两种脚本约定：
///  - MusicFree 风格：module.exports = { platform, search, getMediaSource, getLyric }
///  - 通用风格：module.exports = { search, getPlayUrl, getLyric }
/// 输出统一归一化为 Track / PlayableResult / LyricResult，脏数据不越界。
class JsMusicSource extends MusicSource {
  final String id;
  final String displayName;
  final String kind; // 'mf' | 'lx'
  final String scriptSource;
  JsRuntime? _runtime;
  bool _initialized = false;

  static const Map<String, String> _platformAliases = {
    'wy': 'wy',
    'netease': 'wy',
    'wangyi': 'wy',
    'wangyiyun': 'wy',
    '163': 'wy',
    'tx': 'tx',
    'qq': 'tx',
    'qqmusic': 'tx',
    'kw': 'kw',
    'kuwo': 'kw',
    'kg': 'kg',
    'kugou': 'kg',
    'mg': 'mg',
    'migu': 'mg',
    'bilibili': 'bilibili',
    'bili': 'bilibili',
    'joox': 'joox',
    'qishui': 'qishui',
  };

  String? _lxPlatformAlias(String key) => _platformAliases[key.toLowerCase()];

  /// 仅在 onInitialize() 成功后访问；初始化失败的路径不会走到这里。
  JsRuntime get _rt {
    final rt = _runtime;
    if (rt == null) {
      throw StateError('音源 $id 未初始化或初始化失败');
    }
    return rt;
  }

  JsMusicSource({
    required this.id,
    required this.displayName,
    required this.kind,
    required this.scriptSource,
    this._httpClient,
  });

  final http.Client? _httpClient;

  @override
  PluginMeta get meta {
    // 真实元信息来自脚本头部 @name/@version/@author/@description。
    // 之前硬编码 v1.0.0 会让所有音源显示同一个假版本（对齐 Any Listen 必须修）。
    final header = ScriptHeaderInfo.parse(scriptSource);
    return PluginMeta(
      id: id,
      name: header.name.isNotEmpty ? header.name : displayName,
      version: header.version.isNotEmpty ? header.version : '1.0.0',
      author: header.author,
      description: header.description,
      protocolVersion: '1.0.0',
      // LX 自定义音源协议只提供 musicUrl / lyric / pic，没有关键词搜索。
      capabilities: kind == 'lx'
          ? const {'playUrl', 'lyric'}
          : const {'search', 'playUrl', 'lyric'},
    );
  }

  @override
  String? validate() {
    if (scriptSource.trim().isEmpty) return '脚本内容为空';
    return null;
  }

  @override
  Future<void> onInitialize() async {
    // 已初始化或上次初始化失败（坏脚本重试无意义）时不重复创建 runtime。
    if (_initialized || _initFailed) return;
    final runtime = JsRuntime(sourceId: id, httpClient: _httpClient);
    try {
      await runtime.load(scriptSource, kind: kind);
    } catch (_) {
      _initFailed = true; // 加载失败：runtime 内部已释放，禁止重试造成重复泄漏
      rethrow;
    }
    _runtime = runtime;
    _initialized = true;
  }

  bool _initFailed = false;

  @override
  Future<void> onDispose() async {
    _runtime?.dispose();
    _runtime = null;
    _initialized = false;
  }

  @override
  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    // LX 协议（on(EVENT_NAMES.request)）不含关键词搜索能力，返回空由上层聚合跳过。
    if (kind == 'lx') return const [];
    if (!_initialized) await onInitialize();
    final typeName = switch (query.type) {
      SearchType.song => 'song',
      SearchType.album => 'album',
      SearchType.artist => 'artist',
      SearchType.playlist => 'playlist',
    };
    final result = await _rt.call('search', [
      {'keyword': query.keyword, 'page': query.page, 'type': typeName},
    ]);
    if (shouldCancel?.call() ?? false) return const [];

    final list = _asList(result);
    final tracks = <Track>[];
    for (final item in list) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final track = _normalizeTrack(map);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  Track? _normalizeTrack(Map<String, dynamic> map) {
    final rawId = firstValue(map, ['id', 'songId', 'musicId', 'mid', 'hash']);
    if (rawId == null || rawId.toString().isEmpty) return null;
    final title =
        firstValue(map, ['title', 'name', 'songName'])?.toString() ?? '';
    if (title.isEmpty) return null;
    final artist =
        firstValue(map, [
          'artist',
          'author',
          'artists',
          'singer',
        ])?.toString() ??
        '';
    final album = firstValue(map, ['album', 'albumName'])?.toString();
    final durationMs = _durationMs(map);
    final artwork = firstValue(map, [
      'artwork',
      'cover',
      'pic',
      'albumPic',
    ])?.toString();
    final qualityRaw = firstValue(map, ['quality', 'level'])?.toString();

    return Track.online(
      sourceId: id,
      rawId: rawId.toString(),
      title: title,
      artist: artist,
      album: album,
      duration: Duration(milliseconds: durationMs),
      artworkUrl: artwork,
      quality: _parseQuality(qualityRaw),
    );
  }

  @override
  bool declaresPlatform(String platform) {
    if (!_initialized || _runtime == null) return false;
    if (kind != 'lx') return true; // MF 脚本通常多平台通用，不主动排除
    final p = platform.trim().toLowerCase();
    final declared = _runtime!.lxInited?['sources'];
    if (declared is Map) {
      for (final key in declared.keys) {
        final k = key.toString().toLowerCase();
        if (k == p || _lxPlatformAlias(k) == p) return true;
      }
    }
    return false;
  }

  /// LX 脚本的 source 是平台标识，不是插件 id。
  /// 落雪自定义源使用 wy/tx/kw/kg/mg 短标识，脚本 inited.sources 里声明的 key
  /// 才是它真正接受的 source；内置搜索输出的 Track.sourceId 即短标识。
  String? _lxPlatform(Track track) {
    final candidate = track.sourceId?.trim().toLowerCase();
    if (candidate == null || candidate.isEmpty) return null;

    const aliases = _platformAliases;
    final canonical = aliases[candidate] ?? candidate;
    if (!aliases.containsValue(canonical)) return null;

    // 优先使用脚本 send(inited) 声明的 key，兼容少数脚本用 long key。
    final declaredSources = _rt.lxInited?['sources'];
    if (declaredSources is Map) {
      for (final key in declaredSources.keys) {
        final declared = key.toString().toLowerCase();
        if (declared == candidate ||
            declared == canonical ||
            aliases[declared] == canonical) {
          return key.toString();
        }
      }
    }
    return canonical;
  }

  /// LX/MF 脚本自上而下的音质降级顺序。主音质失败时 FailureRecovery 会依次尝试。
  @override
  List<TrackQuality> get supportedQualities => const [
    TrackQuality.high,
    TrackQuality.medium,
    TrackQuality.low,
  ];

  @override
  Future<PlayableResult?> getPlayUrl(Track track) =>
      _getPlayUrlWithQuality(track, TrackQuality.high);

  @override
  Future<PlayableResult?> getPlayUrlWithQuality(
    Track track,
    TrackQuality quality,
  ) => _getPlayUrlWithQuality(track, quality);

  /// 把 TrackQuality 映射成 LX/MF 脚本约定的音质字符串。
  ///
  /// 落雪/MusicFree 生态的脚本普遍用 128k/192k/320k/flac 等码率字符串作为
  /// `info.type`。之前传 high/medium/low 会导致两类问题：
  ///  1. 严格校验的脚本直接抛「不支持的音质: low/medium」；
  ///  2. 带 mapQuality 回退的脚本把 high 回退到最高音质（hires/master），
  ///     普通歌曲没有该音质，三层降级实际全部解析到同一个失败地址。
  /// 改为码率字符串后，降级链 320k→128k 才是真正不同的候选。
  ///
  /// 注意：192k 不是生态通用值（HYW 等脚本只声明 128k/320k/flac），
  /// 因此中/低两档都用 128k 兜底，避免降级链中间那档必然失败。
  static String qualityTypeFor(TrackQuality q) => switch (q) {
    TrackQuality.lossless => 'flac',
    TrackQuality.high => '320k',
    TrackQuality.medium => '128k',
    TrackQuality.low => '128k',
    TrackQuality.unknown => '128k',
  };

  /// @deprecated 使用 [qualityTypeFor]。
  static String _qualityType(TrackQuality q) => qualityTypeFor(q);

  Future<PlayableResult?> _getPlayUrlWithQuality(
    Track track,
    TrackQuality quality,
  ) async {
    if (!_initialized) await onInitialize();
    final type = _qualityType(quality);
    final Object? result;
    if (kind == 'lx') {
      final platform = _lxPlatform(track);
      if (platform == null) return null;
      // LX: on(request) handler 收到 {action:'musicUrl', source, info}
      result = await _rt.callLx('musicUrl', {
        'source': platform,
        'info': {
          'id': track.rawId ?? track.id,
          'musicInfo': _trackToJs(track),
          'type': type,
        },
      });
    } else {
      result = await _rt.call('getMediaSource', [
        _trackToJs(track),
        type,
      ]);
    }
    if (result == null) return null;
    // LX/MF 上游普遍以 User-Agent 做来源校验（缺失或浏览器 UA 返回 418/403）。
    // 脚本探测阶段用 lx.request 已注入默认 UA，这里再给播放引擎补同一 UA，
    // 否则脚本返回纯字符串 URL 时播放器裸奔请求仍被拦截。
    const defaultHeaders = {'User-Agent': 'lx-music-windows/2.12.6'};
    if (result is String) {
      return PlayableResult(url: result, headers: defaultHeaders);
    }
    if (result is Map) {
      final map = Map<String, dynamic>.from(result);
      final url = firstValue(map, ['url', 'source', 'link'])?.toString();
      if (url == null || url.isEmpty) return null;
      final headers = _stringMap(firstValue(map, ['headers', 'header']));
      final merged = <String, String>{...defaultHeaders, ...headers};
      return PlayableResult(url: url, headers: merged);
    }
    return null;
  }

  @override
  Future<LyricResult?> getLyric(Track track) async {
    if (!_initialized) await onInitialize();
    final Object? result;
    if (kind == 'lx') {
      final platform = _lxPlatform(track);
      if (platform == null) return null;
      result = await _rt.callLx('lyric', {
        'source': platform,
        'info': {'id': track.rawId ?? track.id, 'musicInfo': _trackToJs(track)},
      });
    } else {
      result = await _rt.call('getLyric', [_trackToJs(track)]);
    }
    if (result == null) return null;
    if (result is String) return LyricResult(lrc: result);
    if (result is Map) {
      final map = Map<String, dynamic>.from(result);
      return LyricResult(
        lrc: firstValue(map, ['lrc', 'lyric'])?.toString(),
        qrc: firstValue(map, ['qrc'])?.toString(),
        translation: firstValue(map, [
          'translation',
          'translate',
          'tlyric',
        ])?.toString(),
      );
    }
    return null;
  }

  /// LX 脚本从 musicInfo 中按平台取不同字段：
  /// 网易云/酷我用 id，QQ 用 songmid/strMediaMid，酷狗用 hash，咪咕用 copyrightId。
  /// 内置搜索只保存一个 rawId，这里展开成全部平台字段，交给脚本自行挑选。
  Map<String, dynamic> _trackToJs(Track track) {
    final rawId = track.rawId ?? track.id;
    return {
      'id': rawId,
      'rawId': rawId,
      'songId': rawId,
      'musicId': rawId,
      'songmid': rawId,
      'strMediaMid': rawId,
      'mid': rawId,
      'hash': rawId,
      'copyrightId': rawId,
      'title': track.title,
      'name': track.title,
      'songName': track.title,
      'artist': track.artist,
      'singer': track.artist,
      'album': track.album,
      'albumName': track.album,
      'duration': track.duration.inMilliseconds,
      'cover': track.artworkUrl,
      'pic': track.artworkUrl,
      'source': track.sourceId,
      'platform': track.sourceId,
      'quality': track.quality.name,
    };
  }

  static Object? firstValue(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      if (map.containsKey(key) && map[key] != null) return map[key];
    }
    return null;
  }

  static List _asList(Object? value) {
    if (value is List) return value;
    if (value is Map) {
      // 常见包装：{ songs: [...] } / { data: [...] } / { list: [...] }
      for (final key in ['songs', 'data', 'list', 'tracks', 'result']) {
        final v = value[key];
        if (v is List) return v;
        if (v is Map) {
          final nested = _asList(v);
          if (nested.isNotEmpty) return nested;
        }
      }
    }
    return const [];
  }

  static int _durationMs(Map<String, dynamic> map) {
    final v = firstValue(map, ['duration', 'durationMs', 'length', 'time']);
    if (v is num) {
      // 小于 10000 视为秒
      return v < 10000 ? (v * 1000).toInt() : v.toInt();
    }
    return 0;
  }

  static Map<String, String> _stringMap(Object? value) {
    if (value is! Map) return const {};
    return {
      for (final entry in value.entries)
        entry.key.toString(): entry.value.toString(),
    };
  }

  static TrackQuality _parseQuality(String? raw) {
    if (raw == null) return TrackQuality.unknown;
    final lower = raw.toLowerCase();
    if (lower.contains('lossless') ||
        lower.contains('flac') ||
        lower.contains('sq')) {
      return TrackQuality.lossless;
    }
    if (lower.contains('high') ||
        lower.contains('hq') ||
        lower.contains('320')) {
      return TrackQuality.high;
    }
    if (lower.contains('medium') || lower.contains('128')) {
      return TrackQuality.medium;
    }
    if (lower.contains('low')) return TrackQuality.low;
    return TrackQuality.unknown;
  }
}
