import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/event_bus.dart' show DomainEvent, EventBus;
import 'package:mymusic/domain/plugin_manager.dart';
import 'package:mymusic/services/source_probe_service.dart';

class _FakeSource extends MusicSource {
  _FakeSource({
    required this.id,
    required this.capabilities,
    this.searchResult = const [],
    this.searchError,
    this.playResult,
    this.playError,
  });

  final String id;
  final Set<String> capabilities;
  final List<Track> searchResult;
  final Object? searchError;
  final PlayableResult? playResult;
  final Object? playError;

  @override
  PluginMeta get meta => PluginMeta(
    id: id,
    name: '测试音源 $id',
    version: '1.0.0',
    protocolVersion: '1.0.0',
    capabilities: capabilities,
  );

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {}

  @override
  Future<void> onDispose() async {}

  @override
  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    if (searchError != null) throw searchError!;
    return searchResult;
  }

  @override
  Future<PlayableResult?> getPlayUrl(Track track) async {
    if (playError != null) throw playError!;
    return playResult;
  }

  @override
  Future<LyricResult?> getLyric(Track track) async => null;
}

void main() {
  group('LX/MF 音质映射', () {
    test('码率字符串与脚本生态一致，且降级链每档不同', () {
      expect(JsMusicSource.qualityTypeFor(TrackQuality.lossless), 'flac');
      expect(JsMusicSource.qualityTypeFor(TrackQuality.high), '320k');
      expect(JsMusicSource.qualityTypeFor(TrackQuality.medium), '128k');
      expect(JsMusicSource.qualityTypeFor(TrackQuality.low), '128k');
      expect(JsMusicSource.qualityTypeFor(TrackQuality.unknown), '128k');

      final order = const [
        TrackQuality.high,
        TrackQuality.medium,
        TrackQuality.low,
      ].map(JsMusicSource.qualityTypeFor).toList();
      expect(order, ['320k', '128k', '128k']);
      expect(
        order.toSet(),
        hasLength(2),
        reason: '降级链至少要有 320k 与 128k 两个不同候选；'
        '192k 不是 LX 生态通用值，不能放进链路',
      );
    });

    test('旧值 high/medium/low 不再出现', () {
      for (final q in TrackQuality.values) {
        expect(
          JsMusicSource.qualityTypeFor(q),
          isNot(anyOf('high', 'medium', 'low')),
        );
      }
    });
  });

  group('音源自检服务', () {
    test('取流成功时报告可用', () async {
      final manager = PluginManager();
      await manager.register(
        _FakeSource(
          id: 'probe-ok',
          capabilities: const {'search', 'playUrl'},
          searchResult: [
            Track.online(sourceId: 'wy', rawId: '1', title: '后来'),
          ],
          playResult: const PlayableResult(
            url: 'https://example.com/a.mp3',
            headers: {},
          ),
        ),
      );
      final probe = SourceProbeService(manager: manager);
      final result = await probe.probe('probe-ok');

      expect(result.initialized, isTrue);
      expect(result.ok, isTrue);
      expect(result.searchCount, 1);
      expect(result.playUrl, 'https://example.com/a.mp3');
      expect(result.summary, contains('搜索到 1 首'));
      expect(result.summary, contains('取流成功'));
      await manager.disposeAll();
    });

    test('取流抛错时报告失败原因但不写健康分', () async {
      final manager = PluginManager();
      final entry = await manager.register(
        _FakeSource(
          id: 'probe-bad',
          capabilities: const {'search', 'playUrl'},
          searchError: StateError('搜索接口 403'),
          playError: StateError('不支持的音质: low'),
        ),
      );
      final before = entry.healthScore;
      final probe = SourceProbeService(manager: manager);
      final result = await probe.probe('probe-bad');

      expect(result.ok, isFalse);
      expect(result.searchError, contains('403'));
      expect(result.playUrlError, contains('不支持的音质'));
      expect(result.healthScore, before, reason: '探测不应污染真实健康分');
      await manager.disposeAll();
    });

    test('LX 协议无搜索能力时明确标注而不是当作失败', () async {
      final manager = PluginManager();
      await manager.register(
        _FakeSource(
          id: 'probe-lx',
          capabilities: const {'playUrl', 'lyric'},
          playResult: const PlayableResult(url: 'https://example.com/b.mp3'),
        ),
      );
      final probe = SourceProbeService(manager: manager);
      final result = await probe.probe('probe-lx');

      expect(result.searchSupported, isFalse);
      expect(result.summary, contains('LX 协议无此能力'));
      expect(result.ok, isTrue);
      await manager.disposeAll();
    });

    test('未注册音源返回未加载', () async {
      final probe = SourceProbeService(manager: PluginManager());
      final result = await probe.probe('not-exist');
      expect(result.initialized, isFalse);
      expect(result.ok, isFalse);
      expect(result.summary, '脚本加载失败');
    });
  });

  group('事件总线（探测不产生失败事件）', () {
    test('自检期间不广播 SourceFailedEvent', () async {
      final bus = EventBus();
      final events = <DomainEvent>[];
      bus.stream.listen(events.add);
      final manager = PluginManager();
      await manager.register(
        _FakeSource(
          id: 'probe-quiet',
          capabilities: const {'playUrl'},
          playError: StateError('故意失败'),
        ),
      );
      await SourceProbeService(manager: manager).probe('probe-quiet');
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
      await manager.disposeAll();
    });
  });
}
