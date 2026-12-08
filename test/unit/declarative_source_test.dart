import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/declarative/declarative_source.dart';
import 'package:mymusic/adapters/network/http_network.dart';

void main() {
  const yaml = '''
id: demo
name: 演示音源
version: 1.0.0
baseUrl: https://example.com
endpoints:
  search: /search
mapping:
  songs: data
''';

  test('声明式音源插件 id 使用传入的 pluginId，与 SourceRecord.id 一致', () {
    final config = DeclarativeConfig.fromYaml(yaml);
    final source = DeclarativeSource(
      config: config,
      network: HttpNetwork(),
      pluginId: 'yaml:demo',
    );
    expect(
      source.meta.id,
      'yaml:demo',
      reason: '插件 id 必须与记录 id 一致，否则删除/停用无法卸载插件',
    );
  });

  test('未传 pluginId 时保持旧的 declarative: 前缀（向后兼容）', () {
    final config = DeclarativeConfig.fromYaml(yaml);
    final source = DeclarativeSource(config: config, network: HttpNetwork());
    expect(source.meta.id, 'declarative:demo');
  });
}
