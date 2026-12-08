import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/js_source.dart';
import 'package:mymusic/services/online_source_import_service.dart';

/// 自定义在线源端到端验证。
///
/// 本项目不内置、不推荐、不提供任何音源地址；只有用户在环境变量中
/// 显式提供 MYMUSIC_TEST_SOURCE_URL 时才运行，URL 不会被写入代码或文档。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final url = Platform.environment['MYMUSIC_TEST_SOURCE_URL']?.trim() ?? '';
  final runE2E = Platform.environment['RUN_E2E'] == '1' && url.isNotEmpty;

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
    'E2E 用户自行提供的在线源链接可下载并被识别加载',
    skip: !runE2E || !hasDll
        ? '需 RUN_E2E=1、MYMUSIC_TEST_SOURCE_URL 且先运行 flutter build windows --release'
        : false,
    () async {
      HttpOverrides.global = null;
      final service = OnlineSourceImportService();
      final result = await service.fetch(url);
      expect(result.bytes, greaterThan(100));
      final source = JsMusicSource(
        id: result.sourceId(),
        displayName: result.name,
        kind: result.kind,
        scriptSource: result.content,
      );
      try {
        await source.onInitialize();
        // ignore: avoid_print
        print('E2E 自定义源：${result.name} v${result.header.version} 初始化成功');
      } finally {
        await source.onDispose();
        service.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
