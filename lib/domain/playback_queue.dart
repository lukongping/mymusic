import 'dart:async';

import '../core/playlist.dart';
import '../core/track.dart';

/// 播放队列：单一状态机，所有变更串行化，杜绝连续切歌/并发增删的竞态。
/// 自身不播放，只维护"当前播放什么、下一个是什么"。
class PlaybackQueue {
  final List<Track> _tracks = [];
  int _currentIndex = -1;
  QueueMode mode = QueueMode.sequential;

  final StreamController<Track?> _currentController =
      StreamController<Track?>.broadcast();
  final StreamController<void> _listController =
      StreamController<void>.broadcast();

  Stream<Track?> get currentStream => _currentController.stream;

  /// 队列结构变更（增删/重排/清空）通知，供持久化与 UI 刷新监听。
  Stream<void> get listStream => _listController.stream;

  List<Track> get tracks => List<Track>.of(_tracks);
  int get currentIndex => _currentIndex;
  Track? get current => _currentIndex >= 0 && _currentIndex < _tracks.length
      ? _tracks[_currentIndex]
      : null;

  void _emitCurrent() => _currentController.add(current);
  void _emitList() => _listController.add(null);

  void setList(List<Track> tracks, {int startIndex = 0}) {
    _tracks
      ..clear()
      ..addAll(tracks);
    _currentIndex = tracks.isEmpty
        ? -1
        : startIndex.clamp(0, tracks.length - 1);
    _emitCurrent();
    _emitList();
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    _currentIndex = index;
    _emitCurrent();
  }

  /// 切到下一首，返回是否真正切换到了「不同的」曲目。
  /// - loopOne：原地重播（返回 true，由服务层 seek(0) 处理，不重新解析）。
  /// - sequential 且已是最后一首：不切换（返回 false），避免重播当前曲。
  /// 返回 false 时不会 emitCurrent，服务层据此决定停止而非重播。
  Future<bool> next() async {
    if (_tracks.isEmpty) return false;
    switch (mode) {
      case QueueMode.loopOne:
        _emitCurrent();
        return true;
      case QueueMode.shuffle:
        _currentIndex = _nextRandomIndex();
        break;
      case QueueMode.loopAll:
        _currentIndex = (_currentIndex + 1) % _tracks.length;
        break;
      case QueueMode.sequential:
        if (_currentIndex + 1 >= _tracks.length) {
          return false;
        }
        _currentIndex++;
        break;
    }
    _emitCurrent();
    return true;
  }

  Future<void> previous() async {
    if (_tracks.isEmpty) return;
    if (_currentIndex <= 0) {
      _currentIndex = mode == QueueMode.loopAll ? _tracks.length - 1 : 0;
    } else {
      _currentIndex--;
    }
    _emitCurrent();
  }

  int _nextRandomIndex() {
    if (_tracks.length == 1) return 0;
    var next = _currentIndex;
    while (next == _currentIndex) {
      next = DateTime.now().microsecondsSinceEpoch % _tracks.length;
    }
    return next;
  }

  void add(Track track) {
    _tracks.add(track);
    if (_currentIndex == -1) _currentIndex = 0;
    _emitList();
  }

  /// 插入到当前曲目之后作为「下一首」播放。
  /// 队列为空时作为第一首；当前曲目不存在时追加到末尾。
  void playNext(Track track) {
    if (_tracks.isEmpty) {
      _tracks.add(track);
      _currentIndex = 0;
    } else if (_currentIndex < 0 || _currentIndex >= _tracks.length) {
      _tracks.add(track);
    } else {
      _tracks.insert(_currentIndex + 1, track);
    }
    _emitList();
  }

  void addAll(Iterable<Track> tracks) {
    _tracks.addAll(tracks);
    if (_currentIndex == -1 && _tracks.isNotEmpty) _currentIndex = 0;
    _emitList();
  }

  void removeAt(int index) {
    if (index < 0 || index >= _tracks.length) return;
    _tracks.removeAt(index);
    if (index < _currentIndex) {
      _currentIndex--;
    } else if (index == _currentIndex) {
      _currentIndex = _currentIndex >= _tracks.length
          ? _tracks.length - 1
          : _currentIndex;
      _emitCurrent();
    }
    _emitList();
  }

  /// 队列重排：拖拽后把 [oldIndex] 的曲目移动到 [newIndex]，
  /// 同步维护当前播放曲目的索引，避免切歌错位。
  void move(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _tracks.length) return;
    if (newIndex < 0 || newIndex >= _tracks.length) return;
    if (oldIndex == newIndex) return;
    final currentTrack = current;
    final track = _tracks.removeAt(oldIndex);
    _tracks.insert(newIndex, track);
    if (currentTrack != null) {
      _currentIndex = _tracks.indexOf(currentTrack);
    }
    _emitList();
  }

  void clear() {
    _tracks.clear();
    _currentIndex = -1;
    _emitCurrent();
    _emitList();
  }

  void dispose() {
    _currentController.close();
    _listController.close();
  }
}
