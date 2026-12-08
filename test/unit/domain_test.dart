import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/adapters/declarative/json_path.dart';
import 'package:mymusic/contracts/errors.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/playlist.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/playback_queue.dart';
import 'package:mymusic/domain/plugin_manager.dart';
import 'package:mymusic/domain/search_aggregation.dart';
import 'package:mymusic/domain/event_bus.dart';
import 'package:mymusic/services/preferences_service.dart';

/// 测试用假音源。
class FakeSource extends MusicSource {
  final String sourceId;
  final List<Track> Function(SearchQuery) searchFn;
  final int priority;
  final Set<String> capabilities;
  bool initialized = false;
  bool disposed = false;

  FakeSource(
    this.sourceId,
    this.searchFn, {
    this.priority = 0,
    this.capabilities = const {'search', 'playUrl', 'lyric'},
  });

  @override
  PluginMeta get meta => PluginMeta(
    id: sourceId,
    name: sourceId,
    version: '1.0.0',
    capabilities: capabilities,
  );

  @override
  String? validate() => null;
  @override
  Future<void> onInitialize() async => initialized = true;
  @override
  Future<void> onDispose() async => disposed = true;

  @override
  Future<List<Track>> search(
    SearchQuery query, {
    bool Function()? shouldCancel,
  }) async {
    return searchFn(query);
  }

  @override
  Future<PlayableResult?> getPlayUrl(Track track) async =>
      PlayableResult(url: 'https://example.com/${track.rawId}.mp3');

  @override
  Future<LyricResult?> getLyric(Track track) async => null;
}

void main() {
  group('ProtocolCompatibility', () {
    test('主版本不同不兼容', () {
      expect(ProtocolCompatibility.isCompatible('2.0.0'), false);
    });
    test('次版本更高向前兼容', () {
      expect(ProtocolCompatibility.isCompatible('1.1.0'), true);
      expect(ProtocolCompatibility.isCompatible('1.0.0'), true);
    });
    test('次版本更低不兼容', () {
      expect(ProtocolCompatibility.isCompatible('0.9.0'), false);
    });
    test('非法版本不兼容', () {
      expect(ProtocolCompatibility.isCompatible('abc'), false);
    });
  });

  group('PluginPermissions', () {
    test('精确域名白名单', () {
      const p = PluginPermissions(domains: ['api.example.com']);
      expect(p.isDomainAllowed('api.example.com'), true);
      expect(p.isDomainAllowed('other.com'), false);
    });
    test('通配子域名', () {
      const p = PluginPermissions(domains: ['*.example.com']);
      expect(p.isDomainAllowed('api.example.com'), true);
      expect(p.isDomainAllowed('example.com'), false);
    });
  });

  group('JsonPath', () {
    final data = {
      'data': {
        'songs': [
          {'id': '1', 'name': 'A'},
          {'id': '2', 'name': 'B'},
        ],
      },
    };
    test('嵌套路径读取', () {
      expect(JsonPath('\$.data.songs[0].name').readFirst(data), 'A');
    });
    test('通配符列表', () {
      final ids = JsonPath('\$.data.songs[*].id').readAll(data);
      expect(ids, ['1', '2']);
    });
  });

  group('PluginManager', () {
    test('注册与版本校验', () async {
      final pm = PluginManager();
      final entry = await pm.register(FakeSource('s1', (_) => []));
      expect(entry.source.meta.id, 's1');
      expect(entry.source.isInitialized, true);
      await pm.disposeAll();
    });

    test('同 id 冲突检测', () async {
      final pm = PluginManager();
      await pm.register(FakeSource('dup', (_) => []));
      expect(
        () => pm.register(FakeSource('dup', (_) => [])),
        throwsA(isA<AppError>()),
      );
      await pm.disposeAll();
    });

    test('replace 严格先 dispose 旧实例', () async {
      final pm = PluginManager();
      final old = FakeSource('r', (_) => []);
      await pm.register(old);
      final fresh = FakeSource('r', (_) => []);
      await pm.replace('r', fresh);
      expect(old.disposed, true);
      expect(fresh.isInitialized, true);
      await pm.disposeAll();
    });

    test('健康分与冷却', () {
      final entry = PluginEntry(source: FakeSource('h', (_) => []));
      for (var i = 0; i < 3; i++) {
        entry.recordFailure();
      }
      expect(entry.isInCooldown, true);
      expect(entry.healthScore, lessThan(40));
      entry.recordSuccess();
      expect(entry.isInCooldown, false);
    });
  });

  group('SearchAggregation', () {
    test('多源去重与优先级排序', () async {
      final pm = PluginManager();
      final bus = EventBus();
      final t = Track.online(
        sourceId: 'x',
        rawId: '1',
        title: 'Song',
        artist: 'A',
        duration: const Duration(seconds: 100),
      );
      final low = FakeSource('low', (_) => [t], priority: 1);
      final high = FakeSource('high', (_) => [t], priority: 10);
      await pm.register(low);
      await pm.register(high);
      final agg = SearchAggregation(pluginManager: pm, eventBus: bus);
      final result = await agg.search(const SearchQuery(keyword: 'x'));
      // 两个源返回同一指纹的曲目，去重后只剩一条
      expect(result!.tracks.length, 1);
      await pm.disposeAll();
      bus.dispose();
    });

    test('只有 LX 类播放源时明确返回可用搜索源为 0', () async {
      final pm = PluginManager();
      final bus = EventBus();
      await pm.register(
        FakeSource(
          'lx-only',
          (_) => throw StateError('不应被调用'),
          capabilities: const {'playUrl', 'lyric'},
        ),
      );
      final agg = SearchAggregation(pluginManager: pm, eventBus: bus);
      final result = await agg.search(const SearchQuery(keyword: '任意'));
      expect(result!.tracks, isEmpty);
      expect(result.availableSources, 0);
      await pm.disposeAll();
      bus.dispose();
    });

    test('失败源降级', () async {
      final pm = PluginManager();
      final bus = EventBus();
      final t = Track.online(
        sourceId: 'y',
        rawId: '1',
        title: 'OK',
        artist: 'B',
        duration: const Duration(seconds: 100),
      );
      final broken = FakeSource(
        'broken',
        (_) => throw AppError(AppErrorCode.networkError, 'fail'),
      );
      final good = FakeSource('good', (_) => [t]);
      await pm.register(broken);
      await pm.register(good);
      final agg = SearchAggregation(pluginManager: pm, eventBus: bus);
      final result = await agg.search(const SearchQuery(keyword: 'y'));
      expect(result!.tracks.length, 1);
      expect(result.failedSources, contains('broken'));
      await pm.disposeAll();
      bus.dispose();
    });
  });

  group('PlaybackQueue', () {
    test('切歌与循环模式', () async {
      final q = PlaybackQueue();
      q.setList([
        Track.local(id: '1', title: 'a', path: '/a.mp3'),
        Track.local(id: '2', title: 'b', path: '/b.mp3'),
      ]);
      expect(q.current?.title, 'a');
      await q.next();
      expect(q.current?.title, 'b');
      q.mode = QueueMode.loopAll;
      await q.next();
      expect(q.current?.title, 'a');
      q.dispose();
    });

    test('拖拽重排后当前曲目不错位', () {
      final q = PlaybackQueue();
      final a = Track.local(id: '1', title: 'a', path: '/a.mp3');
      final b = Track.local(id: '2', title: 'b', path: '/b.mp3');
      final c = Track.local(id: '3', title: 'c', path: '/c.mp3');
      q.setList([a, b, c], startIndex: 1); // 当前为 b
      q.move(0, 2); // a 移到末尾 => [b, c, a]
      expect(q.tracks.map((t) => t.title).toList(), ['b', 'c', 'a']);
      expect(q.current?.title, 'b');
      expect(q.currentIndex, 0);
      q.dispose();
    });
  });

  group('PlaybackSnapshot', () {
    test('序列化往返保留队列、索引、进度与倍速', () {
      final snapshot = PlaybackSnapshot(
        tracks: [
          Track.local(id: '1', title: 'a', path: '/a.mp3'),
          Track.online(sourceId: 'mf', rawId: 'x', title: 'b'),
        ],
        currentIndex: 1,
        position: const Duration(seconds: 42),
        speed: 1.5,
      );
      final restored = PlaybackSnapshot.fromJson(snapshot.toJson());
      expect(restored.tracks.length, 2);
      expect(restored.tracks[0].playableUrl, '/a.mp3');
      expect(restored.tracks[1].sourceId, 'mf');
      expect(restored.currentIndex, 1);
      expect(restored.position, const Duration(seconds: 42));
      expect(restored.speed, 1.5);
    });
  });
}
