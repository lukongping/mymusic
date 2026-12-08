import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/services/local_library_service.dart';

void main() {
  test('本地文件 ID 稳定且与路径/大小一一对应', () {
    final a = LocalLibraryService.stableFileId('/music/song.mp3', 12345);
    final b = LocalLibraryService.stableFileId('/music/song.mp3', 12345);
    expect(a, b, reason: '相同路径与大小必须产生相同 ID');

    final c = LocalLibraryService.stableFileId('/music/song.mp3', 999);
    final d = LocalLibraryService.stableFileId('/music/other.mp3', 12345);
    expect(a, isNot(c), reason: '大小不同 ID 应不同');
    expect(a, isNot(d), reason: '路径不同 ID 应不同');
    expect(a, startsWith('local:'));
  });
}
