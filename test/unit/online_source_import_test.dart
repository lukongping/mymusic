import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mymusic/services/online_source_import_service.dart';

void main() {
  group('在线音源链接导入', () {
    test('空白链接在请求前被拒绝', () async {
      final service = OnlineSourceImportService(
        client: MockClient((_) async => http.Response('should not fetch', 200)),
      );
      expect(
        service.fetch('   '),
        throwsA(isA<FormatException>()),
      );
    });

    test('真实下载内容被识别为 LX 脚本并提取元信息', () async {
      const script = '''
/*!
 * @name 非常岛音乐源
 * @description 聚合 | 全平台
 * @version 3.2.12
 * @author 万去了
 */
globalThis.lx = {};
EVENT_NAMES.inited = 'inited';
''';
      final service = OnlineSourceImportService(
        client: MockClient((request) async {
          expect(request.url.host, 'raw.githubusercontent.com');
          return http.Response.bytes(utf8.encode(script), 200);
        }),
      );
      final result = await service.fetch(
        'https://raw.githubusercontent.com/user/repo/main/source.js',
      );
      expect(result.kind, 'lx');
      expect(result.name, '非常岛音乐源');
      expect(result.header.version, '3.2.12');
      expect(result.header.author, '万去了');
      expect(result.bytes, utf8.encode(script).length);
      expect(result.sourceId(), startsWith('lx:rawgithubusercontentcom-'));
    });

    test('非 HTTP 链接在请求前被拒绝', () async {
      final service = OnlineSourceImportService(
        client: MockClient((_) async => http.Response('should not fetch', 200)),
      );
      expect(
        service.fetch('javascript:alert(1)'),
        throwsA(isA<FormatException>()),
      );
    });

    test('HTTP 失败与空内容不伪装为导入成功', () async {
      final failed = OnlineSourceImportService(
        client: MockClient((_) async => http.Response('not found', 404)),
      );
      expect(failed.fetch('https://x.test/a.js'), throwsA(isA<StateError>()));

      final empty = OnlineSourceImportService(
        client: MockClient((_) async => http.Response('  ', 200)),
      );
      expect(
        empty.fetch('https://x.test/a.js'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
