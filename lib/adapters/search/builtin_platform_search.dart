import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../contracts/music_source.dart';
import '../../core/track.dart';

/// 客户端内置的平台关键词搜索。
///
/// 落雪自定义音源协议本身只声明 musicUrl / lyric / pic；落雪客户端的
/// “能搜索”来自客户端自己的平台搜索实现。本适配器补齐同一层职责：
/// 只用公开平台接口找歌，输出 sourceId 为 wy/tx/kw/kg/mg 的 Track，
/// 交由用户导入的 LX 脚本解析播放地址。
class BuiltinPlatformSearchSource extends MusicSource {
  static const supportedPlatforms = {'wy', 'tx', 'kw', 'kg', 'mg', 'bilibili'};

  static const _labels = {
    'wy': '网易云音乐',
    'tx': 'QQ音乐',
    'kw': '酷我音乐',
    'kg': '酷狗音乐',
    'mg': '咪咕音乐',
    'bilibili': '哔哩哔哩',
  };

  /// 平台能力备注：搜索可用 ≠ 一定能取流。B站搜索返回的是视频，
  /// 只有声明了 bilibili 能力的脚本才能解析其音频流。
  static String capabilityNote(String platform) => switch (platform) {
    'wy' || 'tx' || 'kw' => '搜索稳定，LX 脚本普遍支持取流',
    'kg' => '部分网络环境无法访问 CDN',
    'mg' => '官方接口常返回空结果',
    'bilibili' => '搜索到的是视频，需支持 B站的音源才能播放',
    _ => '',
  };

  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MyMusic/0.2.0';

  final String platform;
  final http.Client _client;

  BuiltinPlatformSearchSource({required this.platform, http.Client? httpClient})
    : _client = httpClient ?? http.Client();

  @override
  PluginMeta get meta => PluginMeta(
    id: 'builtin:$platform',
    name: '内置搜索 · ${_labels[platform] ?? platform}',
    version: '1.0.0',
    author: 'MyMusic',
    protocolVersion: '1.0.0',
    capabilities: const {'search'},
    permissions: PluginPermissions(
      domains: const ['*'],
      timeout: const Duration(seconds: 15),
    ),
  );

  @override
  String? validate() =>
      supportedPlatforms.contains(platform) ? null : '不支持的平台：$platform';

  @override
  Future<void> onInitialize() async {}

  @override
  Future<void> onDispose() async {
    _client.close();
  }

  @override
  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    if (shouldCancel?.call() ?? false) return const [];
    // 专辑/艺人/歌单搜索目前没有与 LX 取流对齐的 Track 形态，统一返回空，
    // 避免把不可播放的结果展示给用户。
    if (query.type != SearchType.song) return const [];

    final uri = _buildUri(query);
    final headers = _headers;
    final http.Response response;
    if (platform == 'wy') {
      response = await _client
          .post(
            uri,
            headers: headers,
            body: {
              's': query.keyword,
              'type': '1',
              'offset': '${(query.page - 1) * 30}',
              'limit': '30',
            },
          )
          .timeout(const Duration(seconds: 15));
    } else {
      response = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
    }
    if (shouldCancel?.call() ?? false) return const [];
    if (response.statusCode != 200) {
      throw StateError('$platform 搜索失败：HTTP ${response.statusCode}');
    }

    final decoded = _decodeLooseJson(response.body);
    final rows = _rows(decoded);
    final tracks = <Track>[];
    for (final row in rows) {
      if (shouldCancel?.call() ?? false) return const [];
      if (row is! Map) continue;
      final track = _normalizeTrack(Map<String, dynamic>.from(row));
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  Uri _buildUri(SearchQuery query) {
    final keyword = query.keyword.trim();
    switch (platform) {
      case 'wy':
        return Uri.parse('https://music.163.com/api/search/get/web');
      case 'tx':
        return Uri.https('c.y.qq.com', '/soso/fcgi-bin/client_search_cp', {
          'format': 'json',
          'p': '${query.page}',
          'n': '30',
          'w': keyword,
          'aggr': '1',
          'cr': '1',
        });
      case 'kg':
        return Uri.https('mobilecdn.kugou.com', '/api/v3/search/song', {
          'format': 'json',
          'keyword': keyword,
          'page': '${query.page}',
          'pagesize': '30',
          'showtype': '1',
        });
      case 'kw':
        return Uri.https('search.kuwo.cn', '/r.s', {
          'all': keyword,
          'ft': 'music',
          'itemset': 'web_2013',
          'client': 'kt',
          'pn': '${query.page}',
          'rn': '30',
          'rformat': 'json',
          'encoding': 'utf8',
        });
      case 'mg':
        return Uri.https(
          'app.c.nf.migu.cn',
          '/MIGUM2.0/v1.0/content/search_all.do',
          {'text': keyword, 'page': '${query.page}', 'number': '30'},
        );
      case 'bilibili':
        // B站要求带 buvid3 cookie，否则返回 HTML 反爬页。
        return Uri.https('api.bilibili.com', '/x/web-interface/search/type', {
          'keyword': keyword,
          'search_type': 'video',
          'page': '${query.page}',
        });
      default:
        throw StateError('不支持的平台：$platform');
    }
  }

  Map<String, String> get _headers => switch (platform) {
    'wy' => {
      'User-Agent': _userAgent,
      'Referer': 'https://music.163.com/',
      'Content-Type': 'application/x-www-form-urlencoded',
    },
    'tx' => {'User-Agent': _userAgent, 'Referer': 'https://y.qq.com/'},
    'kg' => {'User-Agent': _userAgent, 'Referer': 'https://www.kugou.com/'},
    'kw' => {'User-Agent': _userAgent, 'Referer': 'https://www.kuwo.cn/'},
    'mg' => {'User-Agent': _userAgent, 'Referer': 'https://music.migu.cn/'},
    // B站无 cookie 会返回反爬 HTML；buvid3 只需任意非空值即可通过。
    'bilibili' => {
      'User-Agent': _userAgent,
      'Referer': 'https://www.bilibili.com/',
      'Cookie': 'buvid3=${DateTime.now().microsecondsSinceEpoch}infoc',
    },
    _ => {'User-Agent': _userAgent},
  };

  Object? _decodeLooseJson(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      // 酷我搜索接口偶尔返回单引号字面量，按 JSON5-lite 处理。
      final normalized = body.replaceAll("'", '"');
      return jsonDecode(normalized);
    }
  }

  List _rows(Object? decoded) {
    if (decoded is! Map) return const [];
    final paths = switch (platform) {
      'wy' => const [
        ['result', 'songs'],
        ['songs'],
      ],
      'tx' => const [
        ['data', 'song', 'list'],
        ['data', 'list'],
      ],
      'kg' => const [
        ['data', 'info'],
        ['data', 'list'],
      ],
      // 酷我 r.s 接口的实际结构是顶层 abslist，不是 data.rows。
      // 之前缺这个路径导致酷我搜索恒为 0 条。
      'kw' => const [
        ['abslist'],
        ['data', 'rows'],
        ['rows'],
        ['data', 'list'],
      ],
      'mg' => const [
        ['data', 'items'],
        ['data', 'songs'],
        ['songs'],
        ['items'],
      ],
      'bilibili' => const [
        ['data', 'result'],
      ],
      _ => const <List<String>>[],
    };
    for (final path in paths) {
      Object? cursor = decoded;
      for (final key in path) {
        if (cursor is! Map) {
          cursor = null;
          break;
        }
        cursor = cursor[key];
      }
      if (cursor is List) return cursor;
    }
    return const [];
  }

  Track? _normalizeTrack(Map<String, dynamic> row) {
    final rawId = _first(row, _rawIdKeys)?.toString();
    final titleRaw = _first(row, _titleKeys)?.toString();
    if (rawId == null || rawId.isEmpty || titleRaw == null || titleRaw.isEmpty) {
      return null;
    }
    // B站标题带 <em class="keyword"> 高亮标签，必须剥掉再展示。
    final title = titleRaw.replaceAll(RegExp(r'<[^>]+>'), '').trim();
    if (title.isEmpty) return null;

    final artist = _names(_first(row, _artistKeys));
    final album = _names(_first(row, _albumKeys));
    final artwork = _artwork(row);
    final duration = platform == 'bilibili'
        ? _clockDuration(_first(row, _durationKeys))
        : _duration(_first(row, _durationKeys));

    return Track.online(
      sourceId: platform,
      rawId: rawId,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      artworkUrl: artwork,
    );
  }

  List<String> get _rawIdKeys => switch (platform) {
    'wy' => const ['id', 'songId'],
    'tx' => const ['songmid', 'mid', 'strMediaMid', 'id'],
    'kg' => const ['hash', 'id', 'songid'],
    // r.s 实际给的是 MUSICRID（如 MUSIC_xxx），旧代码找的 MUSIC_ID/rid 不存在。
    'kw' => const [
      'MUSICRID',
      'MUSIC_ID',
      'rid',
      'RID',
      'id',
      'musicId',
    ],
    'mg' => const ['copyrightId', 'contentId', 'songId', 'id'],
    'bilibili' => const ['bvid', 'aid', 'id'],
    _ => const ['id'],
  };

  static const _titleKeys = ['name', 'songName', 'songname', 'title', 'NAME'];
  static const _artistKeys = [
    'artist',
    'artists',
    'singer',
    'singers',
    'ARTIST',
    'author',
  ];
  static const _albumKeys = ['album', 'albumName', 'albumname', 'ALBUM'];
  static const _durationKeys = [
    'duration',
    'interval',
    'DURATION',
    'length',
    'time',
  ];

  Object? _first(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value != null && value.toString().isNotEmpty) return value;
    }
    return null;
  }

  String _names(Object? value) {
    if (value == null) return '';
    if (value is String) return value;
    if (value is Map) {
      return _first(Map<String, dynamic>.from(value), const [
            'name',
            'nick',
            'singerName',
            'artistName',
          ])?.toString() ??
          '';
    }
    if (value is List) {
      return value.map(_names).where((name) => name.isNotEmpty).join(' / ');
    }
    return value.toString();
  }

  String? _artwork(Map<String, dynamic> row) {
    final direct = _first(row, const [
      'cover',
      'pic',
      'PIC',
      'albumPic',
      'album_img',
      'image',
    ]);
    if (direct != null) {
      final text = direct.toString();
      // B站封面是 //i0.hdslb.com/... 协议相对地址，直接给 Image 会加载失败。
      if (text.startsWith('//')) return 'https:$text';
      return text;
    }
    final album = row['album'];
    if (album is Map) {
      final pic = _first(Map<String, dynamic>.from(album), const [
        'picUrl',
        'pic',
        'cover',
        'imgUrl',
      ]);
      if (pic != null) return pic.toString();
    }
    final albumMid = _first(row, const ['albummid', 'albumMid']);
    if (albumMid != null) {
      return 'https://y.gtimg.cn/music/photo_new/T002R300x300M000'
          '$albumMid.jpg';
    }
    return null;
  }

  /// B站时长是 "4:30" / "1:02:03" 字符串，不是毫秒。
  static Duration _clockDuration(Object? value) {
    final text = value?.toString().trim() ?? '';
    final parts = text.split(':');
    if (parts.isEmpty || parts.length > 3) return Duration.zero;
    var seconds = 0;
    for (final part in parts) {
      final n = int.tryParse(part);
      if (n == null) return Duration.zero;
      seconds = seconds * 60 + n;
    }
    return Duration(seconds: seconds);
  }

  Duration _duration(Object? value) {
    if (value is num) {
      return Duration(
        milliseconds: value < 10000 ? (value * 1000).toInt() : value.toInt(),
      );
    }
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed == null) return Duration.zero;
    return Duration(milliseconds: parsed < 10000 ? parsed * 1000 : parsed);
  }

  @override
  Future<PlayableResult?> getPlayUrl(Track track) async => null;

  @override
  Future<LyricResult?> getLyric(Track track) async => null;
}
