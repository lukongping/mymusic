import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/contracts/playback_engine.dart';
import 'package:mymusic/core/playlist.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/event_bus.dart';
import 'package:mymusic/domain/failure_recovery.dart';
import 'package:mymusic/domain/playback_queue.dart';
import 'package:mymusic/domain/plugin_manager.dart';
import 'package:mymusic/services/playback_service.dart';

/// 假引擎：记录 play/resume 调用及其 URL，用于验证「点新歌不 resume 旧曲」。
class _FakeEngine implements PlaybackEngine {
  final List<String> playedUrls = [];
  int resumeCount = 0;
  int stopCount = 0;
  PlaybackState _state = PlaybackState.idle;

  final _stateCtrl = StreamController<PlaybackState>.broadcast();
  final _progressCtrl = StreamController<ProgressEvent>.broadcast();
  final _errorCtrl = StreamController<AppError>.broadcast();

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'fake',
    name: 'Fake',
    version: '1.0.0',
    capabilities: {},
  );
  @override
  Stream<PlaybackState> get stateStream => _stateCtrl.stream;
  @override
  Stream<ProgressEvent> get progressStream => _progressCtrl.stream;
  @override
  Stream<AppError> get errorStream => _errorCtrl.stream;
  @override
  PlaybackState get currentState => _state;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => Duration.zero;
  bool _initialized = false;
  @override
  bool get isInitialized => _initialized;
  @override
  Future<void> initialize() async {
    await onInitialize();
    _initialized = true;
  }
  @override
  Future<void> dispose() async {
    await onDispose();
    _initialized = false;
  }
  @override
  Future<void> onInitialize() async {}
  @override
  Future<void> onDispose() async {}
  @override
  String? validate() => null;

  @override
  Future<void> play(String url, {Map<String, String> headers = const {}}) async {
    playedUrls.add(url);
    _state = PlaybackState.playing;
    _stateCtrl.add(_state);
  }

  @override
  Future<void> pause() async {
    _state = PlaybackState.paused;
    _stateCtrl.add(_state);
  }

  @override
  Future<void> resume() async {
    resumeCount++;
    _state = PlaybackState.playing;
    _stateCtrl.add(_state);
  }

  @override
  Future<void> stop() async {
    stopCount++;
    _state = PlaybackState.stopped;
    _stateCtrl.add(_state);
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async {}

  /// 模拟一首歌自然播放结束。
  void emitCompleted() {
    _state = PlaybackState.completed;
    _stateCtrl.add(_state);
  }
}

Track _local(String id, String title) => Track.local(
  id: id,
  title: title,
  path: '/tmp/$id.mp3',
);

void main() {
  late PlaybackQueue queue;
  late _FakeEngine engine;
  late PlaybackService service;
  late FailureRecovery recovery;

  setUp(() async {
    queue = PlaybackQueue();
    recovery = FailureRecovery(
      pluginManager: PluginManager(),
      eventBus: EventBus(),
    );
    service = PlaybackService(queue: queue, recovery: recovery);
    engine = _FakeEngine();
    await engine.initialize();
    await service.switchEngine(engine);
  });

  tearDown(() async {
    await service.dispose();
  });

  test('点新歌时重新解析并播放新曲，不 resume 上一首', () async {
    final a = _local('a', '旧歌');
    final b = _local('b', '新歌');

    // 先播放旧歌
    queue.setList([a, b], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1, reason: '应解析并播放旧歌一次');
    expect(engine.playedUrls.first, contains('a.mp3'));

    // 暂停旧歌
    await service.pause();

    // 点新歌：setList 与 play 组合（与搜索页/曲库页调用方式一致）
    queue.setList([a, b], startIndex: 1);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);

    expect(engine.resumeCount, 0, reason: '换歌后绝不能 resume 旧歌');
    expect(engine.playedUrls.length, 2, reason: '应解析并播放新歌一次');
    expect(engine.playedUrls.last, contains('b.mp3'), reason: '应播放选中的新歌');
  });

  test('在线曲目无音源可解析时，停止引擎并回到 stopped，不留旧曲在播', () async {
    // 先播放一首本地歌，制造「有声音、进度在跑」的状态
    final local = _local('local-1', '本地旧歌');
    queue.setList([local], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1);

    final states = <PlaybackState>[];
    final stateSub = service.stateStream.listen(states.add);

    // 切到一首在线歌，但没有任何 playUrl 音源 —— 解析必然失败
    final online = Track.online(
      sourceId: 'wy',
      rawId: '123',
      title: '搜到的在线歌',
    );
    queue.setList([online], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);

    expect(engine.stopCount, 1, reason: '解析失败必须停止引擎，不能让旧曲继续播');
    expect(
      states,
      contains(PlaybackState.stopped),
      reason: '失败后必须推送 stopped，UI 按钮才能回到待播放态',
    );
    expect(engine.playedUrls.length, 1, reason: '在线歌不应产生任何播放调用');
    await stateSub.cancel();
  });

  test('一首播完自动播放下一首（队列连续播放）', () async {
    final a = _local('a', '第一首');
    final b = _local('b', '第二首');
    queue.setList([a, b], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1);
    expect(engine.playedUrls.first, contains('a.mp3'));

    // 第一首自然结束
    engine.emitCompleted();
    for (var i = 0; i < 8; i++) {
      await Future.delayed(Duration.zero);
    }
    expect(
      engine.playedUrls.length,
      2,
      reason: '播完应自动切换到下一首并播放，不能停住',
    );
    expect(engine.playedUrls.last, contains('b.mp3'));
  });

  test('单曲循环播完后原地重播当前曲，不切歌', () async {
    final a = _local('a', '循环曲');
    final b = _local('b', '第二首');
    queue.mode = QueueMode.loopOne;
    queue.setList([a, b], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1);

    engine.emitCompleted();
    for (var i = 0; i < 8; i++) {
      await Future.delayed(Duration.zero);
    }
    expect(engine.playedUrls.length, 1, reason: '单曲循环不应重新解析播放');
    expect(queue.current?.id, a.id, reason: '单曲循环当前曲目不变');
  });

  test('暂停状态下点下一曲：只换曲目不自动出声', () async {
    final a = _local('a', '第一首');
    final b = _local('b', '第二首');
    queue.setList([a, b], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await service.pause();
    final before = engine.playedUrls.length;

    await service.next();
    for (var i = 0; i < 6; i++) {
      await Future.delayed(Duration.zero);
    }
    expect(queue.current?.id, b.id, reason: '切歌应更新当前曲目');
    expect(
      engine.playedUrls.length,
      before,
      reason: '暂停态切歌绝不能自动播放',
    );
  });

  test('顺序模式最后一首播完停止，不重播当前曲', () async {
    final a = _local('a', '唯一一首');
    queue.mode = QueueMode.sequential;
    queue.setList([a], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1);

    engine.emitCompleted();
    for (var i = 0; i < 6; i++) {
      await Future.delayed(Duration.zero);
    }
    expect(
      engine.playedUrls.length,
      1,
      reason: '顺序模式最后一首播完应停止，不能重播',
    );
  });

  test('同一首歌暂停后再点播放，走 resume 不重复解析', () async {
    final a = _local('a', '同一首');
    queue.setList([a], startIndex: 0);
    await service.play();
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    await Future.delayed(Duration.zero);
    expect(engine.playedUrls.length, 1);

    await service.pause();
    await service.play();

    expect(engine.resumeCount, 1, reason: '同一首暂停后应继续播放');
    expect(engine.playedUrls.length, 1, reason: '不应重复解析同一首');
  });
}
