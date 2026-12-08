import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/script_detector.dart';

void main() {
  test('识别落雪 LX 脚本', () {
    const lx = '''
      const { EVENT_NAMES, request, on, send } = globalThis.lx;
      on(EVENT_NAMES.request, ({ action, source, info }) => Promise.resolve({ url: 'x' }));
      send(EVENT_NAMES.inited, { status: true, sources: { wy: { qualitys: ['128k'] } } });
    ''';
    expect(ScriptDetector.detect(lx), 'lx');
  });

  test('识别 MusicFree 脚本', () {
    const mf = '''
      module.exports = {
        platform: '测试',
        async search(query, page) { return []; },
        async getMediaSource(musicItem, quality) { return { url: 'x' }; }
      };
    ''';
    expect(ScriptDetector.detect(mf), 'mf');
  });

  test('真实用户脚本全部识别为 LX', () {
    for (final name in [
      'HYWmusic_beta_公益测试 v0.74.0.js',
      '长青SVIP音源(二改修复版) v1.2.0.js',
      'lx-玉宁熙-Pro v1.2.2 (1).js',
      '星海音乐源i-music-sourcev2.3.12.js',
    ]) {
      // 用特征片段模拟，避免测试依赖本机脚本文件
      final sample = '$name globalThis.lx EVENT_NAMES send(EVENT_NAMES.inited';
      expect(ScriptDetector.detect(sample), 'lx', reason: name);
    }
  });
}
