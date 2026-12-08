import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mymusic/services/online_playlist_service.dart';

void main() {
  group('在线分类歌单', () {
    test('分类列表解析真实结构', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/api/playlist/list');
        expect(request.url.queryParameters['cat'], '华语');
        return http.Response(
          jsonEncode({
            'playlists': [
              {
                'id': 14296291640,
                'name': '测试歌单',
                'coverImgUrl': '//p1.music.126.net/a.jpg',
                'playCount': 247254,
                'description': '描述',
              },
              {'id': 2},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = OnlinePlaylistService(client: client);
      final list = await service.fetchCategory('华语', limit: 2);

      expect(list, hasLength(2));
      expect(list.first.id, '14296291640');
      expect(list.first.name, '测试歌单');
      expect(list.first.coverUrl, 'https://p1.music.126.net/a.jpg');
      expect(list.first.playCount, 247254);
      expect(list.last.name, '未命名歌单');
      service.dispose();
    });

    test('歌单详情转成可播放 Track', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/api/playlist/detail');
        return http.Response(
          jsonEncode({
            'result': {
              'name': '热歌榜',
              'tracks': [
                {
                  'id': 1973665667,
                  'name': '海屿你',
                  'artists': [
                    {'name': '马也'},
                    {'name': '其他'},
                  ],
                  'album': {'name': '专辑', 'picUrl': '//p2.music.126.net/b.jpg'},
                  'duration': 295940,
                },
                {'id': 2, 'name': '第二首'},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = OnlinePlaylistService(client: client);
      final tracks = await service.fetchTracks('3778678', maxTracks: 10);

      expect(tracks, hasLength(2));
      expect(tracks.first.sourceId, 'wy');
      expect(tracks.first.rawId, '1973665667');
      expect(tracks.first.title, '海屿你');
      expect(tracks.first.artist, '马也 / 其他');
      expect(tracks.first.album, '专辑');
      expect(tracks.first.duration, const Duration(milliseconds: 295940));
      expect(tracks.first.artworkUrl, 'https://p2.music.126.net/b.jpg');
      service.dispose();
    });

    test('主域名失败自动切换备用域名', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'music.163.com') {
          return http.Response('bad', 503);
        }
        return http.Response(
          jsonEncode({
            'playlists': [
              {'id': 9, 'name': '备用域名歌单'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = OnlinePlaylistService(client: client);
      final list = await service.fetchCategory('流行');
      expect(hosts, ['music.163.com', 'api.music.163.com']);
      expect(list.single.name, '备用域名歌单');
      expect(service.lastFromCache, isFalse);
      service.dispose();
    });

    test('两个域名都失败时回退磁盘缓存并标记来源', () async {
      final cache = MemoryPlaylistCache();
      await cache.write('category:华语:0:12', {
        'updatedAt': DateTime(2026, 12, 7, 9).toIso8601String(),
        'rows': [
          {'id': 8, 'name': '缓存歌单'},
        ],
      });
      final service = OnlinePlaylistService(
        client: MockClient((_) async => http.Response('bad', 500)),
        cache: cache,
      );
      final list = await service.fetchCategory('华语');
      expect(list.single.name, '缓存歌单');
      expect(service.lastFromCache, isTrue);
      expect(service.lastCachedAt, DateTime(2026, 12, 7, 9));
      expect(service.lastWarning, contains('缓存'));
      service.dispose();
    });

    test('HTTP 失败时抛错而不是返回假数据', () async {
      final client = MockClient((_) async => http.Response('bad', 500));
      final service = OnlinePlaylistService(client: client);
      expect(
        () => service.fetchCategory('华语'),
        throwsA(isA<StateError>()),
      );
      service.dispose();
    });
  });
}
