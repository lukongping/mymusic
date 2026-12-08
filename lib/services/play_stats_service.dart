import 'dart:async';

import 'package:flutter/foundation.dart';

/// 播放统计：累计播放时长（秒）与播放次数，按天记录。
/// 由能力层订阅播放进度与开始事件驱动，UI 只读展示。
class PlayStatsService {
  /// key: yyyy-MM-dd → 秒
  final ValueNotifier<Map<String, int>> secondsByDay =
      ValueNotifier<Map<String, int>>(<String, int>{});
  final ValueNotifier<int> totalPlays = ValueNotifier<int>(0);

  /// 写入偏好回调（由 AppContainer 注入，避免依赖存储实现）。
  final Future<void> Function(Map<String, dynamic> data)? persist;

  PlayStatsService({this.persist});

  String get _today {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  StreamSubscription<Duration>? _secSub;
  int _lastPositionSec = 0;

  /// 订阅进度流累计时长：只在 position 增量在合理范围（0~3 秒）时累加，
  /// 避免 seek 跳变把时长算爆。
  void startCounting(Stream<Duration> positionStream) {
    _secSub?.cancel();
    _secSub = positionStream.listen(_onPosition);
  }

  void _onPosition(Duration position) {
    final sec = position.inSeconds;
    final delta = sec - _lastPositionSec;
    _lastPositionSec = sec;
    if (delta <= 0 || delta > 3) return;
    final now = Map<String, int>.from(secondsByDay.value);
    now[_today] = (now[_today] ?? 0) + delta;
    secondsByDay.value = now;
  }

  void recordPlay() {
    totalPlays.value++;
  }

  Map<String, dynamic> toJson() => {
    'secondsByDay': secondsByDay.value,
    'totalPlays': totalPlays.value,
  };

  void restore(Map<String, dynamic> data) {
    final raw = data['secondsByDay'];
    if (raw is Map) {
      secondsByDay.value = raw.map(
        (k, v) => MapEntry(k.toString(), (v as num).toInt()),
      );
    }
    totalPlays.value = (data['totalPlays'] as num?)?.toInt() ?? 0;
  }

  /// 今日播放秒数。
  int get todaySeconds => secondsByDay.value[_today] ?? 0;

  void dispose() {
    _secSub?.cancel();
    secondsByDay.dispose();
    totalPlays.dispose();
  }
}
