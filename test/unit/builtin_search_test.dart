import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mymusic/adapters/search/builtin_platform_search.dart';
import 'package:mymusic/contracts/music_source.dart';

void main() {
  group('内置平台搜索', () {
    test('网易云搜索返回可交给 LX 脚本取流的 Track', () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'music.163.com');
        return http.Response(
          jsonEncode({
            'result': {
              'songs': [
                {
                  'id': 123456,
                  'name': '晴天',
                  'artists': [
                    {'name': '周杰伦'},
                  ],
                  'album': {'name': '叶惠美', 'picUrl': 'https://cover/123'},
                  'duration': 269000,
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'wy',
        httpClient: client,
      );
      final tracks = await source.search(
        const SearchQuery(keyword: '周杰伦', page: 1),
      );

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'wy');
      expect(tracks.first.rawId, '123456');
      expect(tracks.first.title, '晴天');
      expect(tracks.first.artist, '周杰伦');
      expect(tracks.first.album, '叶惠美');
      expect(tracks.first.artworkUrl, 'https://cover/123');
      expect(tracks.first.duration, const Duration(milliseconds: 269000));
      await source.onDispose();
    });

    test('QQ 音乐搜索使用 songmid 作为 LX 取流 ID', () async {
      final client = MockClient((request) async {
        expect(request.url.path, contains('client_search_cp'));
        return http.Response(
          jsonEncode({
            'data': {
              'song': {
                'list': [
                  {
                    'songmid': '004Z8Ihr0JIu5s',
                    'songname': '浮夸',
                    'singer': [
                      {'name': '陈奕迅'},
                    ],
                    'albumname': 'U-87',
                    'interval': 283,
                    'albummid': '000Mvw6w2gqN9H',
                  },
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'tx',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '浮夸'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'tx');
      expect(tracks.first.rawId, '004Z8Ihr0JIu5s');
      expect(tracks.first.artist, '陈奕迅');
      await source.onDispose();
    });

    test('酷狗搜索使用 hash 作为 LX 取流 ID', () async {
      final client = MockClient((request) async {
        expect(request.url.host, contains('kugou.com'));
        return http.Response(
          jsonEncode({
            'data': {
              'info': [
                {
                  'hash': 'ABCDEF0123456789',
                  'songname': '海阔天空',
                  'singer': 'Beyond',
                  'albumname': '乐与怒',
                  'duration': 326,
                  'album_img': 'https://cover/kg',
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'kg',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '海阔天空'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'kg');
      expect(tracks.first.rawId, 'ABCDEF0123456789');
      expect(tracks.first.artist, 'Beyond');
      await source.onDispose();
    });

    test('酷我搜索兼容单引号 JSON 响应', () async {
      final client = MockClient((request) async {
        expect(request.url.host, contains('kuwo.cn'));
        return http.Response(
          "{'data': {'rows': [{'MUSIC_ID': 98765, 'NAME': '童年', 'ARTIST': '罗大佑', 'ALBUM': '未来的主人翁', 'DURATION': 240, 'PIC': 'https://cover/kw'}]}}",
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'kw',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '童年'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'kw');
      expect(tracks.first.rawId, '98765');
      expect(tracks.first.title, '童年');
      await source.onDispose();
    });

    test('酷我真实 r.s 结构（abslist + MUSICRID）能解析出曲目', () async {
      // 真实接口返回顶层 abslist，ID 字段是 MUSICRID 而不是 MUSIC_ID。
      // 旧实现只找 data.rows / MUSIC_ID，导致酷我搜索恒为 0 条。
      final client = MockClient((request) async {
        expect(request.url.host, contains('kuwo.cn'));
        return http.Response(
          "{'abslist':[{'MUSICRID':'MUSIC_100861','NAME':'半兽人','ARTIST':'周杰伦','ALBUM':'八度空间','DURATION':262,'MP3RID':'100861'}]}",
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'kw',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '周杰伦'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'kw');
      expect(tracks.first.rawId, 'MUSIC_100861');
      expect(tracks.first.title, '半兽人');
      expect(tracks.first.artist, '周杰伦');
      await source.onDispose();
    });

    test('咪咕搜索返回 copyrightId 曲目', () async {
      final client = MockClient((request) async {
        expect(request.url.host, contains('migu.cn'));
        return http.Response(
          jsonEncode({
            'data': {
              'items': [
                {
                  'copyrightId': 'MG-123',
                  'songName': '红豆',
                  'artist': '王菲',
                  'album': '红豆',
                  'duration': 258000,
                  'cover': 'https://cover/mg',
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'mg',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '红豆'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'mg');
      expect(tracks.first.rawId, 'MG-123');
      expect(tracks.first.title, '红豆');
      await source.onDispose();
    });

    test('B站搜索剥掉高亮标签并解析分:秒时长', () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'api.bilibili.com');
        expect(request.headers['Cookie'], contains('buvid3'));
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'result': [
                {
                  'bvid': 'BV1BZbSzZEGT',
                  'title': '【Hi-Res】《<em class="keyword">晴天</em>》- 周杰伦',
                  'author': 'VV音乐局',
                  'duration': '4:30',
                  'pic': '//i0.hdslb.com/bfs/archive/a.jpg',
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'bilibili',
        httpClient: client,
      );
      final tracks = await source.search(const SearchQuery(keyword: '晴天'));

      expect(tracks, hasLength(1));
      expect(tracks.first.sourceId, 'bilibili');
      expect(tracks.first.rawId, 'BV1BZbSzZEGT');
      expect(tracks.first.title, '【Hi-Res】《晴天》- 周杰伦');
      expect(tracks.first.artist, 'VV音乐局');
      expect(tracks.first.duration, const Duration(minutes: 4, seconds: 30));
      expect(tracks.first.artworkUrl, 'https://i0.hdslb.com/bfs/archive/a.jpg');
      await source.onDispose();
    });

    test('取消后不再返回搜索结果', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'result': {
              'songs': [
                {
                  'id': 1,
                  'name': '取消测试',
                  'artists': [
                    {'name': '歌手'},
                  ],
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final source = BuiltinPlatformSearchSource(
        platform: 'wy',
        httpClient: client,
      );
      final tracks = await source.search(
        const SearchQuery(keyword: '取消'),
        shouldCancel: () => true,
      );
      expect(tracks, isEmpty);
      await source.onDispose();
    });
  });
}
