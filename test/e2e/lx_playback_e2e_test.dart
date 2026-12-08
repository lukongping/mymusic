// ignore_for_file: avoid_print
/// LX 音源端到端真实验证（需要真实网络）。
///
/// 与单元测试分离：单元测试里 flutter_test 会把 HttpClient 替换成假实现
/// （所有请求返回虚构的 400），无法验证取流。这里在 setUpAll 里把
/// HttpOverrides.global 置空恢复真实网络，跑完整链路：
///   加载用户真实脚本 -> getPlayUrl -> 播放器带 UA 请求 URL -> 下载到音频。
///
/// 用法：RUN_E2E=1 MYMUSIC_E2E_SOURCES_JSON=/path/to/sources.json \
///       flutter test test/e2e/lx_playback_e2e_test.dart
/// 数据源由使用者自行提供，项目不内置任何音源。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/contracts/music_source.dart';
import 'package:mymusic/core/track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // flutter_test 默认注入假 HttpClient（全是 400），这里恢复真实网络。
  setUpAll(() {
    HttpOverrides.global = null;
  });

  final runE2E = Platform.environment['RUN_E2E'] == '1';
  test(
    '真实脚本端到端：至少一个启用音源能取流并下载到音频数据',
    skip: runE2E ? false : '需真实外网，设置 RUN_E2E=1 显式运行',
    // 多个音源逐个探测（含失败源），默认 30s 不够，显式放宽。
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
    const ua = 'lx-music-windows/2.12.6';

    // 0. 网络连通性探针
    final probe = await http.Client()
        .get(
          Uri.parse(
            'https://metingapi.nanorocky.top/?server=netease&type=url&br=128&id=1416840490',
          ),
          headers: {'User-Agent': ua},
        )
        .timeout(const Duration(seconds: 15));
    print('E2E 网络探针: status=${probe.statusCode} bytes=${probe.bodyBytes.length}');
    expect(probe.statusCode, 200, reason: '基础网络不通，无法做端到端验证');

    final path = Platform.environment['MYMUSIC_E2E_SOURCES_JSON'];
    if (path == null || path.isEmpty) {
      print('E2E 跳过：未设置 MYMUSIC_E2E_SOURCES_JSON（由使用者自行提供音源）');
      return;
    }
    final f = File(path);
    if (!f.existsSync()) {
      print('E2E 跳过：sources.json 不存在 (${f.path})');
      return;
    }
    final records = jsonDecode(f.readAsStringSync()) as List;
    final track = Track.online(
      sourceId: 'wy',
      rawId: '1416840490',
      title: '后来',
      artist: '刘若英',
    );

    int playableCount = 0;
    int audioCount = 0;
    final failures = <String>[];

    for (final rec in records) {
      if (rec['enabled'] != true) continue;
      final name = rec['name'] as String;
      print('E2E ===== $name =====');

      final src = JsMusicSource(
        id: 'e2e:${rec['id']}',
        displayName: name,
        kind: (rec['kind'] as String?) ?? 'lx',
        scriptSource: rec['content'] as String,
      );

      try {
        await src.onInitialize();
      } catch (e) {
        print('E2E  加载失败: $e');
        failures.add('$name 加载失败: $e');
        continue;
      }
      print('E2E  脚本加载: OK');

      PlayableResult? p;
      try {
        p = await src
            .getPlayUrl(track)
            .timeout(const Duration(seconds: 35), onTimeout: () => null);
      } catch (e) {
        print('E2E  取流失败: $e');
        failures.add('$name 取流失败: $e');
        continue;
      }
      if (p == null || p.url.isEmpty) {
        print('E2E  取流失败: 无播放地址');
        failures.add('$name 取流失败: 无地址');
        continue;
      }
      playableCount++;
      print('E2E  取流 OK: ${p.url.substring(0, p.url.length.clamp(0, 90))}');
      print('E2E  请求头: ${p.headers}');

      // 用脚本返回的 headers（含注入的 lx-music UA）真实请求播放地址。
      try {
        final ar = await http.Client()
            .get(
              Uri.parse(p.url),
              headers: p.headers.isEmpty ? {'User-Agent': ua} : p.headers,
            )
            .timeout(const Duration(seconds: 20));
        final ct = ar.headers['content-type'] ?? '';
        final ok = ar.statusCode == 200 && ar.bodyBytes.length > 10000;
        print('E2E  下载音频: status=${ar.statusCode} bytes=${ar.bodyBytes.length} ct=$ct');
        if (ok) {
          audioCount++;
        } else {
          failures.add('$name 下载音频异常: ${ar.statusCode} ${ar.bodyBytes.length}B $ct');
        }
      } catch (e) {
        print('E2E  下载音频失败: $e');
        failures.add('$name 下载失败: $e');
      }
      await src.onDispose();
    }

    print('E2E ===== 汇总: 可取流=$playableCount 可播放=$audioCount =====');
    for (final ff in failures) {
      print('E2E  失败: $ff');
    }

    // 核心断言：至少一个启用音源能真正下载到音频。
    expect(
      audioCount,
      greaterThan(0),
      reason: '没有任何启用音源能下载到音频。失败明细：${failures.join('; ')}',
    );
  });
}
