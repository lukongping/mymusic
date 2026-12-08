import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/contracts/music_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // QuickJS 原生 DLL 位于 Windows 构建产物中；flutter test 默认找不到，
  // 这里显式指向。若尚未构建过 Windows 版，则跳过这些集成测试。
  // quickjs_engine 在 FLUTTER_TEST 模式下按固定候选路径找 DLL，
  // 把构建产物复制到项目根的 native/build/ 即可被自动发现。
  final builtDll = File(
    '${Directory.current.path}/build/windows/x64/runner/Release/'
    'quickjs_c_bridge_plugin.dll',
  );
  final testDir = Directory('${Directory.current.path}/native/build');
  if (builtDll.existsSync()) {
    testDir.createSync(recursive: true);
    final target = File('${testDir.path}/quickjs_c_bridge_plugin.dll');
    if (!target.existsSync()) builtDll.copySync(target.path);
  }
  final hasDll = File('${testDir.path}/quickjs_c_bridge_plugin.dll')
      .existsSync();

  test(
    'JsMusicSource 加载 MF 脚本并执行 search，归一化为 Track',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      const script = r'''
      module.exports = {
        platform: 'test',
        async search(query) {
          return [
            {
              id: 'song-1',
              title: '测试歌曲',
              artist: '测试歌手',
              album: '测试专辑',
              duration: 245000,
              quality: 'high'
            },
            {
              id: 'song-2',
              name: '第二首',
              author: '歌手B',
              duration: 200
            }
          ];
        },
        async getMediaSource(musicItem) {
          return { url: 'https://example.com/audio.mp3', headers: { 'Referer': 'https://example.com' } };
        },
        async getLyric(musicItem) {
          return { lrc: '[00:00.00]测试歌词' };
        }
      };
    ''';

      final source = JsMusicSource(
        id: 'mf:test',
        displayName: '测试音源',
        kind: 'mf',
        scriptSource: script,
      );

      await source.onInitialize();

      final result = await source.search(const SearchQuery(keyword: '测试'));
      expect(result.length, 2);
      expect(result.first.title, '测试歌曲');
      expect(result.first.artist, '测试歌手');
      expect(result.first.rawId, 'song-1');
      expect(result.first.id, 'source:mf:test:song-1');
      expect(result.first.duration, const Duration(milliseconds: 245000));
      expect(result.last.title, '第二首');
      expect(result.last.duration, const Duration(seconds: 200));

      final playable = await source.getPlayUrl(result.first);
      expect(playable, isNotNull);
      expect(playable!.url, 'https://example.com/audio.mp3');
      expect(playable.headers['Referer'], 'https://example.com');

      final lyric = await source.getLyric(result.first);
      expect(lyric, isNotNull);
      expect(lyric!.lrc, contains('测试歌词'));

      await source.onDispose();
    },
  );

  test(
    'JsMusicSource 脏数据过滤：无 id / 无标题的条目被丢弃',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      const script = r'''
      module.exports = {
        async search(query) {
          return [
            { id: '', title: '无ID' },
            { id: 'x', title: '' },
            { id: 'ok', title: '正常', artist: 'A' }
          ];
        }
      };
    ''';
      final source = JsMusicSource(
        id: 'mf:dirty',
        displayName: '脏数据测试',
        kind: 'mf',
        scriptSource: script,
      );
      await source.onInitialize();
      final result = await source.search(const SearchQuery(keyword: 'x'));
      expect(result.length, 1);
      expect(result.first.title, '正常');
      await source.onDispose();
    },
  );
}
