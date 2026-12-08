import 'dart:convert';

import 'package:yaml/yaml.dart';

import '../../contracts/errors.dart';
import '../../contracts/music_source.dart';
import '../../core/track.dart';
import '../network/http_network.dart';
import 'json_path.dart';

/// 声明式音源配置模型：一个 YAML 文件描述一个音源。
class DeclarativeConfig {
  final String id;
  final String name;
  final String version;
  final String baseUrl;
  final Map<String, dynamic> endpoints;
  final Map<String, dynamic> mapping;
  final Map<String, String> defaultHeaders;

  DeclarativeConfig({
    required this.id,
    required this.name,
    required this.version,
    required this.baseUrl,
    required this.endpoints,
    required this.mapping,
    this.defaultHeaders = const {},
  });

  factory DeclarativeConfig.fromYaml(String yaml) {
    final doc = loadYaml(yaml);
    if (doc is! Map) {
      throw AppError(AppErrorCode.parseError, '音源配置根节点必须是 Map');
    }
    return DeclarativeConfig(
      id: doc['id']?.toString() ?? '',
      name: doc['name']?.toString() ?? doc['id']?.toString() ?? '',
      version: doc['version']?.toString() ?? '1.0.0',
      baseUrl: doc['baseUrl']?.toString() ?? '',
      endpoints: _toDartMap(doc['endpoints']),
      mapping: _toDartMap(doc['mapping']),
      defaultHeaders: (_toDartMap(doc['headers']))
          .map((k, v) => MapEntry(k.toString(), v.toString())),
    );
  }

  static Map<String, dynamic> _toDartMap(Object? value) {
    if (value is! Map) return {};
    return value.map((k, v) => MapEntry(k.toString(), _deepConvert(v)));
  }

  static dynamic _deepConvert(dynamic v) {
    if (v is Map) return _toDartMap(v);
    if (v is List) return v.map(_deepConvert).toList();
    return v;
  }
}

/// 声明式音源适配器：不执行任意代码，仅按配置拼请求 + 映射响应。
/// 内置归一化校验：脏数据不越过 MusicSource 边界。
class DeclarativeSource extends MusicSource {
  final DeclarativeConfig config;
  final HttpNetwork network;

  /// 插件注册 id，必须与 SourceRecord.id 一致，否则删除/停用无法卸载插件。
  final String pluginId;

  DeclarativeSource({
    required this.config,
    required this.network,
    String? pluginId,
  }) : pluginId = pluginId ?? 'declarative:${config.id}';

  @override
  PluginMeta get meta => PluginMeta(
    id: pluginId,
    name: config.name,
    version: config.version,
    protocolVersion: '1.0.0',
    capabilities: _detectCapabilities(),
    permissions: PluginPermissions(domains: _extractDomains()),
  );

  Set<String> _detectCapabilities() {
    final caps = <String>{'search'};
    if (config.endpoints.containsKey('playUrl')) caps.add('playUrl');
    if (config.endpoints.containsKey('lyric')) caps.add('lyric');
    return caps;
  }

  List<String> _extractDomains() {
    final uri = Uri.tryParse(config.baseUrl);
    return uri != null && uri.host.isNotEmpty ? [uri.host] : [];
  }

  @override
  String? validate() {
    if (config.id.isEmpty) return '缺少 id';
    if (config.baseUrl.isEmpty) return '缺少 baseUrl';
    if (!config.endpoints.containsKey('search')) return '缺少 search endpoint';
    return null;
  }

  @override
  Future<void> onInitialize() async {
    if (!network.isInitialized) await network.initialize();
  }

  @override
  Future<void> onDispose() async {
    // network 由宿主统一管理生命周期，此处不重复 dispose
  }

  @override
  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    final endpoint = config.endpoints['search'];
    if (endpoint is! Map) return [];

    var params = <String, String>{};
    final endpointParams = endpoint['params'];
    if (endpointParams is Map) {
      params = endpointParams.map(
        (k, v) => MapEntry(k.toString(), _renderTemplate(v.toString(), query)),
      );
    }

    final path = _renderTemplate(endpoint['path']?.toString() ?? '', query);
    final url = _buildUrl(path, params);
    if (shouldCancel?.call() ?? false) {
      throw AppError(AppErrorCode.cancelled, '搜索已取消');
    }

    final response = await network.get(
      url,
      headers: config.defaultHeaders,
      permissions: meta.permissions,
    );
    if (!response.isOk) {
      throw AppError(AppErrorCode.httpError, '搜索 HTTP ${response.statusCode}');
    }
    if (shouldCancel?.call() ?? false) {
      throw AppError(AppErrorCode.cancelled, '搜索已取消');
    }

    final body = jsonDecode(response.body);
    final listPath = config.mapping['list']?.toString() ?? '\$';
    final items = JsonPath(listPath).readAll(body);
    final trackMap = _toDartMap(config.mapping['track']);

    final tracks = <Track>[];
    for (final item in items) {
      if (shouldCancel?.call() ?? false) break;
      final track = _mapTrack(item, trackMap);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  @override
  Future<PlayableResult?> getPlayUrl(Track track) async {
    final endpoint = config.endpoints['playUrl'];
    if (endpoint is! Map) return null;

    final path = _renderTemplate(
      endpoint['path']?.toString() ?? '',
      null,
      track: track,
    );
    final params = <String, String>{};
    final endpointParams = endpoint['params'];
    if (endpointParams is Map) {
      for (final entry in endpointParams.entries) {
        params[entry.key.toString()] = _renderTemplate(
          entry.value.toString(),
          null,
          track: track,
        );
      }
    }

    final response = await network.get(
      _buildUrl(path, params),
      headers: config.defaultHeaders,
      permissions: meta.permissions,
    );
    if (!response.isOk) return null;

    final body = jsonDecode(response.body);
    final urlPath = config.mapping['url']?.toString() ?? '\$';
    final url = JsonPath(urlPath).readFirst(body)?.toString();
    if (url == null || url.isEmpty) return null;

    final headers = <String, String>{...config.defaultHeaders};
    final headerMapping = _toDartMap(config.mapping['playHeaders']);
    for (final entry in headerMapping.entries) {
      final value = JsonPath(entry.value.toString()).readFirst(body);
      if (value != null) headers[entry.key] = value.toString();
    }
    return PlayableResult(url: url, headers: headers);
  }

  @override
  Future<LyricResult?> getLyric(Track track) async {
    final endpoint = config.endpoints['lyric'];
    if (endpoint is! Map) return null;

    final path = _renderTemplate(
      endpoint['path']?.toString() ?? '',
      null,
      track: track,
    );
    final response = await network.get(
      _buildUrl(path, {}),
      headers: config.defaultHeaders,
      permissions: meta.permissions,
    );
    if (!response.isOk) return null;

    final body = jsonDecode(response.body);
    final lrc = JsonPath(config.mapping['lyric']?.toString() ?? '\$.lrc')
        .readFirst(body)
        ?.toString();
    final translation = JsonPath(
      config.mapping['translation']?.toString() ?? '\$.translation',
    ).readFirst(body)?.toString();
    if (lrc == null && translation == null) return null;
    return LyricResult(lrc: lrc, translation: translation);
  }

  /// 模板渲染：{keyword} / {page} / {track.rawId} / {track.id} 等。
  String _renderTemplate(String template, SearchQuery? query, {Track? track}) {
    var result = template;
    if (query != null) {
      result = result
          .replaceAll('{keyword}', Uri.encodeComponent(query.keyword))
          .replaceAll('{page}', query.page.toString());
    }
    if (track != null) {
      result = result
          .replaceAll(
            '{track.id}',
            Uri.encodeComponent(track.rawId ?? track.id),
          )
          .replaceAll('{track.rawId}', Uri.encodeComponent(track.rawId ?? ''))
          .replaceAll('{track.title}', Uri.encodeComponent(track.title));
    }
    return result;
  }

  String _buildUrl(String path, Map<String, String> params) {
    final base = config.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final suffix = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$base$suffix');
    if (params.isEmpty) return uri.toString();
    return uri
        .replace(queryParameters: {...uri.queryParameters, ...params})
        .toString();
  }

  Track? _mapTrack(Object? item, Map<String, dynamic> trackMap) {
    if (item is! Map) return null;
    try {
      final id = JsonPath(trackMap['id']?.toString() ?? '\$.id')
          .readFirst(item)
          ?.toString();
      final title = JsonPath(trackMap['title']?.toString() ?? '\$.title')
          .readFirst(item)
          ?.toString();
      // 归一化校验：id 与 title 缺失的脏数据直接过滤
      if (id == null || id.isEmpty || title == null || title.isEmpty) {
        return null;
      }
      final artist =
          JsonPath(trackMap['artist']?.toString() ?? '\$.artist')
              .readFirst(item)
              ?.toString() ??
          '';
      final album = JsonPath(trackMap['album']?.toString() ?? '\$.album')
          .readFirst(item)
          ?.toString();
      final durationMs = int.tryParse(
        JsonPath(trackMap['duration']?.toString() ?? '\$.duration')
                .readFirst(item)
                ?.toString() ??
            '0',
      );
      final duration = durationMs != null && durationMs > 0
          ? Duration(milliseconds: durationMs)
          : Duration.zero;
      final artwork = JsonPath(trackMap['artwork']?.toString() ?? '\$.artwork')
          .readFirst(item)
          ?.toString();

      return Track.online(
        sourceId: config.id,
        rawId: id,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
        artworkUrl: artwork,
      );
    } catch (_) {
      // 单条映射异常不影响整体，过滤掉
      return null;
    }
  }

  static Map<String, dynamic> _toDartMap(Object? value) {
    if (value is! Map) return {};
    return value.map((k, v) => MapEntry(k.toString(), _deep(v)));
  }

  static dynamic _deep(dynamic v) {
    if (v is Map) return _toDartMap(v);
    if (v is List) return v.map(_deep).toList();
    return v;
  }
}
