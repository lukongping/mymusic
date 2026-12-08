import 'dart:async';

import 'package:mpv_audio_kit/mpv_audio_kit.dart' as mpv;

import '../../contracts/playback_engine.dart';

/// 基于 libmpv 的播放引擎实现。
///
/// 相比 audioplayers：支持自定义 header（防盗链）、真 EQ、音频输出设备选择、
/// 缓冲状态与流中断恢复。通过 PlaybackEngine 契约接入，主程序无感知。
class MpvPlaybackEngine extends PlaybackEngine {
  mpv.Player? _player;
  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  final StreamController<ProgressEvent> _progressController =
      StreamController<ProgressEvent>.broadcast();
  final StreamController<AppError> _errorController =
      StreamController<AppError>.broadcast();
  final List<StreamSubscription> _subs = [];
  PlaybackState _state = PlaybackState.idle;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _buffered = 0.0;
  bool _disposed = false;

  /// 网络流超时。mpv 底层 network-timeout，防止流中断后无限等待。
  static const Duration networkTimeout = Duration(seconds: 20);

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'engine.mpv',
    name: 'libmpv 引擎',
    version: '1.0.0',
    capabilities: {'playUrl', 'headers', 'equalizer', 'audioDevice', 'speed'},
  );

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

  /// 底层 Player（供 EQ / 设备选择等扩展能力使用）。
  mpv.Player? get rawPlayer => _player;

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {
    if (_player != null) return;
    mpv.MpvAudioKit.ensureInitialized();
    final player = mpv.Player();
    _player = player;

    // 设置网络超时与缓冲：流中断/卡顿不会无限 loading。
    try {
      await player.setNetworkTimeout(networkTimeout);
      await player.setCache(
        player.state.settings.cache.copyWith(
          secs: const Duration(seconds: 30),
        ),
      );
    } catch (_) {
      // 老版本 mpv 不支持时静默降级，不影响播放主链路。
    }

    // 缓冲百分比 → ProgressEvent.buffered，UI 可显示真实缓冲进度。
    _subs.add(
      player.stream.bufferingPercentage.listen((pct) {
        _buffered = pct.clamp(0.0, 1.0);
        _emitProgress();
      }),
    );
    _subs.add(
      player.stream.buffering.listen((buffering) {
        // 缓冲中先进入 loading；缓冲结束且正在播放则回到 playing。
        if (buffering && _state == PlaybackState.playing) {
          _setState(PlaybackState.loading);
        } else if (!buffering && _state == PlaybackState.loading) {
          _setState(PlaybackState.playing);
        }
      }),
    );

    _subs.add(
      player.stream.playing.listen((playing) {
        _setState(playing ? PlaybackState.playing : PlaybackState.paused);
      }),
    );
    _subs.add(
      player.stream.position.listen((pos) {
        _position = pos;
        _emitProgress();
      }),
    );
    _subs.add(
      player.stream.duration.listen((dur) {
        _duration = dur;
        _emitProgress();
      }),
    );
    _subs.add(
      player.stream.completed.listen((done) {
        if (done) _setState(PlaybackState.completed);
      }),
    );
    _subs.add(
      player.stream.error.listen((error) {
        _errorController.add(
          AppError(AppErrorCode.decodeError, error.toString()),
        );
        _setState(PlaybackState.error);
      }),
    );
  }

  void _setState(PlaybackState state) {
    if (_state == state) return;
    _state = state;
    if (!_stateController.isClosed) _stateController.add(state);
  }

  void _emitProgress() {
    if (_progressController.isClosed) return;
    _progressController.add(
      ProgressEvent(
        position: _position,
        duration: _duration,
        buffered: _buffered,
      ),
    );
  }

  /// 把路径/URL 转成 mpv 可加载的 URI。
  String _toUri(String url) {
    if (url.contains('://')) return url;
    return Uri.file(url).toString();
  }

  @override
  Future<void> play(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final player = _player;
    if (player == null) return;
    _setState(PlaybackState.loading);
    try {
      final media = mpv.Media(
        _toUri(url),
        httpHeaders: headers.isEmpty ? null : headers,
      );
      await player.open(media);
      await player.play();
      _setState(PlaybackState.playing);
      _fadeIn(); // 短淡入，不阻塞播放主链路
    } catch (e) {
      _errorController.add(AppError(AppErrorCode.decodeError, e.toString()));
      _setState(PlaybackState.error);
    }
  }

  @override
  Future<void> pause() async => _player?.pause();

  @override
  Future<void> resume() async => _player?.play();

  @override
  Future<void> stop() async {
    await _player?.stop();
    _position = Duration.zero;
    _setState(PlaybackState.stopped);
  }

  @override
  Future<void> seek(Duration position) async =>
      _player?.seek(position, exact: true);

  double _targetVolume = 1.0;

  @override
  Future<void> setVolume(double volume) async {
    _fadeToken++; // 用户主动调音量：中断淡入，避免被渐变覆盖。
    _targetVolume = volume.clamp(0.0, 1.0);
    await _player?.setVolume(_targetVolume * 100);
  }

  /// 播放开始后的短淡入（300ms），从 40% 渐变到目标音量。
  /// 使用独立令牌防止淡入期间用户调音量被打断。
  int _fadeToken = 0;
  Future<void> _fadeIn() async {
    final token = ++_fadeToken;
    final target = _targetVolume;
    for (var i = 1; i <= 5; i++) {
      if (token != _fadeToken || _disposed) return;
      await _player?.setVolume(target * (0.4 + 0.6 * i / 5) * 100);
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
  }

  @override
  Future<void> setSpeed(double speed) async => _player?.setRate(speed);

  /// 设置网络代理（FFmpeg/mpv 原生支持 http:// 与 socks5://）。
  /// 空串恢复直连。返回是否成功下发。
  Future<bool> setProxy(String url) async {
    final player = _player;
    if (player == null) return false;
    try {
      await player.setHttpProxy(url.trim());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 设置均衡器（10 段示例，传空列表关闭）。
  Future<void> setEqualizer(List<double> bandGainsDb) async {
    final player = _player;
    if (player == null) return;
    const frequencies = [
      31.0,
      62.0,
      125.0,
      250.0,
      500.0,
      1000.0,
      2000.0,
      4000.0,
      8000.0,
      16000.0,
    ];
    if (bandGainsDb.isEmpty) {
      await player.setAudioEffects(const <mpv.AudioEffect>[]);
      return;
    }
    final effects = <mpv.AudioEffect>[
      for (var i = 0; i < bandGainsDb.length && i < frequencies.length; i++)
        mpv.EqualizerEffect(frequency: frequencies[i], gain: bandGainsDb[i]),
    ];
    await player.setAudioEffects(effects);
  }

  /// 可用音频输出设备（供设置页选择）。
  List<mpv.Device> get audioDevices =>
      _player?.state.output.audioDevices ?? const <mpv.Device>[];

  /// 选择音频输出设备。
  Future<void> setAudioDevice(mpv.Device device) async =>
      _player?.setAudioDevice(device);

  @override
  Future<void> onDispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _player?.dispose();
    _player = null;
    await _stateController.close();
    await _progressController.close();
    await _errorController.close();
  }
}
