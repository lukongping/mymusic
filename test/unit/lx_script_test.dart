import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mymusic/adapters/script/js_runtime.dart';
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  // 真实落雪 LX 脚本的核心协议形态：解构 globalThis.lx → on(request) → send(inited)。
  // 这是用户导入失败的最小复现：当前 shim 只注入 globalThis.LX（大写空对象），
  // 解构 globalThis.lx（小写 undefined）必然抛
  // "Cannot convert undefined or null to object"。
  const lxScript = r'''
    const { EVENT_NAMES, request, on, send, env, version } = globalThis.lx;
    on(EVENT_NAMES.request, ({ action, source, info }) => {
      switch (action) {
        case 'musicUrl':
          return Promise.resolve({
            url: 'https://lx.example.com/audio/' + source + '/' + encodeURIComponent(info.id) + '.m4a',
            headers: { Referer: 'https://lx.example.com' }
          });
        case 'lyric':
          return Promise.resolve({ lrc: '[00:00.00]LX歌词测试' });
        case 'pic':
          return Promise.resolve('https://lx.example.com/cover.jpg');
        default:
          return Promise.reject('unknown action: ' + action);
      }
    });
    send(EVENT_NAMES.inited, {
      status: true,
      sources: { test: { name: '测试源', type: 'music', actions: ['musicUrl', 'lyric', 'pic'] } }
    });
  ''';

  JsMusicSource makeSource() => JsMusicSource(
    id: 'lx:test',
    displayName: 'LX测试音源',
    kind: 'lx',
    scriptSource: lxScript,
  );

  Track makeTrack() => Track.online(
    sourceId: 'qq',
    rawId: 'song-42',
    title: 'LX测试歌',
    artist: '测试歌手',
  );

  test(
    'LX 脚本可加载：解构 globalThis.lx 不再抛错，inited 被宿主捕获',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      // Red 阶段：当前实现此行抛 StateError（脚本语法错误: TypeError...）。
      await source.onInitialize();
      // 能力集应反映 LX 脚本 send(inited) 声明的 actions。
      expect(source.meta.capabilities, contains('playUrl'));
      await source.onDispose();
    },
  );

  test(
    'LX 脚本 musicUrl action 返回播放地址与 header',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      await source.onInitialize();
      final playable = await source.getPlayUrl(makeTrack());
      expect(playable, isNotNull);
      expect(playable!.url, contains('/tx/song-42'));
      expect(playable.headers['Referer'], 'https://lx.example.com');
      await source.onDispose();
    },
  );

  test(
    'LX 音源拒绝无平台标识的曲目，避免用插件 id 误调脚本',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      await source.onInitialize();
      final track = Track.online(
        sourceId: 'lx:test',
        rawId: 'song-42',
        title: 'LX测试歌',
      );
      expect(await source.getPlayUrl(track), isNull);
      await source.onDispose();
    },
  );

  test(
    'LX 脚本 lyric action 返回歌词',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      await source.onInitialize();
      final lyric = await source.getLyric(makeTrack());
      expect(lyric, isNotNull);
      expect(lyric!.lrc, contains('LX歌词测试'));
      await source.onDispose();
    },
  );

  test(
    'LX 音源接受落雪短平台标识 wy/tx/kw/kg/mg',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      await source.onInitialize();
      final track = Track.online(
        sourceId: 'wy',
        rawId: 'song-77',
        title: '短标识测试歌',
      );
      final playable = await source.getPlayUrl(track);
      expect(playable, isNotNull);
      expect(playable!.url, contains('/wy/song-77'));
      await source.onDispose();
    },
  );

  test(
    'LX 音源传递平台专属取流字段（songmid/hash/copyrightId）',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      const script = r'''
        const { EVENT_NAMES, on } = globalThis.lx;
        on(EVENT_NAMES.request, ({ action, source, info }) => {
          if (action !== 'musicUrl') return Promise.reject('unsupported');
          var m = info.musicInfo || {};
          return Promise.resolve({
            url: 'https://lx.example.com/fields/' + [m.songmid, m.hash, m.copyrightId].join('-')
          });
        });
      ''';
      final source = JsMusicSource(
        id: 'lx:fields',
        displayName: 'LX字段测试',
        kind: 'lx',
        scriptSource: script,
      );
      await source.onInitialize();
      final playable = await source.getPlayUrl(
        Track.online(sourceId: 'tx', rawId: 'mid-123', title: '字段测试歌'),
      );
      expect(playable, isNotNull);
      expect(playable!.url, contains('mid-123'));
      await source.onDispose();
    },
  );

  test(
    'LX 音源无搜索能力：search 返回空列表而不抛错',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final source = makeSource();
      await source.onInitialize();
      final result = await source.search(const SearchQuery(keyword: '任意'));
      expect(result, isEmpty);
      await source.onDispose();
    },
  );

  // 回归测试：LX 宿主桥的请求回注必须使用 JSON 字符串。
  // 曾因传入对象字面量导致 JSON.parse("[object Object]") 抛
  // SyntaxError，所有依赖 lx.request() 的真实音源取流/歌词全部挂死。
  test(
    'LX request 宿主桥把 HTTP 响应正确回注给脚本并拿到播放地址',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final script = '''
        const { EVENT_NAMES, request, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ action, info }) => new Promise((resolve, reject) => {
          if (action !== 'musicUrl') return reject('unsupported');
          request('https://lx.example.com/api/url?id=' + encodeURIComponent(info.id),
            { method: 'GET' }, (err, resp, body) => {
              if (err) return reject(err);
              const data = JSON.parse(resp.body);
              resolve({ url: data.url, headers: { Referer: 'https://lx.example.com' } });
            });
        }));
        send(EVENT_NAMES.inited, { status: true, sources: { wy: { name: 'wy' } } });
      ''';
      final requested = <Uri>[];
      final client = MockClient((req) async {
        requested.add(req.url);
        return http.Response(
          '{"url":"https://cdn.example.test/real.m4a"}',
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final runtime = JsRuntime(sourceId: 'lx:request-bridge', httpClient: client);
      await runtime.load(script, kind: 'lx');
      final result = await runtime.callLx('musicUrl', {
        'source': 'wy',
        'info': {'id': 'song-99', 'musicInfo': {'id': 'song-99'}},
      });
      expect(requested, hasLength(1));
      expect(requested.single.toString(), contains('id=song-99'));
      expect(result, isA<Map>());
      expect((result as Map)['url'], 'https://cdn.example.test/real.m4a');
      runtime.dispose();
    },
  );

  test(
    'LX request 强制注入 lx-music UA（覆盖脚本的浏览器 UA），绕过上游反爬',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      String? capturedUa;
      final client = MockClient((req) async {
        capturedUa = req.headers['User-Agent'];
        return http.Response('{"url":"https://cdn.example.test/u.m4a"}', 200);
      });
      // 脚本显式传了浏览器 UA（玉宁熙给 metingapi 就是这么传的）。
      final script = '''
        const { EVENT_NAMES, request, on } = globalThis.lx;
        on(EVENT_NAMES.request, ({ action }) => new Promise((resolve, reject) => {
          request('https://lx.example.com/api/url',
            { headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0)' } },
            (err, resp) => err ? reject(err) : resolve(JSON.parse(resp.body)));
        }));
      ''';
      final runtime = JsRuntime(sourceId: 'lx:ua', httpClient: client);
      await runtime.load(script, kind: 'lx');
      final result = await runtime.callLx('musicUrl', {
        'source': 'wy',
        'info': {'id': 'x', 'musicInfo': {'id': 'x'}},
      });
      expect((result as Map)['url'], 'https://cdn.example.test/u.m4a');
      expect(capturedUa, 'lx-music-windows/2.12.6');
      runtime.dispose();
    },
  );

  test(
    'getPlayUrl 把 lx-music UA 传给播放引擎（脚本返回纯字符串 URL 也不裸奔）',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      const script = '''
        const { EVENT_NAMES, on } = globalThis.lx;
        on(EVENT_NAMES.request, ({ action }) =>
          Promise.resolve('https://lx.example.com/direct.m4a'));
      ''';
      final source = JsMusicSource(
        id: 'lx:ua-header',
        displayName: 'UA透传测试',
        kind: 'lx',
        scriptSource: script,
      );
      await source.onInitialize();
      final playable = await source.getPlayUrl(
        Track.online(sourceId: 'wy', rawId: 'x', title: 'UA透传'),
      );
      expect(playable, isNotNull);
      expect(playable!.url, 'https://lx.example.com/direct.m4a');
      expect(playable.headers['User-Agent'], 'lx-music-windows/2.12.6');
      await source.onDispose();
    },
  );

  test(
    'LX 沙箱提供 clearTimeout / btoa 等宿主能力，混淆脚本不再挂死',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      const script = '''
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ action }) => {
          if (action !== 'musicUrl') return Promise.reject('unsupported');
          const timer = setTimeout(function() {}, 1000);
          clearTimeout(timer);
          const encoded = btoa('mx');
          return Promise.resolve({ url: 'https://lx.example.com/' + encoded + '.m4a' });
        });
        send(EVENT_NAMES.inited, { status: true, sources: { wy: { name: 'wy' } } });
      ''';
      final source = JsMusicSource(
        id: 'lx:hostcaps',
        displayName: '宿主能力测试',
        kind: 'lx',
        scriptSource: script,
      );
      await source.onInitialize();
      final playable = await source.getPlayUrl(
        Track.online(sourceId: 'wy', rawId: 'x', title: '宿主能力'),
      );
      expect(playable, isNotNull);
      expect(playable!.url, contains('bXg='));
      await source.onDispose();
    },
  );
}
