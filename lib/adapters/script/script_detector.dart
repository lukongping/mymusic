/// 脚本协议自动识别。
///
/// 用户手里的音源脚本来自不同生态（落雪 LX / MusicFree），
/// 文件名与内容都不统一。要求用户手动选「LX / MF」按钮极易选错，
/// 选错后脚本加载即失败，表现为「别的播放器能用、这里一个都不行」。
///
/// 这里按脚本源码里的强特征自动判定，判不准时默认 LX
/// （社区流通的 .js 音源绝大多数是 LX 协议）。
class ScriptDetector {
  /// 检测失败时返回 'lx'。
  static String detect(String source) {
    final lxScore = _score(source, const [
      'globalThis.lx',
      'window.lx',
      'EVENT_NAMES',
      'send(EVENT_NAMES.inited',
      'on(EVENT_NAMES.request',
      'lx-music',
      'qualitys',
    ]);
    final mfScore = _score(source, const [
      'module.exports',
      'exports.default',
      'getMediaSource',
      'getMusicSources',
      'importPlugin',
      'MusicFree',
      'platform:',
    ]);
    if (mfScore > lxScore) return 'mf';
    return 'lx';
  }

  static int _score(String source, List<String> needles) {
    var score = 0;
    for (final needle in needles) {
      if (source.contains(needle)) score++;
    }
    return score;
  }
}
