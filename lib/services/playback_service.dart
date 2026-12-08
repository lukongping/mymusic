import 'dart:async';

import '../contracts/playback_engine.dart';
import '../core/playlist.dart';
import '../core/track.dart';
import '../domain/failure_recovery.dart';
import '../domain/playback_queue.dart';

/// 播放服务：能力层门面。
/// 主程序只认 PlaybackEngine 接口；切换引擎严格 initialize->替换->dispose。
/// 播放失败时按 FailureRecovery 记录并支持引擎降级重试。
class PlaybackService {
  final PlaybackQueue queue;
  final FailureRecovery recovery;

  PlaybackEngine? _engine;
  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  final StreamController<ProgressEvent> _progressController =
      StreamController<ProgressEvent>.broadcast();
  final StreamController<AppError> _errorController =
      StreamController<AppError>.broadcast();
  StreamSubscription? _stateSub;
  StreamSubscription? _progressSub;
  StreamSubscription? _errorSub;
  StreamSubscription<Track?>? _queueSub;

  PlaybackService({required this.queue, required this.recovery}) {
    _queueSub = queue.currentStream.listen(_onCurrentChanged);
  }

  PlaybackEngine? get engine => _engine;
  PlaybackState get state => _engine?.currentState ?? PlaybackState.idle;

  Stream<PlaybackState> get stateStream => _stateController.stream;
  Stream<ProgressEvent> get progressStream => _progressController.stream;
  Stream<AppError> get errorStream => _errorController.stream;

  /// 切换播放引擎：新实例初始化成功后才替换，旧实例随后 dispose。
  /// 杜绝双播放器并存与资源泄漏。
  Future<void> switchEngine(PlaybackEngine newEngine) async {
    await newEngine.initialize();
    final old = _engine;
    _engine = newEngine;
    _loadedTrackId = null; // 新引擎未加载任何曲目，强制下次 play 重新解析
    await old?.dispose();
    await _bindEngine(newEngine);
    _stateController.add(newEngine.currentState);
  }

  Future<void> _bindEngine(PlaybackEngine engine) async {
    await _stateSub?.cancel();
    await _progressSub?.cancel();
    await _errorSub?.cancel();
    _stateSub = engine.stateStream.listen((state) {
      _stateController.add(state);
      // 核心：一首歌自然播完后自动推进队列。此前没有任何地方订阅 completed，
      // 导致队列只能手动切歌，「连续播放」实际不可用。
      if (state == PlaybackState.completed) {
        _onCompleted();
      }
    });
    _progressSub = engine.progressStream.listen(_progressController.add);
    _errorSub = engine.errorStream.listen((error) {
      if (_engine != null) {
        recovery.reportPlaybackFailure(_engine!.meta.id, error);
      }
      // 播放失败自动重试：解码/网络类错误走「换源+换音质」重新解析。
      // 只有当前曲目确实是我们主动加载的才重试，避免噪音错误触发循环。
      _onEngineError(error);
      _errorController.add(error);
    });
  }

  /// 同一曲目连续播放失败的最大重试次数。
  static const int _maxPlayRetries = 2;
  int _playRetryCount = 0;
  String? _lastFailedTrackId;

  /// 引擎播放失败后的恢复：可重试错误 + 当前曲目 + 未超限 → 重新解析播放。
  /// 重新解析会自动走 FailureRecovery 的「备选音质→备选音源」链。
  Future<void> _onEngineError(AppError error) async {
    final track = queue.current;
    if (track == null || _engine == null) return;
    if (track.origin == TrackOrigin.local) return; // 本地文件失败重试无意义
    if (!error.isRetryable) {
      await _failAndStop(error);
      return;
    }
    // 同一曲目才累计；换歌后重置，避免上一首的失败次数拖累新歌。
    if (_lastFailedTrackId != track.id) {
      _lastFailedTrackId = track.id;
      _playRetryCount = 0;
    }
    if (_playRetryCount >= _maxPlayRetries) {
      await _failAndStop(
        AppError(
          AppErrorCode.noSourceAvailable,
          '「${track.title}」连续 $_maxPlayRetries 次播放失败，已停止。可切换引擎或手动换源。',
          sourceId: track.sourceId,
        ),
      );
      return;
    }
    _playRetryCount++;
    final epoch = _loadEpoch;
    // 短暂退避，避免上游抖动时立刻重试仍然失败。
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (epoch != _loadEpoch || queue.current?.id != track.id) return;

    _stateController.add(PlaybackState.loading);
    final playable = await recovery.resolvePlayable(
      track,
      shouldCancel: () => epoch != _loadEpoch || queue.current?.id != track.id,
    );
    if (epoch != _loadEpoch || queue.current?.id != track.id) return;
    if (playable == null) {
      await _failAndStop(
        AppError(
          AppErrorCode.noSourceAvailable,
          '「${track.title}」所有备选音质与音源均失败。',
          sourceId: track.sourceId,
        ),
      );
      return;
    }
    await _engine!.play(playable.url, headers: playable.headers);
    if (_engine!.currentState != PlaybackState.error) {
      _loadedTrackId = track.id;
      onPlaybackStarted?.call(track, playable.url, playable.headers);
    }
  }

  /// 当前曲目变化后是否应自动出声。
  /// - play() 显式点歌：true
  /// - 播完自动续播：true
  /// - next()/previous() 切歌：取决于切歌前是否在播放（暂停态切歌只换曲目不出声）
  bool _autoPlayOnTrackChange = true;

  /// 引擎报告 completed 后推进队列。
  Future<void> _onCompleted() async {
    if (_engine == null) return;
    if (suspendAutoAdvance) {
      await _engine!.stop();
      _stateController.add(PlaybackState.stopped);
      return;
    }
    if (queue.tracks.isEmpty) {
      await _engine!.stop();
      return;
    }
    // 单曲循环：原地 seek 到开头重播，不重新解析 URL。
    if (queue.mode == QueueMode.loopOne) {
      await seek(Duration.zero);
      await resume();
      return;
    }
    _autoPlayOnTrackChange = true;
    final changed = await queue.next();
    if (!changed) {
      // 顺序模式且已是最后一首：自然结束，停止引擎（不重播当前曲）。
      await _engine!.stop();
      _stateController.add(PlaybackState.stopped);
    }
    // changed=true 时 queue.next() 已 emitCurrent -> _onCurrentChanged 自动播放。
  }

  /// 缓存解析器：优先返回本地缓存路径（离线模式必需）。
  /// 由能力层注入，避免 domain/service 依赖具体缓存实现。
  String? Function(Track track)? cacheResolver;

  /// 播放开始回调：解析到可播放地址并交给引擎后触发。
  /// 用于「自动缓存」等副作用，避免 service 依赖具体缓存实现。
  void Function(Track track, String url, Map<String, String> headers)?
  onPlaybackStarted;

  /// 离线模式：为 true 且无缓存时拒绝联网播放。
  bool offlineMode = false;

  /// 挂起自动播放：恢复队列快照期间置 true，避免重启即自动出声。
  bool suspendAutoPlay = false;

  /// 挂起自动续播：睡眠定时「播完当前曲」模式下置 true，
  /// 使 completed 后停止而不是切下一曲。
  bool suspendAutoAdvance = false;

  /// 待恢复的播放进度：用户下次点击播放时 seek 到此位置。
  Duration? pendingResumePosition;

  /// 引擎当前实际加载的曲目 ID。用于区分「暂停后继续」与「已换歌但未加载」，
  /// 避免点新歌时误 resume 上一首。
  String? _loadedTrackId;

  /// 正在解析中的曲目 ID，防止 setList 触发的自动解析与 play() 重复解析同一首。
  String? _loadingTrackId;

  /// 取消令牌：用户暂停/切歌时递增，使进行中的异步解析在返回后被丢弃，
  /// 避免「已经点了暂停，解析完成后又把歌播起来」。
  int _loadEpoch = 0;

  /// 解析失败时彻底停止播放并清理状态，杜绝「报错了旧曲还在播、进度还在跑、
  /// 按钮图标各跑各的」错乱。UI 会收到 stopped，按钮回到正确的▶待播放态。
  Future<void> _failAndStop(AppError error) async {
    _loadedTrackId = null;
    await _engine?.stop();
    _stateController.add(PlaybackState.stopped);
    _errorController.add(error);
  }

  Future<void> _onCurrentChanged(Track? track, {bool forcePlay = false}) async {
    if (track == null || _engine == null || suspendAutoPlay) return;

    // 暂停/停止状态下由 next/previous 引起的切歌：只更新「当前曲目」供 UI 显示，
    // 不解析、不出声。用户显式点播放时 play() 会以 forcePlay=true 重新走这里。
    if (!forcePlay && !_autoPlayOnTrackChange) {
      _loadEpoch++; // 作废任何进行中的解析
      _loadingTrackId = null;
      _loadedTrackId = null;
      _stateController.add(PlaybackState.stopped);
      return;
    }

    if (_loadingTrackId == track.id) return;
    final epoch = _loadEpoch;
    _loadingTrackId = track.id;
    // 每次开始解析先让引擎进入 loading，UI 才有正确的 spinner 与「可点停」态。
    _stateController.add(PlaybackState.loading);
    try {
      // 缓存优先 / 离线模式：命中缓存则直接播放本地文件。
      final cached = cacheResolver?.call(track);
      if (cached != null) {
        if (epoch != _loadEpoch || queue.current?.id != track.id) return;
        await _engine!.play(cached);
        _loadedTrackId = track.id;
        return;
      }
      if (offlineMode && track.origin != TrackOrigin.local) {
        if (epoch != _loadEpoch || queue.current?.id != track.id) return;
        await _failAndStop(
          AppError(AppErrorCode.networkError, '离线模式下该歌曲未缓存，无法播放'),
        );
        return;
      }

      final playable = await recovery.resolvePlayable(
        track,
        shouldCancel: () => epoch != _loadEpoch || queue.current?.id != track.id,
      );
      // 解析期间用户可能已暂停或切歌，此时丢弃结果，绝不把歌又播起来。
      if (epoch != _loadEpoch || queue.current?.id != track.id) return;
      if (playable == null) {
        await _failAndStop(
          AppError(
            AppErrorCode.pluginNotFound,
            track.origin == TrackOrigin.online
                ? '没有可用音源能解析「${track.title}」。'
                      '请导入并启用落雪 LX / MusicFree 脚本，或换一首本地歌曲。'
                : '无法读取本地文件：${track.playableUrl ?? '未知路径'}',
            sourceId: track.sourceId,
          ),
        );
        return;
      }
      await _engine!.play(playable.url, headers: playable.headers);
      // 引擎可能吞掉解码/网络异常只把自身置为 error（audioplayers 就是如此），
      // 此时不能标记「已加载」，否则下次点播放状态判断错乱。
      if (_engine!.currentState == PlaybackState.error) {
        _loadedTrackId = null;
        return;
      }
      _loadedTrackId = track.id;
      // 播放成功：重置失败重试计数，避免历史失败累积影响后续故障。
      _playRetryCount = 0;
      _lastFailedTrackId = null;
      // 副作用：通知能力层做自动缓存（开关与容量判断在能力层）。
      onPlaybackStarted?.call(track, playable.url, playable.headers);
    } finally {
      if (_loadingTrackId == track.id) _loadingTrackId = null;
    }
  }

  Future<void> play() async {
    final current = queue.current;
    if (current == null || _engine == null) return;

    // 关键：队列当前曲目与引擎已加载曲目不一致时，必须重新解析新歌，
    // 绝不能 resume —— resume 会继续播放上一首（点搜索结果却响旧曲的根因）。
    if (_loadedTrackId != current.id) {
      // setList 已同步触发 currentStream 解析；若同一首正在解析则交给它完成，
      // 避免重复解析与重复网络请求。
      if (_loadingTrackId == current.id) {
        _autoPlayOnTrackChange = true;
        _applyPendingResume();
        return;
      }
      await _onCurrentChanged(current, forcePlay: true);
      _applyPendingResume();
      return;
    }

    final state = _engine!.currentState;
    // 暂停态且就是当前曲目，点击播放应继续，不重新解析从头播放。
    if (state == PlaybackState.playing || state == PlaybackState.loading) {
      return;
    }
    if (state == PlaybackState.paused) {
      await _engine!.resume();
      _applyPendingResume();
      return;
    }
    await _onCurrentChanged(current, forcePlay: true);
    _applyPendingResume();
  }

  /// 应用待恢复进度：等首个带时长的进度事件后 seek，确保解码器已就绪。
  /// 绑定曲目 id：恢复期间若用户切歌，旧进度不会错误地 seek 到新曲目上。
  void _applyPendingResume() {
    final resume = pendingResumePosition;
    if (resume == null || resume <= Duration.zero) return;
    pendingResumePosition = null;
    final boundTrackId = queue.current?.id;
    StreamSubscription<ProgressEvent>? sub;
    sub = progressStream.listen((event) {
      if (queue.current?.id != boundTrackId) {
        sub?.cancel(); // 曲目已变，丢弃这次恢复
        return;
      }
      if (event.duration > Duration.zero) {
        seek(resume);
        sub?.cancel();
      }
    });
    Timer(const Duration(seconds: 5), () => sub?.cancel());
  }

  Future<void> pause() async {
    final engine = _engine;
    if (engine == null) return;
    // 加载中点暂停：解析可能长时间不返回（网络慢/脚本卡死），此时底层 pause
    // 不会改变状态，UI 会永远卡在 spinner。主动收敛到 stopped 并取消加载标记。
    if (engine.currentState == PlaybackState.loading) {
      _loadEpoch++;
      _loadingTrackId = null;
      _loadedTrackId = null;
      await engine.stop();
      _stateController.add(PlaybackState.stopped);
      return;
    }
    await engine.pause();
  }
  Future<void> resume() => _engine?.resume() ?? Future.value();
  Future<void> stop() => _engine?.stop() ?? Future.value();
  Future<void> seek(Duration position) =>
      _engine?.seek(position) ?? Future.value();

  /// 当前音量（服务层缓存，供 UI / 全局快捷键读取）。
  double get volume => _volume;

  double _volume = 1.0;

  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    await (_engine?.setVolume(_volume) ?? Future.value());
  }

  Future<void> setSpeed(double speed) =>
      _engine?.setSpeed(speed) ?? Future.value();

  /// 当前播放进度快照（用于退出时保存）。
  Duration get position => _engine?.position ?? Duration.zero;

  /// 切歌：仅当切歌前处于播放态（playing/completed/loading）时，新曲目才自动出声。
  /// 暂停/停止态切歌只更新当前曲目，保持暂停，用户需显式点播放。
  Future<void> next() async {
    _autoPlayOnTrackChange = _isActiveState(_engine?.currentState);
    await queue.next();
  }

  Future<void> previous() async {
    _autoPlayOnTrackChange = _isActiveState(_engine?.currentState);
    await queue.previous();
  }

  static bool _isActiveState(PlaybackState? state) =>
      state == PlaybackState.playing ||
      state == PlaybackState.completed ||
      state == PlaybackState.loading;

  Future<void> dispose() async {
    await _queueSub?.cancel();
    await _stateSub?.cancel();
    await _progressSub?.cancel();
    await _errorSub?.cancel();
    await _engine?.dispose();
    await _stateController.close();
    await _progressController.close();
    await _errorController.close();
  }
}
