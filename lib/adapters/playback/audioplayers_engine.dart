import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';

import '../../contracts/playback_engine.dart';

/// 基于 audioplayers 的默认播放引擎。
/// 所有底层回调在此翻译成标准 PlaybackState / ProgressEvent / AppError。
class AudioplayersEngine extends PlaybackEngine {
  final AudioPlayer _player;

  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  final StreamController<ProgressEvent> _progressController =
      StreamController<ProgressEvent>.broadcast();
  final StreamController<AppError> _errorController =
      StreamController<AppError>.broadcast();

  StreamSubscription? _stateSub;
  StreamSubscription? _positionSub;
  StreamSubscription? _durationSub;
  StreamSubscription? _completeSub;

  PlaybackState _state = PlaybackState.idle;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  /// 播放意图时间戳：play() 之后的一小段时间内忽略底层迟到的 stopped 事件。
  /// audioplayers 在切歌时会先 stop 旧源再 play 新源，若 stopped 回调晚于 playing
  /// 到达，就会把状态覆盖成 stopped —— 表现为「进度在跑但按钮是▶」。
  DateTime? _playIntentAt;

  AudioplayersEngine({AudioPlayer? player}) : _player = player ?? AudioPlayer();

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'playback.audioplayers',
    name: 'Audioplayers Engine',
    version: '1.0.0',
    capabilities: {'playback'},
  );

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {
    _stateSub = _player.onPlayerStateChanged.listen((event) {
      final mapped = _mapState(event);
      // 抑制切歌噪声：刚发起 play() 的 600ms 内，底层可能补发上一首的 stopped。
      // 此时若进度正在推进，说明音频实际在播放，忽略这个迟到的 stopped/paused。
      if (shouldIgnoreLateStop(
        mapped: mapped,
        intentAt: _playIntentAt,
        now: DateTime.now(),
        position: _position,
      )) {
        return;
      }
      _state = mapped;
      _stateController.add(_state);
    });
    _positionSub = _player.onPositionChanged.listen((position) {
      _position = position;
      _progressController.add(
        ProgressEvent(position: position, duration: _duration),
      );
    });
    _durationSub = _player.onDurationChanged.listen((duration) {
      _duration = duration;
      _progressController.add(
        ProgressEvent(position: _position, duration: duration),
      );
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      _state = PlaybackState.completed;
      _stateController.add(_state);
    });
    await _player.setReleaseMode(ReleaseMode.stop);
  }

  /// 切歌后的宽限窗口内，底层补发的 stopped/paused 且进度已推进，视为噪声丢弃。
  /// 这修复「进度在跑但播放按钮显示▶」的状态错乱。
  static bool shouldIgnoreLateStop({
    required PlaybackState mapped,
    required DateTime? intentAt,
    required DateTime now,
    required Duration position,
  }) {
    if (intentAt == null) return false;
    if (now.difference(intentAt) >= const Duration(milliseconds: 600)) {
      return false;
    }
    return (mapped == PlaybackState.stopped || mapped == PlaybackState.paused) &&
        position > Duration.zero;
  }

  PlaybackState _mapState(PlayerState state) => switch (state) {
    PlayerState.playing => PlaybackState.playing,
    PlayerState.paused => PlaybackState.paused,
    PlayerState.stopped => PlaybackState.stopped,
    PlayerState.completed => PlaybackState.completed,
    PlayerState.disposed => PlaybackState.stopped,
  };

  @override
  Future<void> onDispose() async {
    await _stateSub?.cancel();
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _completeSub?.cancel();
    await _player.dispose();
    await _stateController.close();
    await _progressController.close();
    await _errorController.close();
  }

  @override
  Stream<PlaybackState> get stateStream => _stateController.stream;

  @override
  Stream<ProgressEvent> get progressStream => _progressController.stream;

  @override
  Stream<AppError> get errorStream => _errorController.stream;

  @override
  PlaybackState get currentState => _state;

  @override
  Duration get position => _position;

  @override
  Duration get duration => _duration;

  @override
  Future<void> play(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    try {
      _state = PlaybackState.loading;
      _stateController.add(_state);
      _position = Duration.zero;
      _duration = Duration.zero;
      _playIntentAt = DateTime.now();
      _progressController.add(
        ProgressEvent(position: _position, duration: _duration),
      );

      // 关键：本地绝对路径必须用 DeviceFileSource，用 UrlSource 会被当成网络 URL
      // 导致播放失败、进度恒为 0。判定依据：Windows 盘符 / 分隔符，或实际存在的本地文件。
      final isLocalPath = _isLocalPath(url);
      // audioplayers 6.x 的 UrlSource 不支持自定义请求头（防盗链），
      // 这是默认引擎的能力边界；需要 header 的音源可切换到 libmpv 实现。
      final Source source = isLocalPath
          ? DeviceFileSource(url)
          : UrlSource(url);

      await _player.play(source);
      // play() 成功即认为进入播放态，主动发布，不依赖底层 onPlayerStateChanged
      // （该事件在 Windows 上可能延迟、漏发或被切歌噪声覆盖）。
      _state = PlaybackState.playing;
      _stateController.add(_state);
    } catch (e) {
      final error = AppError(
        AppErrorCode.decodeError,
        '播放失败: $e${headers.isNotEmpty ? '（该音源需要自定义请求头，当前引擎不支持）' : ''}',
      );
      _state = PlaybackState.error;
      _stateController.add(_state);
      _errorController.add(error);
    }
  }

  bool _isLocalPath(String url) {
    if (url.startsWith('file://')) return true;
    // Windows: C:\... 或 C:/...；POSIX: /...
    if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url)) return true;
    if (url.startsWith('/')) return true;
    // 兜底：相对路径且本地真实存在
    try {
      return File(url).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> pause() {
    _playIntentAt = null;
    return _player.pause();
  }

  @override
  Future<void> resume() {
    _playIntentAt = null;
    return _player.resume();
  }

  @override
  Future<void> stop() async {
    _playIntentAt = null;
    _position = Duration.zero;
    _progressController.add(
      ProgressEvent(position: Duration.zero, duration: _duration),
    );
    await _player.stop();
    _state = PlaybackState.stopped;
    _stateController.add(_state);
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume(volume.clamp(0.0, 1.0));

  @override
  Future<void> setSpeed(double speed) => _player.setPlaybackRate(speed);
}
