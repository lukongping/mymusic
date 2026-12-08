import 'plugin_lifecycle.dart';
export 'plugin_lifecycle.dart';
import '../core/track.dart';

/// 搜索查询参数。
class SearchQuery {
  final String keyword;
  final int page;
  final SearchType type;

  const SearchQuery({
    required this.keyword,
    this.page = 1,
    this.type = SearchType.song,
  });
}

enum SearchType { song, album, artist, playlist }

/// 解析后的播放地址：URL + 请求头 + 过期时间。
class PlayableResult {
  final String url;
  final Map<String, String> headers;
  final DateTime? expiresAt;

  const PlayableResult({
    required this.url,
    this.headers = const {},
    this.expiresAt,
  });

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);
}

/// 歌词结果：LRC / QRC / 翻译。
class LyricResult {
  final String? lrc;
  final String? qrc;
  final String? translation;

  const LyricResult({this.lrc, this.qrc, this.translation});

  bool get isEmpty => lrc == null && qrc == null && translation == null;
}

/// 音源插件接口 v1。
/// 所有实现（声明式、LX 脚本、MF 脚本）都输出统一的 Track / PlayableResult。
/// search 支持取消：通过 shouldCancel 回调检查，超时或新请求到达时中止。
abstract class MusicSource extends PluginLifecycle {
  @override
  PluginMeta get meta;

  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  });

  Future<PlayableResult?> getPlayUrl(Track track);

  /// 备选音质取流：默认回落到 getPlayUrl（即只有单一音质）。
  /// 支持多码率的音源覆写此方法，FailureRecovery 会按 supportedQualities
  /// 顺序逐个尝试，实现「主音质失败 → 自动切备选音质」。
  Future<PlayableResult?> getPlayUrlWithQuality(
    Track track,
    TrackQuality quality,
  ) => getPlayUrl(track);

  /// 该音源可用的音质列表（降级顺序）。默认仅 high。
  List<TrackQuality> get supportedQualities => const [TrackQuality.high];

  Future<LyricResult?> getLyric(Track track);

  /// 可选能力：专辑详情。不支持的插件返回 null。
  Future<List<Track>?> getAlbum(String albumId) async => null;

  /// 该音源是否声明支持指定平台（wy/tx/kw/kg/mg 等）。
  /// 默认 false；LX/MF 脚本可覆写以让取流优先匹配自身平台。
  bool declaresPlatform(String platform) => false;
}
