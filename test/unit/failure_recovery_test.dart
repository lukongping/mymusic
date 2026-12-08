import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/contracts/errors.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/event_bus.dart';
import 'package:mymusic/domain/failure_recovery.dart';
import 'package:mymusic/domain/plugin_manager.dart';

/// 可编排取流行为的假音源，用于验证 FailureRecovery 降级链。
class _PlaySource extends MusicSource {
  final String sourceId;
  final PlayableResult? Function(Track, TrackQuality) onQuality;
  final List<TrackQuality> qualities;
  final Duration? delay;
  final bool Function()? throwNetwork;

  _PlaySource(
    this.sourceId, {
    required this.onQuality,
    this.qualities = const [TrackQuality.high],
    this.delay,
    this.throwNetwork,
  });

  @override
  PluginMeta get meta => PluginMeta(
    id: sourceId,
    name: sourceId,
    version: '1.0.0',
    capabilities: const {'playUrl'},
  );

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {}

  @override
  Future<void> onDispose() async {}

  @override
  Future<List<Track>> search(SearchQuery query, {bool Function()? shouldCancel}) async => [];

  @override
  Future<PlayableResult?> getPlayUrl(Track track) =>
      _resolve(track, TrackQuality.high);

  @override
  Future<PlayableResult?> getPlayUrlWithQuality(Track track, TrackQuality q) =>
      _resolve(track, q);

  @override
  List<TrackQuality> get supportedQualities => qualities;

  Future<PlayableResult?> _resolve(Track track, TrackQuality q) async {
    if (delay != null) await Future<void>.delayed(delay!);
    if (throwNetwork?.call() ?? false) {
      throw AppError(AppErrorCode.networkError, 'network down');
    }
    return onQuality(track, q);
  }

  @override
  Future<LyricResult?> getLyric(Track track) async => null;
}

void main() {
  Track track() => Track.online(
    sourceId: 'wy',
    rawId: '123',
    title: '测试曲',
    artist: '歌手',
  );

  Future<FailureRecovery> makeRecovery(
    List<_PlaySource> sources, {
    Duration timeout = const Duration(seconds: 2),
    int retries = 0,
  }) async {
    final pm = PluginManager();
    final bus = EventBus();
    for (final s in sources) {
      await pm.register(s);
    }
    return FailureRecovery(
      pluginManager: pm,
      eventBus: bus,
      perAttemptTimeout: timeout,
      retriesPerCandidate: retries,
    );
  }

  group('FailureRecovery Wave1', () {
    test('主音质失败自动降级到备选音质', () async {
      final source = _PlaySource(
        's',
        qualities: const [TrackQuality.high, TrackQuality.medium],
        onQuality: (t, q) => q == TrackQuality.high
            ? null
            : PlayableResult(url: 'https://x/${q.name}.mp3'),
      );
      final recovery = await makeRecovery([source]);
      final result = await recovery.resolvePlayable(track());
      expect(result, isNotNull);
      expect(result!.quality, TrackQuality.medium);
      expect(result.url, contains('medium'));
    });

    test('用户首选音质覆盖音源声明顺序', () async {
      final source = _PlaySource(
        's',
        qualities: const [TrackQuality.high, TrackQuality.medium],
        onQuality: (t, q) => PlayableResult(url: 'https://x/${q.name}.mp3'),
      );
      final recovery = await makeRecovery([source]);
      recovery.qualityOrderProvider = () => const [
        TrackQuality.medium,
        TrackQuality.high,
      ];
      final result = await recovery.resolvePlayable(track());
      expect(result, isNotNull);
      expect(result!.quality, TrackQuality.medium);
      expect(result.url, contains('medium'));
    });

    test('取流超时后继续尝试下一个音源', () async {
      final slow = _PlaySource(
        'slow',
        delay: const Duration(seconds: 5),
        onQuality: (t, q) => PlayableResult(url: 'https://slow.mp3'),
      );
      final fast = _PlaySource(
        'fast',
        onQuality: (t, q) => PlayableResult(url: 'https://fast.mp3'),
      );
      final recovery = await makeRecovery(
        [slow, fast],
        timeout: const Duration(milliseconds: 100),
      );
      final result = await recovery.resolvePlayable(track());
      expect(result, isNotNull);
      expect(result!.sourceId, 'fast');
    });

    test('地址已过期则跳过并换音质重解析', () async {
      final source = _PlaySource(
        's',
        qualities: const [TrackQuality.high, TrackQuality.low],
        onQuality: (t, q) => PlayableResult(
          url: 'https://x/${q.name}.mp3',
          expiresAt: q == TrackQuality.high
              ? DateTime.now().subtract(const Duration(minutes: 1))
              : DateTime.now().add(const Duration(hours: 1)),
        ),
      );
      final recovery = await makeRecovery([source]);
      final result = await recovery.resolvePlayable(track());
      expect(result, isNotNull);
      expect(result!.quality, TrackQuality.low);
    });

    test('取消令牌中止解析', () async {
      var cancelled = false;
      final source = _PlaySource(
        's',
        delay: const Duration(milliseconds: 300),
        onQuality: (t, q) => PlayableResult(url: 'https://x.mp3'),
      );
      final recovery = await makeRecovery([source]);
      final future = recovery.resolvePlayable(
        track(),
        shouldCancel: () => cancelled,
      );
      cancelled = true;
      final result = await future;
      expect(result, isNull);
    });

    test('网络错误按配置重试同一候选', () async {
      var attempts = 0;
      final source = _PlaySource(
        's',
        throwNetwork: () {
          attempts++;
          return attempts < 2; // 第一次失败，第二次成功
        },
        onQuality: (t, q) => PlayableResult(url: 'https://x.mp3'),
      );
      final recovery = await makeRecovery([source], retries: 1);
      final result = await recovery.resolvePlayable(track());
      expect(result, isNotNull);
      expect(attempts, 2);
    });

    test('全部音源音质失败返回 null', () async {
      final source = _PlaySource(
        's',
        qualities: const [TrackQuality.high, TrackQuality.medium],
        onQuality: (t, q) => null,
      );
      final recovery = await makeRecovery([source]);
      final result = await recovery.resolvePlayable(track());
      expect(result, isNull);
    });

    test('本地曲目直接返回本地路径，不经音源', () async {
      final recovery = await makeRecovery([]);
      final local = Track.local(id: '1', title: 'a', path: 'C:/music/a.mp3');
      final result = await recovery.resolvePlayable(local);
      expect(result, isNotNull);
      expect(result!.url, 'C:/music/a.mp3');
      expect(result.sourceId, 'local');
    });
  });
}
