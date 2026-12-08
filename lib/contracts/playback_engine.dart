import 'dart:async';

import 'errors.dart';
export 'errors.dart';
import 'plugin_lifecycle.dart';
export 'plugin_lifecycle.dart';

/// 播放引擎接口：主程序只认此接口，不绑定 audioplayers 或 libmpv。
/// 每个实现必须把底层回调翻译为标准 PlaybackState / ProgressEvent / AppError。
abstract class PlaybackEngine extends PluginLifecycle {
  @override
  PluginMeta get meta;

  /// 统一状态流。实现方保证状态收敛到 PlaybackState 枚举。
  Stream<PlaybackState> get stateStream;

  /// 统一进度流。
  Stream<ProgressEvent> get progressStream;

  /// 统一错误流。
  Stream<AppError> get errorStream;

  PlaybackState get currentState;
  Duration get position;
  Duration get duration;

  Future<void> play(String url, {Map<String, String> headers = const {}});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);
}
