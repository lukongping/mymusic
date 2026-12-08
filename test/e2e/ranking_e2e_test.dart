import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/services/online_playlist_service.dart';

void main() {
  final runE2E = Platform.environment['RUN_E2E'] == '1';

  test(
    'E2E 网易云官方榜单真实取曲目',
    skip: runE2E ? false : '需真实外网，设置 RUN_E2E=1 显式运行',
    () async {
      HttpOverrides.global = null;
      final service = OnlinePlaylistService();
      var ok = 0;
      for (final rank in OnlinePlaylistService.rankings) {
        try {
          final tracks = await service.fetchTracks(rank.id, maxTracks: 5);
          // ignore: avoid_print
          print('E2E 榜单 ${rank.name} id=${rank.id} tracks=${tracks.length}');
          if (tracks.isNotEmpty) ok++;
        } catch (e) {
          // ignore: avoid_print
          print('E2E 榜单 ${rank.name} 失败: $e');
        }
      }
      service.dispose();
      // ignore: avoid_print
      print('E2E ===== 榜单可用 $ok/${OnlinePlaylistService.rankings.length} =====');
      expect(ok, greaterThanOrEqualTo(5), reason: '至少 5 个榜单应返回真实曲目');
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
