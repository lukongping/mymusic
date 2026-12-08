import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/plugin_manager.dart';
import 'package:mymusic/services/lyric_service.dart';

class _LyricSource extends MusicSource {
  final String sourceId;
  final List<Track> searchResults;
  final LyricResult? lyricResult;

  _LyricSource(this.sourceId, {this.searchResults = const [], this.lyricResult});

  @override
  PluginMeta get meta => PluginMeta(
    id: sourceId,
    name: sourceId,
    version: '1.0.0',
    capabilities: const {'search', 'lyric'},
  );

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {}

  @override
  Future<void> onDispose() async {}

  @override
  Future<List<Track>> search(SearchQuery query, {bool Function()? shouldCancel}) async =>
      searchResults;

  @override
  Future<PlayableResult?> getPlayUrl(Track track) async => null;

  @override
  Future<LyricResult?> getLyric(Track track) async => lyricResult;
}

void main() {
  Track target() => Track.online(
    sourceId: 'wy',
    rawId: '1',
    title: '晴天',
    artist: '周杰伦',
    duration: const Duration(seconds: 269),
  );

  group('LyricService Wave3', () {
    test('手动搜索候选按匹配度排序并去重', () async {
      final pm = PluginManager();
      final exact = Track.online(
        sourceId: 'wy',
        rawId: 'e',
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 269),
      );
      final loose = Track.online(
        sourceId: 'tx',
        rawId: 'l',
        title: '晴天（现场版）',
        artist: '其他歌手',
        duration: const Duration(seconds: 200),
      );
      await pm.register(
        _LyricSource('s', searchResults: [loose, exact, exact]),
      );
      final svc = LyricService(pluginManager: pm);
      final result = await svc.searchCandidates(target(), '晴天');
      expect(result.length, 2, reason: '重复 id 应去重');
      expect(result.first.id, exact.id, reason: '匹配度最高的排最前');
      await pm.disposeAll();
    });

    test('指定音源取词', () async {
      final pm = PluginManager();
      await pm.register(
        _LyricSource(
          'lyric-src',
          lyricResult: const LyricResult(lrc: '[00:00.00]测试歌词'),
        ),
      );
      final svc = LyricService(pluginManager: pm);
      final lyric = await svc.fetchFromSource('lyric-src', target());
      expect(lyric, isNotNull);
      expect(lyric!.lines.first.text, '测试歌词');
      await pm.disposeAll();
    });

    test('源 id 不存在时返回 null', () async {
      final pm = PluginManager();
      final svc = LyricService(pluginManager: pm);
      expect(await svc.fetchFromSource('missing', target()), isNull);
      await pm.disposeAll();
    });
  });
}
