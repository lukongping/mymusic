/// 歌词行：时间轴 + 文本，QRC 时 words 承载逐字时间戳。
class LyricLine {
  final Duration time;
  final String text;
  final List<LyricWord>? words;

  const LyricLine({required this.time, required this.text, this.words});
}

class LyricWord {
  final Duration time;
  final Duration duration;
  final String text;

  const LyricWord({
    required this.time,
    required this.duration,
    required this.text,
  });
}

/// 解析后的歌词：支持逐行 LRC、逐字 QRC、翻译双行。
class Lyric {
  final List<LyricLine> lines;
  final List<LyricLine>? translation;
  final bool isQrc;

  const Lyric({required this.lines, this.translation, this.isQrc = false});

  bool get isEmpty => lines.isEmpty;

  /// 根据播放进度定位当前行索引；-1 表示尚未开始。
  int indexAt(Duration position) {
    if (lines.isEmpty) return -1;
    var lo = 0;
    var hi = lines.length - 1;
    var result = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].time <= position) {
        result = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return result;
  }

  /// 解析 LRC 文本。支持 [mm:ss.xx] 与 [mm:ss:xx] 格式。
  static Lyric parseLrc(String content) {
    final lines = <LyricLine>[];
    final translation = <LyricLine>[];
    final tagPattern = RegExp(r'\[(\d{1,3}):(\d{2})[.:](\d{1,3})\]');

    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final matches = tagPattern.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;
      final text = rawLine
          .replaceAll(tagPattern, '')
          .replaceAll(RegExp(r'^\s+|\s+$'), '');
      if (text.isEmpty) continue;
      for (final m in matches) {
        final min = int.tryParse(m.group(1)!) ?? 0;
        final sec = int.tryParse(m.group(2)!) ?? 0;
        final frac = m.group(3)!;
        final fracMs = (frac.length == 3
            ? int.tryParse(frac) ?? 0
            : (int.tryParse(frac) ?? 0) * 10);
        final time = Duration(minutes: min, seconds: sec, milliseconds: fracMs);
        // 简易翻译识别：同一时间轴出现两条文本，第二条归入翻译。
        final sameTime = lines.where((l) => l.time == time).toList();
        if (sameTime.isNotEmpty && translation.isEmpty) {
          translation.add(LyricLine(time: time, text: text));
        } else {
          lines.add(LyricLine(time: time, text: text));
        }
      }
    }

    lines.sort((a, b) => a.time.compareTo(b.time));
    translation.sort((a, b) => a.time.compareTo(b.time));
    return Lyric(
      lines: lines,
      translation: translation.isEmpty ? null : translation,
    );
  }

  /// 解析 QRC 文本：<mm:ss.xx>字<mm:ss.xx>字...
  static Lyric parseQrc(String content) {
    final lines = <LyricLine>[];
    final tagPattern = RegExp(r'<(\d{1,3}):(\d{2})[.:](\d{1,3})>');

    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final matches = tagPattern.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;
      final words = <LyricWord>[];
      for (var i = 0; i < matches.length; i++) {
        final m = matches[i];
        final min = int.tryParse(m.group(1)!) ?? 0;
        final sec = int.tryParse(m.group(2)!) ?? 0;
        final frac = m.group(3)!;
        final fracMs = frac.length == 3
            ? int.tryParse(frac) ?? 0
            : (int.tryParse(frac) ?? 0) * 10;
        final time = Duration(minutes: min, seconds: sec, milliseconds: fracMs);
        final start = m.end;
        final end = i + 1 < matches.length
            ? matches[i + 1].start
            : rawLine.length;
        final text = rawLine.substring(start, end).trim();
        final nextTime = i + 1 < matches.length
            ? _parseTag(matches[i + 1])
            : time + const Duration(seconds: 1);
        words.add(LyricWord(time: time, duration: nextTime - time, text: text));
      }
      if (words.isEmpty) continue;
      lines.add(
        LyricLine(
          time: words.first.time,
          text: words.map((w) => w.text).join(),
          words: words,
        ),
      );
    }
    lines.sort((a, b) => a.time.compareTo(b.time));
    return Lyric(lines: lines, isQrc: true);
  }

  static Duration _parseTag(RegExpMatch m) {
    final min = int.tryParse(m.group(1)!) ?? 0;
    final sec = int.tryParse(m.group(2)!) ?? 0;
    final frac = m.group(3)!;
    final fracMs = frac.length == 3
        ? int.tryParse(frac) ?? 0
        : (int.tryParse(frac) ?? 0) * 10;
    return Duration(minutes: min, seconds: sec, milliseconds: fracMs);
  }
}
