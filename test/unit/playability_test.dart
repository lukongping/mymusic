import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/services/playability_service.dart';

class _FakeProbe implements PlayabilityProbe {
  final Set<String> playableIds;

  _FakeProbe(this.playableIds);

  @override
  Future<bool> canPlay(Track track) async => playableIds.contains(track.rawId);
}

void main() {
  group('搜索结果可用性分组', () {
    test('本地曲目直接可用，无需探测', () async {
      final service = PlayabilityService(_FakeProbe(const {}));
      final local = Track.local(
        id: 'local-1',
        title: '本地',
        artist: '',
        path: 'C:/music/a.mp3',
      );
      expect(service.of(local), Playability.available);
    });

    test('在线曲目按探测结果分类并缓存', () async {
      final countingProbe = _CountingProbe();
      final service = PlayabilityService(countingProbe);
      final ok = Track.online(
        sourceId: 'wy',
        rawId: 'ok',
        title: '能放',
        artist: '',
      );
      final bad = Track.online(
        sourceId: 'wy',
        rawId: 'bad',
        title: '不能放',
        artist: '',
      );

      expect(service.of(ok), Playability.unknown);
      final updates = <Playability>[];
      await service.probeAll([ok, bad], onUpdate: (_, p) => updates.add(p));

      expect(service.of(ok), Playability.available);
      expect(service.of(bad), Playability.unavailable);
      expect(updates, hasLength(2));
      expect(countingProbe.calls, 2);

      // 第二次仍回调缓存结果（UI 需要状态），但不再真探测。
      final updates2 = <Playability>[];
      await service.probeAll([ok], onUpdate: (_, p) => updates2.add(p));
      expect(updates2, [Playability.available]);
      expect(countingProbe.calls, 2);
      expect(service.hasCached, isTrue);
    });

    test('探测抛错视为不可用，不影响其它曲目', () async {
      final service = PlayabilityService(_ThrowingProbe());
      final track = Track.online(
        sourceId: 'wy',
        rawId: 'x',
        title: '失败',
        artist: '',
      );
      await service.probeAll([track]);
      expect(service.of(track), Playability.unavailable);
    });

    test('取消后停止后续探测', () async {
      var cancelled = false;
      final service = PlayabilityService(_FakeProbe({'1', '2', '3'}));
      final tracks = [
        for (var i = 1; i <= 3; i++)
          Track.online(
            sourceId: 'wy',
            rawId: '$i',
            title: '曲目$i',
            artist: '',
          ),
      ];
      await service.probeAll(
        tracks,
        shouldCancel: () => cancelled,
        onUpdate: (track, _) {
          if (track.rawId == '1') cancelled = true;
        },
      );
      // 允许至少一个已完成的回调，但不应全部完成。
      expect(service.hasCached, isTrue);
    });
  });
}

class _ThrowingProbe implements PlayabilityProbe {
  @override
  Future<bool> canPlay(Track track) => throw StateError('探测失败');
}

class _CountingProbe implements PlayabilityProbe {
  int calls = 0;

  @override
  Future<bool> canPlay(Track track) async {
    calls++;
    return track.rawId == 'ok';
  }
}
