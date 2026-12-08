import 'package:flutter_test/flutter_test.dart';

import 'package:mymusic/core/lyric.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/domain/lyric_matcher.dart';

void main() {
  test('LRC 解析与定位', () {
    const lrc = '[00:12.00]第一行\n[00:24.50]第二行\n[01:00.00]第三行';
    final lyric = Lyric.parseLrc(lrc);
    expect(lyric.lines.length, 3);
    expect(lyric.indexAt(const Duration(seconds: 13)), 0);
    expect(lyric.indexAt(const Duration(seconds: 25)), 1);
    expect(lyric.indexAt(const Duration(seconds: 5)), -1);
  });

  test('QRC 逐字解析', () {
    const qrc = '<00:01.00>我<00:02.00>爱<00:03.00>你';
    final lyric = Lyric.parseQrc(qrc);
    expect(lyric.isQrc, true);
    expect(lyric.lines.length, 1);
    expect(lyric.lines.first.words?.length, 3);
    expect(lyric.lines.first.text, '我爱你');
  });

  test('Track 指纹去重', () {
    final a = Track.online(
      sourceId: 'a',
      rawId: '1',
      title: 'Hello',
      artist: 'A',
      duration: const Duration(seconds: 200),
    );
    final b = Track.online(
      sourceId: 'b',
      rawId: '2',
      title: 'hello',
      artist: 'a',
      duration: const Duration(seconds: 200),
    );
    expect(a.fingerprint, b.fingerprint);
  });

  test('歌词匹配归一化', () {
    final a = Track.online(
      sourceId: 'a',
      rawId: '1',
      title: '稻香 (Live)',
      artist: '周杰伦',
      duration: const Duration(seconds: 223),
    );
    final b = Track.online(
      sourceId: 'b',
      rawId: '2',
      title: '稻香',
      artist: '周杰伦',
      duration: const Duration(seconds: 224),
    );
    expect(LyricMatcher.isMatch(a, b), true);
  });
}
