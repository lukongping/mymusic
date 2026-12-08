import '../contracts/storage_plugin.dart';
import '../core/playlist.dart';
import '../core/track.dart';

/// 轻量偏好存储：音量、播放模式、最近搜索、上次播放位置。
class PreferencesService {
  static const String _box = 'mymusic_prefs';
  final StoragePlugin storage;

  PreferencesService({required this.storage});

  Future<void> initialize() async => storage.openBox(_box);

  Future<T?> get<T>(String key) => storage.get<T>(_box, key);
  Future<void> set(String key, Object value) => storage.put(_box, key, value);

  Future<double> volume() async =>
      (await get<num>('volume'))?.toDouble() ?? 1.0;
  Future<void> setVolume(double value) => set('volume', value);

  Future<QueueMode> queueMode() async {
    final raw = await get<String>('queueMode');
    return QueueMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => QueueMode.sequential,
    );
  }

  Future<void> setQueueMode(QueueMode mode) => set('queueMode', mode.name);

  Future<List<String>> searchHistory() async {
    final raw = await get<List>('searchHistory');
    // 必须返回新的可增长列表：调用方（如 addSearchHistory）会原地改历史，
    // 返回 const [] 会让首次搜索抛出 unmodifiable list 异常。
    return raw == null
        ? <String>[]
        : raw.map((e) => e.toString()).toList(growable: true);
  }

  Future<void> addSearchHistory(String keyword) async {
    if (keyword.trim().isEmpty) return;
    final list = await searchHistory();
    list.remove(keyword);
    list.insert(0, keyword);
    await set('searchHistory', list.take(20).toList());
  }

  Future<void> clearSearchHistory() => set('searchHistory', <String>[]);

  /// 倍速：默认 1.0。
  Future<double> playbackSpeed() async =>
      (await get<num>('playbackSpeed'))?.toDouble() ?? 1.0;
  Future<void> setPlaybackSpeed(double value) => set('playbackSpeed', value);

  /// 在线音质的用户首选。默认高音质（320k），取流失败时按服务层顺序降级。
  /// 存字符串而非枚举序号：以后增删枚举不会让老用户偏好错位。
  Future<TrackQuality> preferredQuality() async {
    final raw = await get<String>('preferredQuality');
    return TrackQuality.values.firstWhere(
      (q) => q.name == raw,
      orElse: () => TrackQuality.high,
    );
  }

  Future<void> setPreferredQuality(TrackQuality quality) =>
      set('preferredQuality', quality.name);

  /// 离线模式：只播放本地 + 已缓存内容，不发起网络请求。
  Future<bool> offlineMode() async => (await get<bool>('offlineMode')) ?? false;
  Future<void> setOfflineMode(bool value) => set('offlineMode', value);

  /// 自动缓存播放过的在线歌曲，默认关闭。
  Future<bool> autoCache() async => (await get<bool>('autoCache')) ?? false;
  Future<void> setAutoCache(bool value) => set('autoCache', value);

  /// 缓存容量上限（MB），默认 512。
  Future<int> cacheLimitMb() async =>
      (await get<num>('cacheLimitMb'))?.toInt() ?? 512;
  Future<void> setCacheLimitMb(int value) => set('cacheLimitMb', value);

  /// 播放引擎：mpv（默认，支持请求头 + EQ + 输出设备 + 缓冲）/
  /// audioplayers（稳定回落）。老用户无此键时升级到 mpv。
  Future<String> playbackEngine() async =>
      (await get<String>('playbackEngine')) ?? 'mpv';
  Future<void> setPlaybackEngine(String value) => set('playbackEngine', value);

  /// 10 段 EQ 增益（dB），默认全 0。
  Future<List<double>> equalizerGains() async {
    final raw = await get<List>('equalizerGains');
    if (raw == null || raw.length != 10) return List.filled(10, 0.0);
    return raw.map((e) => (e as num).toDouble()).toList();
  }

  Future<void> setEqualizerGains(List<double> values) =>
      set('equalizerGains', values.take(10).toList());

  /// 桌面歌词样式：字号 / 颜色 / 透明度 / 是否描边。
  Future<double> lyricFontSize() async =>
      (await get<num>('lyricFontSize'))?.toDouble() ?? 28.0;
  Future<void> setLyricFontSize(double v) => set('lyricFontSize', v);

  Future<int> lyricColor() async => (await get<num>('lyricColor'))?.toInt() ?? 0xFFFFFFFF;
  Future<void> setLyricColor(int v) => set('lyricColor', v);

  Future<double> lyricOpacity() async =>
      (await get<num>('lyricOpacity'))?.toDouble() ?? 0.9;
  Future<void> setLyricOpacity(double v) => set('lyricOpacity', v);

  /// 网络代理：proxyUrl 形如 http://host:port 或 socks5://host:port；空串表示直连。
  Future<String> proxyUrl() async => (await get<String>('proxyUrl')) ?? '';
  Future<void> setProxyUrl(String v) => set('proxyUrl', v);

  /// 关闭窗口时最小化到托盘（false 则直接退出）。
  Future<bool> minimizeToTray() async =>
      (await get<bool>('minimizeToTray')) ?? false;
  Future<void> setMinimizeToTray(bool v) => set('minimizeToTray', v);

  /// 播放统计（按天时长 + 总次数）。
  Future<Map<String, dynamic>?> playStats() async {
    final raw = await get<Map>('playStats');
    return raw == null ? null : Map<String, dynamic>.from(raw);
  }
  Future<void> setPlayStats(Map<String, dynamic> data) =>
      set('playStats', data);

  /// 应用字体缩放（0.85 ~ 1.3）。
  Future<double> fontScale() async =>
      (await get<num>('fontScale'))?.toDouble() ?? 1.0;
  Future<void> setFontScale(double v) => set('fontScale', v);

  /// 调试日志开关：开启后写 startup_error.log 的运行期错误。
  Future<bool> debugLogging() async => (await get<bool>('debugLogging')) ?? true;
  Future<void> setDebugLogging(bool v) => set('debugLogging', v);

  /// 本地曲库扫描目录列表（持久化，重启后恢复）。
  Future<List<String>> libraryRoots() async {
    final raw = await get<List>('libraryRoots');
    return raw == null ? <String>[] : raw.map((e) => e.toString()).toList();
  }
  Future<void> setLibraryRoots(List<String> roots) =>
      set('libraryRoots', roots.toList());

  /// 网络断开时自动切换到离线模式（只播本地 + 已缓存）。
  Future<bool> autoOfflineOnDisconnect() async =>
      (await get<bool>('autoOfflineOnDisconnect')) ?? false;
  Future<void> setAutoOfflineOnDisconnect(bool v) =>
      set('autoOfflineOnDisconnect', v);

  /// 播放状态快照：队列、当前索引、进度。退出重开后恢复。
  Future<PlaybackSnapshot?> playbackSnapshot() async {
    final raw = await get<Map>('playbackSnapshot');
    if (raw == null) return null;
    try {
      return PlaybackSnapshot.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> setPlaybackSnapshot(PlaybackSnapshot snapshot) =>
      set('playbackSnapshot', snapshot.toJson());

  Future<void> clearPlaybackSnapshot() async {
    await set('playbackSnapshot', <String, dynamic>{});
  }
}

/// 播放状态快照：可序列化的最小恢复单元。
class PlaybackSnapshot {
  final List<Track> tracks;
  final int currentIndex;
  final Duration position;
  final double speed;

  const PlaybackSnapshot({
    required this.tracks,
    required this.currentIndex,
    required this.position,
    required this.speed,
  });

  Map<String, dynamic> toJson() => {
    'tracks': tracks.map((t) => t.toJson()).toList(),
    'currentIndex': currentIndex,
    'positionMs': position.inMilliseconds,
    'speed': speed,
  };

  static PlaybackSnapshot fromJson(Map<String, dynamic> json) {
    final rawTracks = json['tracks'];
    final tracks = rawTracks is List
        ? rawTracks
              .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
        : <Track>[];
    return PlaybackSnapshot(
      tracks: tracks,
      currentIndex: (json['currentIndex'] as num?)?.toInt() ?? -1,
      position: Duration(
        milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0,
      ),
      speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
    );
  }
}
