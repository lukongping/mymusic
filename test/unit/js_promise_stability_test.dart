import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/js_runtime.dart';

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
  final hasDll = File('${testDir.path}/quickjs_c_bridge_plugin.dll').existsSync();

  test(
    '永不完成的 JS Promise 超时后不残留递归调度，后续调用仍正常',
    skip: hasDll ? false : '需先运行 flutter build windows --release',
    () async {
      final runtime = JsRuntime(
        sourceId: 'promise-stability-test',
        evalTimeout: const Duration(milliseconds: 250),
      );
      try {
        await runtime.load(
          r'''
          module.exports = {
            search: function() { return new Promise(function() {}); },
            getMediaSource: function(q) {
              return Promise.resolve({ url: 'https://example.test/a.mp3', headers: {} });
            }
          };
          ''',
          kind: 'mf',
        );

        await expectLater(
          runtime.call('search', const [{}]),
          throwsA(isA<StateError>().having(
            (e) => e.toString(),
            'message',
            contains('JS 调用超时'),
          )),
        );

        // 放行几个事件循环周期：旧实现的自递归定时器会在此持续累积栈帧。
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final ok = await runtime.call('getMediaSource', const [{}]);
        expect(ok, isA<Map>());
        expect((ok as Map)['url'], 'https://example.test/a.mp3');
      } finally {
        runtime.dispose();
      }
    },
    timeout: const Timeout(Duration(seconds: 20)),
  );
}
