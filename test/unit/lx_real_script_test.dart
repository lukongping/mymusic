import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/js_source.dart';

/// 用使用者自行提供的落雪 LX 脚本做端到端加载验证。
/// 脚本文件不随仓库分发；设置 MYMUSIC_TEST_SOURCE_DIR 指向本地目录后才会运行。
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

  final testSourceDir = Platform.environment['MYMUSIC_TEST_SOURCE_DIR'];
  final sourceDir =
      testSourceDir != null && testSourceDir.isNotEmpty
          ? Directory(testSourceDir)
          : Directory('${Directory.current.path}/.local_test_sources');
  final scripts = sourceDir.existsSync()
      ? sourceDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.js'))
            .toList()
      : <File>[];

  // 已知限制：服务端下发 + 指纹绑定的强混淆脚本（如「独家音源-v5」），
  // 在非 Any Listen 客户端环境中初始化失败，经 Node V8 对照实验确认是
  // 脚本自身的环境依赖，不是宿主 shim 缺失。单测验证其给出明确错误文案，
  // 而不是静默 skip —— 静默 skip 会让"已修复"成为假象。
  const clientBoundScripts = {'独家音源-v5.js'};

  for (final script in scripts) {
    final name = script.uri.pathSegments.last;
    final bound = clientBoundScripts.contains(name);
    test(
      bound ? '客户端绑定脚本给出明确错误: $name' : '真实 LX 脚本加载成功: $name',
      skip: !hasDll ? '需先运行 flutter build windows --release' : false,
      () async {
        final content = await script.readAsString();
        final source = JsMusicSource(
          id: 'lx:real:$name',
          displayName: name,
          kind: 'lx',
          scriptSource: content,
        );
        if (bound) {
          try {
            await source.onInitialize();
            // 若将来脚本方解除了环境绑定，能加载反而是好事，不应失败。
            await source.onDispose();
          } catch (e) {
            expect(
              e.toString(),
              anyOf(
                contains('脚本初始化失败'),
                contains('脚本语法错误'),
              ),
              reason: '必须给出具体错误类型，不能是含糊的 not a function',
            );
            expect(
              e.toString(),
              isNot(equals('Bad state: 脚本语法错误: TypeError: not a function')),
            );
          }
          return;
        }
        await source.onInitialize();
        expect(source.meta.capabilities, contains('playUrl'));
        await source.onDispose();
      },
    );
  }

  if (scripts.isEmpty) {
    test('本机无真实脚本文件，跳过', () {}, skip: true);
  }
}
