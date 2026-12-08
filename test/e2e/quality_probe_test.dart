// ignore_for_file: avoid_print
/// 音质映射真实回归测试（需要真实网络）。
///
/// 防止「传 high/medium/low 给脚本」的旧 bug 回归。旧实现下星海等脚本
/// 把 high 回退到 hires/master，普通曲目取流失败；改成 320k/192k/128k 后
/// 才能精确命中脚本支持的码率。
///
/// 用法：RUN_E2E=1 flutter test test/e2e/quality_probe_test.dart
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/core/track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  final runE2E = Platform.environment['RUN_E2E'] == '1';
  test(
    '真实脚本：320k/192k 音质能取到可下载音频',
    skip: runE2E ? false : '需真实外网，设置 RUN_E2E=1 显式运行',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final path = Platform.environment['MYMUSIC_E2E_SOURCES_JSON'];
      if (path == null || path.isEmpty) {
        print('E2E 音质探针跳过：未设置 MYMUSIC_E2E_SOURCES_JSON');
        return;
      }
      final f = File(path);
      if (!f.existsSync()) {
        print('E2E 音质探针跳过：sources.json 不存在 (${f.path})');
        return;
      }
      final records = jsonDecode(f.readAsStringSync()) as List;
      final track = Track.online(
        sourceId: 'wy',
        rawId: '1416840490',
        title: '后来',
        artist: '刘若英',
      );

      var usableSources = 0;
      final details = <String>[];

      for (final rec in records) {
        if (rec['enabled'] != true) continue;
        final name = rec['name'] as String;
        final src = JsMusicSource(
          id: 'quality:${rec['id']}',
          displayName: name,
          kind: (rec['kind'] as String?) ?? 'lx',
          scriptSource: rec['content'] as String,
        );
        try {
          await src.onInitialize();
        } catch (_) {
          details.add('$name 加载失败');
          continue;
        }

        // 只测 320k 与 192k：这两档是修复重点，且能在合理时间内完成。
        for (final quality in const [
          TrackQuality.high,
          TrackQuality.medium,
        ]) {
          try {
            final p = await src
                .getPlayUrlWithQuality(track, quality)
                .timeout(const Duration(seconds: 20), onTimeout: () => null);
            if (p == null || p.url.isEmpty) {
              details.add('$name ${quality.name} 无地址');
              continue;
            }
            final r = await http.Client()
                .get(Uri.parse(p.url), headers: p.headers)
                .timeout(const Duration(seconds: 15));
            final ok = r.statusCode == 200 && r.bodyBytes.length > 10000;
            print(
              'E2E 音质 $name ${JsMusicSource.qualityTypeFor(quality)} '
              '-> http=${r.statusCode} bytes=${r.bodyBytes.length}'
              ' ${ok ? 'OK' : 'FAIL'}',
            );
            if (ok) {
              usableSources++;
              break; // 该源有一档可用即可，不必继续耗网络
            }
          } catch (e) {
            final msg = e.toString();
            final clipped = msg.length > 60 ? msg.substring(0, 60) : msg;
            details.add('$name ${quality.name} $clipped');
          }
        }
        await src.onDispose();
      }

      print('E2E 音质 ===== 可用音源数=$usableSources =====');
      for (final d in details) {
        print('E2E 音质 明细: $d');
      }
      expect(
        usableSources,
        greaterThan(0),
        reason: '码率映射后仍无可用音源。明细：${details.join('; ')}',
      );
    },
  );
}
