import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/adapters/playback/audioplayers_engine.dart';
import 'package:mymusic/contracts/playback_engine.dart';

void main() {
  group('切歌时迟到 stopped 事件的抑制', () {
    final now = DateTime(2026, 12, 7, 12, 0, 0);

    test('play 后 600ms 内、进度已推进的 stopped 被忽略', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.stopped,
          intentAt: now.subtract(const Duration(milliseconds: 200)),
          now: now,
          position: const Duration(seconds: 3),
        ),
        isTrue,
      );
    });

    test('play 后 600ms 内、进度已推进的 paused 被忽略', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.paused,
          intentAt: now.subtract(const Duration(milliseconds: 100)),
          now: now,
          position: const Duration(seconds: 1),
        ),
        isTrue,
      );
    });

    test('超出宽限窗口的 stopped 不再忽略', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.stopped,
          intentAt: now.subtract(const Duration(milliseconds: 900)),
          now: now,
          position: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });

    test('进度为 0 时（真实尚未开播）stopped 不忽略', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.stopped,
          intentAt: now.subtract(const Duration(milliseconds: 100)),
          now: now,
          position: Duration.zero,
        ),
        isFalse,
      );
    });

    test('playing 事件本身永不被忽略', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.playing,
          intentAt: now.subtract(const Duration(milliseconds: 50)),
          now: now,
          position: const Duration(seconds: 2),
        ),
        isFalse,
      );
    });

    test('没有 play 意图时不忽略任何事件', () {
      expect(
        AudioplayersEngine.shouldIgnoreLateStop(
          mapped: PlaybackState.stopped,
          intentAt: null,
          now: now,
          position: const Duration(seconds: 10),
        ),
        isFalse,
      );
    });
  });
}
