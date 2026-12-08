/// 统一曲目模型：本地音乐与在线音源都被归一化为 Track。
/// id 形如 `local:<hash>` 或 `source:<pluginId>:<rawId>`。
enum TrackOrigin { local, online }

enum TrackQuality { unknown, low, medium, high, lossless }

class Track {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final Duration duration;
  final TrackOrigin origin;
  final String? sourceId;
  final String? rawId;

  /// 本地文件路径，或在线音频 URL（由 getPlayUrl 解析后填充）。
  final String? playableUrl;

  /// 播放所需的额外请求头（防盗链等）。
  final Map<String, String> headers;

  final String? artworkUrl;
  final TrackQuality quality;
  final int? year;
  final String? genre;

  const Track({
    required this.id,
    required this.title,
    this.artist = '',
    this.album,
    this.duration = Duration.zero,
    required this.origin,
    this.sourceId,
    this.rawId,
    this.playableUrl,
    this.headers = const {},
    this.artworkUrl,
    this.quality = TrackQuality.unknown,
    this.year,
    this.genre,
  });

  factory Track.local({
    required String id,
    required String title,
    required String path,
    String artist = '',
    String? album,
    Duration duration = Duration.zero,
    String? artworkUrl,
    int? year,
    String? genre,
  }) {
    return Track(
      id: 'local:$id',
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      origin: TrackOrigin.local,
      playableUrl: path,
      artworkUrl: artworkUrl,
      year: year,
      genre: genre,
    );
  }

  factory Track.online({
    required String sourceId,
    required String rawId,
    required String title,
    String artist = '',
    String? album,
    Duration duration = Duration.zero,
    String? artworkUrl,
    TrackQuality quality = TrackQuality.unknown,
  }) {
    return Track(
      id: 'source:$sourceId:$rawId',
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      origin: TrackOrigin.online,
      sourceId: sourceId,
      rawId: rawId,
      artworkUrl: artworkUrl,
      quality: quality,
    );
  }

  /// 去重指纹：标题 + 艺人 + 时长（秒，容差在内层处理）。
  String get fingerprint {
    final t = _normalize(title);
    final a = _normalize(artist);
    final d = duration.inSeconds;
    return '$t|$a|$d';
  }

  Track copyWith({
    String? playableUrl,
    Map<String, String>? headers,
    String? artworkUrl,
    TrackQuality? quality,
  }) {
    return Track(
      id: id,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      origin: origin,
      sourceId: sourceId,
      rawId: rawId,
      playableUrl: playableUrl ?? this.playableUrl,
      headers: headers ?? this.headers,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      quality: quality ?? this.quality,
      year: year,
      genre: genre,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': duration.inMilliseconds,
    'origin': origin.name,
    'sourceId': sourceId,
    'rawId': rawId,
    'playableUrl': playableUrl,
    'headers': headers,
    'artworkUrl': artworkUrl,
    'quality': quality.name,
    'year': year,
    'genre': genre,
  };

  factory Track.fromJson(Map<String, dynamic> json) {
    return Track(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      album: json['album'] as String?,
      duration: Duration(milliseconds: json['durationMs'] as int? ?? 0),
      origin: TrackOrigin.values.firstWhere(
        (e) => e.name == json['origin'],
        orElse: () => TrackOrigin.online,
      ),
      sourceId: json['sourceId'] as String?,
      rawId: json['rawId'] as String?,
      playableUrl: json['playableUrl'] as String?,
      headers:
          (json['headers'] as Map?)?.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          ) ??
          const {},
      artworkUrl: json['artworkUrl'] as String?,
      quality: TrackQuality.values.firstWhere(
        (e) => e.name == json['quality'],
        orElse: () => TrackQuality.unknown,
      ),
      year: json['year'] as int?,
      genre: json['genre'] as String?,
    );
  }

  static String _normalize(String s) {
    return s.toLowerCase().replaceAll(RegExp(r'[\s（）()\[\]【】_-]'), '').trim();
  }

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Track($id, $title - $artist)';
}
