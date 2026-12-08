// ignore_for_file: avoid_print
/// 发现能力端到端验证：B站搜索 + 分类歌单真实接口。
/// 用法：RUN_E2E=1 flutter test test/e2e/discovery_e2e_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mymusic/adapters/search/builtin_platform_search.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/services/online_playlist_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  final runE2E = Platform.environment['RUN_E2E'] == '1';
  test(
    '真实网络：B站搜索与网易云分类歌单可用',
    skip: runE2E ? false : '需真实外网，设置 RUN_E2E=1 显式运行',
    timeout: const Timeout(Duration(minutes: 2)),
    () async {
      final bili = BuiltinPlatformSearchSource(platform: 'bilibili');
      final tracks = await bili.search(
        const SearchQuery(keyword: '晴天', page: 1),
      );
      print('E2E B站搜索: ${tracks.length} 条');
      for (final t in tracks.take(2)) {
        print('E2E   ${t.title} | ${t.artist} | ${t.duration}');
      }
      expect(tracks, isNotEmpty);
      expect(tracks.first.rawId, isNotEmpty);
      expect(tracks.first.title, isNot(contains('<em')));
      await bili.onDispose();

      final service = OnlinePlaylistService(client: http.Client());
      final playlists = await service.fetchCategory('华语', limit: 3);
      print('E2E 分类歌单: ${playlists.length} 个');
      for (final p in playlists) {
        print('E2E   ${p.name} (${p.playCount})');
      }
      expect(playlists, isNotEmpty);

      final songs = await service.fetchTracks(playlists.first.id, maxTracks: 5);
      print('E2E 歌单曲目: ${songs.length} 首');
      for (final s in songs.take(2)) {
        print('E2E   ${s.title} - ${s.artist}');
      }
      expect(songs, isNotEmpty);
      expect(songs.first.sourceId, 'wy');
      service.dispose();
    },
  );
}
