import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/script/script_header.dart';
import 'package:mymusic/services/online_playlist_service.dart';

void main() {
  group('脚本头部元信息解析', () {
    test('解析 name/version/author/description', () {
      const src = '''
/*!
 * @name 星海音乐源
 * @description GDAPI | 聚合 | 全平台支持24FLAC
 * @version 3.2.12
 * @author 万去了
 */
globalThis.lx = {};
''';
      final info = ScriptHeaderInfo.parse(src);
      expect(info.name, '星海音乐源');
      expect(info.version, '3.2.12');
      expect(info.author, '万去了');
      expect(info.description, contains('GDAPI'));
      expect(info.hasAny, isTrue);
    });

    test('混淆脚本正文里的 @version 不被误当成元信息', () {
      // 元信息出现在扫描窗口之外时应忽略。
      final src = '${'x' * 2100}\n// @version 999\n';
      final info = ScriptHeaderInfo.parse(src);
      expect(info.version, isEmpty);
    });

    test('无头部注释时返回空信息', () {
      final info = ScriptHeaderInfo.parse('globalThis.lx = {};');
      expect(info.hasAny, isFalse);
    });
  });

  group('榜单数据', () {
    test('榜单 ID 唯一且非空', () {
      final ids = OnlinePlaylistService.rankings.map((r) => r.id).toList();
      expect(ids, isNotEmpty);
      expect(ids.toSet(), hasLength(ids.length));
      for (final id in ids) {
        expect(id, isNotEmpty);
      }
    });

    test('榜单名称与描述齐全', () {
      for (final r in OnlinePlaylistService.rankings) {
        expect(r.name, isNotEmpty);
        expect(r.description, isNotEmpty);
      }
    });
  });
}
