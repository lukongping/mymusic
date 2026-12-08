import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../adapters/declarative/declarative_source.dart';
import '../adapters/search/builtin_platform_search.dart';
import '../contracts/music_source.dart';
import '../contracts/playback_engine.dart';
import '../core/track.dart';
import '../adapters/network/http_network.dart';
import '../adapters/playback/audioplayers_engine.dart';
import '../adapters/playback/mpv_engine.dart';
import '../adapters/script/js_source.dart';
import '../adapters/script/js_runtime.dart';
import '../adapters/storage/hive_storage.dart';
import '../domain/event_bus.dart';
import '../domain/failure_recovery.dart';
import '../domain/playback_queue.dart';
import '../domain/plugin_manager.dart';
import '../domain/search_aggregation.dart';
import 'cache_service.dart';
import 'local_library_service.dart';
import 'lyric_service.dart';
import 'hotkey_service.dart';
import 'media_session_service.dart';
import 'network_monitor_service.dart';
import 'sleep_timer_service.dart';
import 'play_stats_service.dart';
import 'playability_service.dart';
import 'online_playlist_service.dart';
import 'source_probe_service.dart';
import '../desktop_lyrics/desktop_lyrics_service.dart';
import 'audio_cache_service.dart';
import 'music_source_service.dart';
import 'playback_service.dart';
import 'playlist_service.dart';
import 'plugin_host_service.dart';
import 'preferences_service.dart';
import 'search_service.dart';
import 'source_repository.dart';

/// 应用组装根：唯一负责创建和连接各层实例的地方。
/// 业务层通过此类获取服务，不直接 new 具体实现。
class AppContainer {
  late final EventBus eventBus;
  late final HiveStorage storage;
  late final HttpNetwork network;
  late final PluginManager pluginManager;
  late final PlaybackQueue queue;
  late final FailureRecovery recovery;
  late final PluginHostService pluginHost;
  late final MusicSourceService musicSource;
  late final SearchAggregation searchAggregation;
  late final SearchService search;
  late final PlaybackService playback;
  late final LyricService lyric;
  late final CacheService cache;
  late final LocalLibraryService library;
  late final AudioplayersEngine audioEngine;
  late final SourceRepository sources;
  late final PlaylistService playlists;
  late final PreferencesService prefs;
  late final HotkeyService hotkeys;
  late final MediaSessionService mediaSession;
  late final DesktopLyricsService desktopLyrics;
  late final AudioCacheService audioCache;
  late final NetworkMonitorService networkMonitor;
  late final SleepTimerService sleepTimer;
  late final PlayStatsService playStats;
  late final SourceProbeService sourceProbe;
  late final PlayabilityService playability;
  late final OnlinePlaylistService onlinePlaylists;

  /// 仅在使用 libmpv 引擎时非空，供设置页 EQ / 输出设备能力访问。
  MpvPlaybackEngine? mpvEngine;

  String get playbackEngineId => mpvEngine != null ? 'mpv' : 'audioplayers';

  List<double> get equalizerGains => List<double>.from(_eqGains);

  List<String> get audioDeviceDescriptions =>
      mpvEngine?.audioDevices.map((d) => d.description).toList() ??
      const <String>[];

  Future<void> setAudioDeviceByIndex(int index) async {
    final devices = mpvEngine?.audioDevices ?? const [];
    if (index < 0 || index >= devices.length) return;
    await mpvEngine?.setAudioDevice(devices[index]);
  }

  final List<double> _eqGains = List<double>.filled(10, 0.0, growable: true);

  bool _initialized = false;
  bool _initializing = false;
  StreamSubscription<void>? _queueChangeSub;
  Timer? _snapshotDebounce;

  /// 全局单例（由 UI 层 provider 访问）。
  static final AppContainer instance = AppContainer._();

  AppContainer();
  AppContainer._();

  Future<void> initialize() async {
    if (_initialized || _initializing) return;
    _initializing = true;
    try {
      eventBus = EventBus();
      storage = HiveStorage();
      await storage.initialize();
      await storage.openBox('mymusic_tracks');
      await storage.openBox('mymusic_playlists');
      await storage.openBox('mymusic_cache');
      await storage.openBox('mymusic_lyrics');

      network = HttpNetwork();
      await network.initialize();

      pluginManager = PluginManager();
      queue = PlaybackQueue();
      recovery = FailureRecovery(
        pluginManager: pluginManager,
        eventBus: eventBus,
      );

      pluginHost = PluginHostService(
        manager: pluginManager,
        network: network,
        eventBus: eventBus,
      );
      musicSource = MusicSourceService(
        pluginManager: pluginManager,
        failureRecovery: recovery,
      );
      sourceProbe = SourceProbeService(manager: pluginManager);
      searchAggregation = SearchAggregation(
        pluginManager: pluginManager,
        eventBus: eventBus,
      );
      search = SearchService(aggregation: searchAggregation);

      audioEngine = AudioplayersEngine();
      playback = PlaybackService(queue: queue, recovery: recovery);
      await playback.switchEngine(audioEngine);

      lyric = LyricService(pluginManager: pluginManager);
      cache = CacheService(storage: storage);
      library = LocalLibraryService();
      playlists = PlaylistService(storage: storage);
      await playlists.initialize();
      prefs = PreferencesService(storage: storage);
      await prefs.initialize();
      _preferredQuality = await prefs.preferredQuality();
      recovery.qualityOrderProvider = _qualityOrder;
      // 调试日志：脚本 console 输出按偏好落盘（默认关闭，避免刷屏）。
      if (await prefs.debugLogging()) {
        JsRuntime.logSink = (line) {
          try {
            File(
              '${Directory.current.path}${Platform.pathSeparator}script_debug.log',
            ).writeAsStringSync(
              '${DateTime.now().toIso8601String()} $line\n',
              mode: FileMode.append,
            );
          } catch (_) {}
        };
      }
      fontScale.value = await prefs.fontScale();
      _eqGains
        ..clear()
        ..addAll(await prefs.equalizerGains());
      if (await prefs.playbackEngine() == 'mpv') {
        try {
          await switchPlaybackEngine('mpv');
        } catch (_) {
          // mpv 不可用时保持已初始化的 audioplayers，避免启动失败。
        }
      }
      audioCache = AudioCacheService(storage: storage);
      await audioCache.initialize();
      playback.cacheResolver = (track) => audioCache.cachedPath(track.id);
      // 自动缓存：播放在线歌曲后异步落盘。此前 autoCache 开关是死开关，
      // 没有任何播放后下载调用，离线模式对在线歌曲完全无效。
      playback.onPlaybackStarted = (track, url, headers) {
        if (track.origin != TrackOrigin.online) return;
        _maybeAutoCache(track, url, headers);
      };
      playback.offlineMode = await prefs.offlineMode();
      // 恢复全局代理（搜索层 + 播放层）
      final savedProxy = await prefs.proxyUrl();
      if (savedProxy.isNotEmpty) await setProxy(savedProxy);
      // 恢复用户播放偏好
      queue.mode = await prefs.queueMode();
      await playback.setVolume(await prefs.volume());
      _speed = await prefs.playbackSpeed();
      await playback.setSpeed(_speed);

      // 恢复本地曲库索引
      final savedTracks = await storage.getAll<Map>('mymusic_tracks');
      if (savedTracks.isNotEmpty) {
        library.importTracks(
          savedTracks.map(Map<String, dynamic>.from).toList(),
        );
      }
      // 恢复扫描目录（供设置页管理与重新扫描）。
      for (final root in await prefs.libraryRoots()) {
        library.addRoot(root);
      }
      // 恢复本地同名歌词原文，供歌词视图优先展示。
      final savedLyrics = storage
          .exportBox('mymusic_lyrics')
          .map((key, value) => MapEntry(key, value.toString()));
      if (savedLyrics.isNotEmpty) {
        library.importLyrics(savedLyrics);
        savedLyrics.forEach(lyric.cacheRaw);
      }

      // 恢复用户导入的音源（JS / 声明式）
      sources = SourceRepository();
      await sources.initialize();
      await _reloadSources();
      // 内置平台搜索与落雪客户端同层：负责关键词找歌；
      // 导入的 LX 脚本负责把结果里的平台 ID 解析成播放地址。
      await _registerBuiltinSearchSources();

      // 搜索结果可用性探测与在线歌单（均依赖已注册的音源/网络）。
      playability = PlayabilityService.fromContainer(this);
      onlinePlaylists = OnlinePlaylistService(cache: FilePlaylistCache());

      // 恢复播放快照：队列 / 当前曲目 / 倍速（进度在启动完成后回 seek）。
      await _restorePlaybackSnapshot();
      // 队列结构变更时防抖落盘。
      _queueChangeSub = queue.listStream.listen((_) => _scheduleSnapshotSave());

      // 桌面能力：系统媒体会话（SMTC/MPRIS）+ 全局快捷键。失败静默降级。
      mediaSession = MediaSessionService(playback: playback);
      await _initDesktopCapability('mediaSession', mediaSession.initialize);
      hotkeys = HotkeyService(playback: playback);
      await _initDesktopCapability('hotkeys', hotkeys.initialize);
      desktopLyrics = DesktopLyricsService(container: this);
      await _initDesktopCapability('desktopLyrics', desktopLyrics.initialize);

      // 网络感知：连续失败判定离线，可按偏好自动切离线模式；恢复时回到在线。
      networkMonitor = NetworkMonitorService(
        eventBus: eventBus,
        onOfflineSuggested: (offline) async {
          if (offline && await prefs.autoOfflineOnDisconnect()) {
            await setOfflineMode(true);
          }
        },
      );
      // 播放成功也视为网络恢复的信号。
      final prevStarted = playback.onPlaybackStarted;
      playback.onPlaybackStarted = (track, url, headers) {
        networkMonitor.recordSuccess();
        prevStarted?.call(track, url, headers);
      };
      networkMonitor.start();

      // 睡眠定时：倒计时到点或播完当前曲后停止。
      sleepTimer = SleepTimerService(
        onTimeUp: () async {
          playback.suspendAutoAdvance = false;
          await playback.stop();
        },
      );
      playback.stateStream.listen((state) {
        if (state == PlaybackState.completed) {
          sleepTimer.notifyTrackCompleted();
        }
      });

      // 播放统计：恢复历史数据，订阅进度累计时长，播放开始时计次。
      playStats = PlayStatsService();
      final savedStats = await prefs.playStats();
      if (savedStats != null) playStats.restore(savedStats);
      playStats.startCounting(
        playback.progressStream.map((e) => e.position),
      );
      final statsStarted = playback.onPlaybackStarted;
      playback.onPlaybackStarted = (track, url, headers) {
        playStats.recordPlay();
        statsStarted?.call(track, url, headers);
      };

      _initialized = true;
    } catch (e) {
      _initializing = false;
      rethrow;
    }
    _initializing = false;
  }

  /// 桌面能力失败不能拖垮主界面；超时后记录到启动日志并继续。
  Future<void> _initDesktopCapability(
    String name,
    Future<void> Function() initialize,
  ) async {
    try {
      await initialize().timeout(const Duration(seconds: 5));
    } catch (e, stack) {
      try {
        File(
          '${Directory.current.path}${Platform.pathSeparator}startup_error.log',
        ).writeAsStringSync(
          '${DateTime.now()}\n$name 初始化失败（已降级）: $e\n$stack\n\n',
          mode: FileMode.append,
        );
      } catch (_) {}
    }
  }

  Future<void> _restorePlaybackSnapshot() async {
    final snapshot = await prefs.playbackSnapshot();
    if (snapshot == null || snapshot.tracks.isEmpty) return;
    // 只恢复仍存在的本地文件；在线曲目依赖音源解析，恢复后点播放会重新取流。
    final tracks = snapshot.tracks.where((t) {
      if (t.origin != TrackOrigin.local) return true;
      final path = t.playableUrl;
      if (path == null) return false;
      return File(path).existsSync();
    }).toList();
    if (tracks.isEmpty) return;
    // 恢复期间挂起自动播放：重启后重建队列但不立即出声。
    playback.suspendAutoPlay = true;
    queue.setList(tracks, startIndex: snapshot.currentIndex);
    playback.suspendAutoPlay = false;
    await playback.setSpeed(snapshot.speed);
    if (snapshot.position > Duration.zero) {
      playback.pendingResumePosition = snapshot.position;
    }
  }

  void _scheduleSnapshotSave() {
    _snapshotDebounce?.cancel();
    _snapshotDebounce = Timer(const Duration(milliseconds: 800), () {
      savePlaybackSnapshot();
    });
  }

  /// 将当前队列、索引、进度、倍速落盘（防抖或退出时调用）。
  Future<void> savePlaybackSnapshot() async {
    if (!_initialized) return;
    final snapshot = PlaybackSnapshot(
      tracks: queue.tracks,
      currentIndex: queue.currentIndex,
      position: playback.position,
      speed: _speed,
    );
    await prefs.setPlaybackSnapshot(snapshot);
    // 播放快照落盘时一并保存统计（退出/切页防抖均会触发）。
    if (_initialized) await prefs.setPlayStats(playStats.toJson());
  }

  // ---- 缓存与离线 ----

  Future<void> setOfflineMode(bool enabled) async {
    playback.offlineMode = enabled;
    await prefs.setOfflineMode(enabled);
  }

  bool get offlineMode => playback.offlineMode;

  /// 睡眠定时：倒计时分钟数（<=0 取消）。
  void setSleepTimer(int minutes) =>
      sleepTimer.start(Duration(minutes: minutes));

  /// 睡眠定时：播完当前曲后停止。
  void setSleepAfterTrack(bool enabled) {
    playback.suspendAutoAdvance = enabled;
    sleepTimer.setStopAfterTrack(enabled);
  }

  void cancelSleepTimer() {
    playback.suspendAutoAdvance = false;
    sleepTimer.cancel();
  }

  /// 全局代理：搜索层（http）与播放层（mpv/FFmpeg，含 socks5）同时配置。
  /// 返回搜索层是否生效；socks5 在搜索层不生效但播放层生效。
  Future<bool> setProxy(String url) async {
    final searchApplied = network.setProxy(url);
    await mpvEngine?.setProxy(url);
    await prefs.setProxyUrl(url);
    return searchApplied;
  }

  String get proxyUrl => network.proxyUrl;

  Future<void> setAutoCache(bool enabled) => prefs.setAutoCache(enabled);
  Future<bool> get autoCache => prefs.autoCache();

  /// 扫描目录管理：添加/移除目录并持久化，可选立即重扫。
  Future<ScanResult> addLibraryRootAndScan(String path) async {
    library.addRoot(path);
    await prefs.setLibraryRoots(library.roots);
    final result = await library.scanDirectory(path);
    await persistLibrary();
    return result;
  }

  Future<void> removeLibraryRoot(String path) async {
    library.removeRoot(path);
    await prefs.setLibraryRoots(library.roots);
  }

  /// 重新扫描所有已保存目录。
  Future<int> rescanAllRoots() async {
    var total = 0;
    for (final root in library.roots) {
      final result = await library.scanDirectory(root);
      total += result.added + result.updated;
    }
    if (total > 0) await persistLibrary();
    return total;
  }

  /// 把当前播放队列保存为命名歌单（"命名队列"）。
  Future<void> saveQueueAsPlaylist(String name) async {
    if (name.trim().isEmpty || queue.tracks.isEmpty) return;
    final pl = await playlists.create(name);
    await playlists.setTracks(pl.id, queue.tracks);
  }

  /// 导出/导入歌单备份（含曲目详情）。
  Map<String, dynamic> exportPlaylists() => playlists.exportAll();
  Future<int> importPlaylists(Map<String, dynamic> data) =>
      playlists.importAll(data, merge: true);

  /// 导出全部偏好（音量、EQ、代理、歌词样式、扫描目录等）。
  Map<String, dynamic> exportPreferences() => storage.exportBox('mymusic_prefs');

  /// 导入偏好。部分偏好在内存中缓存，导入后需重启应用生效。
  Future<void> importPreferences(Map<String, dynamic> data) async {
    await storage.importBox('mymusic_prefs', data);
  }

  /// 按容量（MB）与时间（天）两个维度清理缓存。
  Future<int> evictCacheByAge(int days) =>
      audioCache.evictOlderThan(Duration(days: days));

  /// 从 M3U/M3U8 导入歌单。仅导入指向本地真实文件的条目；
  /// 网络 URL 条目因缺少音源解析能力而跳过（返回跳过数），不制造假可播项。
  Future<(int imported, int skipped)> importM3uPlaylist(
    String filePath,
    String name,
  ) async {
    final lines = await File(filePath).readAsLines();
    final tracks = <Track>[];
    var skipped = 0;
    String? pendingTitle;
    int? pendingDuration;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final body = line.substring(8);
        final parts = body.split(',');
        if (parts.length >= 2) pendingTitle = parts.sublist(1).join(',');
        final dur = int.tryParse(parts.first.split(':').first);
        if (dur != null) pendingDuration = dur;
        continue;
      }
      if (line.startsWith('#')) continue;
      final file = File(line);
      if (file.existsSync()) {
        final stat = await file.stat();
        final id = LocalLibraryService.stableFileId(line, stat.size);
        tracks.add(
          Track.local(
            id: id,
            title: pendingTitle ?? file.uri.pathSegments.last,
            path: line,
            duration: Duration(seconds: pendingDuration ?? 0),
          ),
        );
      } else {
        skipped++; // 网络 URL 或失效路径
      }
      pendingTitle = null;
      pendingDuration = null;
    }
    if (tracks.isEmpty) return (0, skipped);
    final pl = await playlists.create(name);
    await playlists.setTracks(pl.id, tracks);
    // 同步进本地曲库索引，确保导入后可播放。
    await library.scanDirectory(File(tracks.first.playableUrl!).parent.path);
    await persistLibrary();
    return (tracks.length, skipped);
  }

  /// 手动下载歌曲到缓存：解析播放地址后下载。
  Future<String?> downloadTrack(Track track) async {
    final playable = await recovery.resolvePlayable(track);
    if (playable == null) return null;
    return cachePlayable(track, playable.url, playable.headers);
  }

  /// 把已解析的播放地址落盘（下载按钮与自动缓存共用）。
  Future<String?> cachePlayable(
    Track track,
    String url,
    Map<String, String> headers,
  ) async {
    final path = await audioCache.cacheUrl(track.id, url, headers: headers);
    if (path != null) {
      await audioCache.enforceLimit(await prefs.cacheLimitMb());
    }
    return path;
  }

  /// 播放后自动缓存：读开关，异步下载不阻塞播放，失败静默（不打扰用户）。
  Future<void> _maybeAutoCache(
    Track track,
    String url,
    Map<String, String> headers,
  ) async {
    try {
      if (!await prefs.autoCache()) return;
      if (audioCache.isCached(track.id)) return;
      await cachePlayable(track, url, headers);
    } catch (_) {
      // 自动缓存是增强功能，失败不应影响播放。
    }
  }

  /// 字体缩放：UI 层监听此值实时重建主题。
  final ValueNotifier<double> fontScale = ValueNotifier<double>(1.0);

  Future<void> setFontScale(double scale) async {
    final clamped = scale.clamp(0.85, 1.3);
    fontScale.value = clamped;
    await prefs.setFontScale(clamped);
  }

  double _speed = 1.0;
  double get currentSpeed => _speed;

  /// 在线音质首选（默认高音质）。取流按「首选 → 逐级降级」顺序尝试。
  TrackQuality _preferredQuality = TrackQuality.high;
  TrackQuality get preferredQuality => _preferredQuality;

  /// 降级链：首选在前，其余按无损→高→标准→省流排列；去重且不含 unknown。
  List<TrackQuality> _qualityOrder() {
    const fallback = [
      TrackQuality.lossless,
      TrackQuality.high,
      TrackQuality.medium,
      TrackQuality.low,
    ];
    return [
      _preferredQuality,
      ...fallback.where((q) => q != _preferredQuality),
    ];
  }

  Future<void> setPreferredQuality(TrackQuality quality) async {
    if (quality == TrackQuality.unknown) return;
    _preferredQuality = quality;
    await prefs.setPreferredQuality(quality);
  }

  Future<void> setSpeed(double speed) async {
    _speed = speed;
    await playback.setSpeed(speed);
    await prefs.setPlaybackSpeed(speed);
    if (_initialized) mediaSession.setSpeed(speed);
    _scheduleSnapshotSave();
  }

  /// 切换播放引擎。切换期间保留当前曲目与进度，并在成功后恢复播放。
  Future<void> switchPlaybackEngine(String engineId) async {
    final wasPlaying = playback.state == PlaybackState.playing;
    final current = queue.current;
    final position = playback.position;
    await playback.stop();

    try {
      if (engineId == 'mpv') {
        final engine = MpvPlaybackEngine();
        await playback.switchEngine(engine);
        mpvEngine = engine;
        await engine.setEqualizer(_eqGains);
      } else {
        await playback.switchEngine(AudioplayersEngine());
        mpvEngine = null;
      }
    } catch (e) {
      // mpv 初始化失败必须回落到稳定引擎，不允许把用户留在无声状态。
      if (engineId == 'mpv') {
        await playback.switchEngine(AudioplayersEngine());
        mpvEngine = null;
      }
      rethrow;
    }

    await playback.setVolume(playback.volume);
    await playback.setSpeed(_speed);
    await prefs.setPlaybackEngine(playbackEngineId);
    if (current != null && wasPlaying) {
      await playback.play();
      if (position > Duration.zero) await playback.seek(position);
    }
  }

  Future<void> setEqualizer(List<double> gains) async {
    _eqGains
      ..clear()
      ..addAll(gains.take(10).map((g) => g.clamp(-12.0, 12.0)));
    await prefs.setEqualizerGains(_eqGains);
    await mpvEngine?.setEqualizer(_eqGains);
  }

  /// 桌面歌词样式：持久化并实时下发到歌词窗口。
  Future<void> setLyricStyle({
    required double fontSize,
    required int color,
    required double opacity,
  }) async {
    await prefs.setLyricFontSize(fontSize);
    await prefs.setLyricColor(color);
    await prefs.setLyricOpacity(opacity.clamp(0.2, 1.0));
    await desktopLyrics.setStyle(
      fontSize: fontSize,
      color: color,
      opacity: opacity,
    );
  }

  /// 注册与落雪客户端同层的内置平台搜索能力。
  Future<void> _registerBuiltinSearchSources() async {
    for (final platform in BuiltinPlatformSearchSource.supportedPlatforms) {
      final id = 'builtin:$platform';
      if (pluginManager.get(id) != null) continue;
      try {
        await pluginHost.register(
          BuiltinPlatformSearchSource(platform: platform),
          priority: 10,
        );
      } catch (_) {
        // 单个平台接口不可用不影响其它平台与本地曲库。
      }
    }
  }

  /// 从仓库重建所有用户导入且启用的音源插件。
  Future<void> _reloadSources() async {
    for (final entry in pluginHost.plugins.toList()) {
      if (entry.id.startsWith('builtin:')) continue;
      await pluginHost.unregister(entry.id);
    }
    for (final record in sources.records) {
      if (!record.enabled) continue;
      try {
        final source = _buildSource(record);
        if (source != null) {
          await pluginHost.register(source);
        }
      } catch (_) {
        // 单个音源加载失败不影响其它音源与本地曲库。
      }
    }
  }

  MusicSource? _buildSource(SourceRecord record) {
    switch (record.kind) {
      case 'yaml':
        final config = DeclarativeConfig.fromYaml(record.content);
        if (config.id.isEmpty || config.baseUrl.isEmpty) return null;
        // 插件 id 必须用 record.id（yaml:xxx），与注册/删除/停用保持一致；
        // 此前用 declarative:xxx 导致删除/停用无效、永远提示加载失败。
        return DeclarativeSource(
          config: config,
          network: network,
          pluginId: record.id,
        );
      case 'mf':
      case 'lx':
        return JsMusicSource(
          id: record.id,
          displayName: record.name,
          kind: record.kind,
          scriptSource: record.content,
        );
      default:
        return null;
    }
  }

  /// 添加并立即注册一个音源。
  /// 重复导入同名音源时先替换旧的插件实例，避免 id 冲突导致“导入成功却不可用”。
  Future<void> addSource(SourceRecord record) async {
    await sources.add(record);
    if (!record.enabled) {
      await pluginHost.unregister(record.id);
      return;
    }
    final source = _buildSource(record);
    if (source == null) return;
    if (pluginManager.get(record.id) != null) {
      await pluginHost.replace(record.id, source);
    } else {
      await pluginHost.register(source);
    }
  }

  /// 删除一个音源并卸载。
  Future<void> removeSource(String id) async {
    await sources.remove(id);
    await pluginHost.unregister(id);
  }

  /// 启用 / 停用音源。
  Future<void> setSourceEnabled(String id, bool enabled) async {
    await sources.setEnabled(id, enabled);
    if (enabled) {
      final record = sources.records.firstWhere((r) => r.id == id);
      final source = _buildSource(record);
      if (source == null) return;
      if (pluginManager.get(id) != null) {
        await pluginHost.replace(id, source);
      } else {
        await pluginHost.register(source);
      }
    } else {
      await pluginHost.unregister(id);
    }
  }

  /// 保存曲库到存储（含本地同名歌词）。
  Future<void> persistLibrary() async {
    final tracks = library.exportTracks();
    await storage.clear('mymusic_tracks');
    for (var i = 0; i < tracks.length; i++) {
      await storage.put('mymusic_tracks', 'track_$i', tracks[i]);
    }
    await storage.clear('mymusic_lyrics');
    for (final entry in library.localLyrics.entries) {
      await storage.put('mymusic_lyrics', entry.key, entry.value);
      lyric.cacheRaw(entry.key, entry.value);
    }
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    await savePlaybackSnapshot();
    await _queueChangeSub?.cancel();
    _snapshotDebounce?.cancel();
    await desktopLyrics.dispose();
    await networkMonitor.dispose();
    sleepTimer.dispose();
    playStats.dispose();
    await hotkeys.dispose();
    await mediaSession.dispose();
    await playback.dispose();
    audioCache.dispose();
    await pluginHost.dispose();
    await network.dispose();
    await storage.dispose();
    eventBus.dispose();
    queue.dispose();
    fontScale.dispose();
    _initialized = false;
  }
}
