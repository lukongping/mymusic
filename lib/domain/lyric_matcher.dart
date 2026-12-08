import '../contracts/music_source.dart';
import '../core/lyric.dart';
import '../core/track.dart';

/// 歌词匹配来源优先级：本地同名文件 -> 内嵌标签 -> 插件 -> 缓存。
/// 匹配策略：标题+艺人归一化 + 时长容差。
class LyricMatcher {
  /// 归一化用于匹配的字符串：去空格、括号内容、大小写。
  static String normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'[（(【\[].*?[)）】\]]'), '')
        .replaceAll(RegExp(r'[\s_\-]'), '')
        .trim();
  }

  /// 判断两个曲目是否匹配（标题+艺人归一化相等，时长容差 3 秒）。
  static bool isMatch(Track a, Track b) {
    if (normalize(a.title) != normalize(b.title)) return false;
    if (a.artist.isNotEmpty &&
        b.artist.isNotEmpty &&
        normalize(a.artist) != normalize(b.artist)) {
      return false;
    }
    final diff = (a.duration - b.duration).inSeconds.abs();
    return diff <= 3;
  }

  /// 解析歌词原文：QRC 优先，否则 LRC。
  static Lyric parse(String raw) {
    if (raw.contains(RegExp(r'<\d{1,3}:\d{2}[.:]\d{1,3}>'))) {
      return Lyric.parseQrc(raw);
    }
    return Lyric.parseLrc(raw);
  }

  /// 从多个候选中选最佳匹配（归一化相似度最高）。
  static Track? bestMatch(Track target, Iterable<Track> candidates) {
    Track? best;
    var bestScore = 0.0;
    for (final c in candidates) {
      if (isMatch(target, c)) {
        final score = _similarity(normalize(target.title), normalize(c.title));
        if (score > bestScore) {
          bestScore = score;
          best = c;
        }
      }
    }
    return best;
  }

  static double _similarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final maxLen = a.length > b.length ? a.length : b.length;
    var matches = 0;
    final bChars = b.split('');
    for (var i = 0; i < a.length; i++) {
      if (bChars.contains(a[i])) matches++;
    }
    return matches / maxLen;
  }

  /// 将插件返回的 LyricResult 转成 Lyric（优先 QRC）。
  static Lyric? fromResult(LyricResult? result) {
    if (result == null || result.isEmpty) return null;
    if (result.qrc != null && result.qrc!.isNotEmpty) {
      return Lyric.parseQrc(result.qrc!);
    }
    if (result.lrc != null && result.lrc!.isNotEmpty) {
      final lyric = Lyric.parseLrc(result.lrc!);
      if (result.translation != null) {
        final trans = Lyric.parseLrc(result.translation!);
        return Lyric(
          lines: lyric.lines,
          translation: trans.lines,
          isQrc: false,
        );
      }
      return lyric;
    }
    return null;
  }
}
