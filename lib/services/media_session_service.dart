import 'dart:async';

import 'package:flutter_media_session/flutter_media_session.dart' as ms;

import '../contracts/errors.dart';
import '../core/playlist.dart';
import '../core/track.dart';
import 'playback_service.dart';

/// 系统媒体会话服务：把应用播放状态同步到 Windows SMTC / macOS Now Playing /
/// Linux MPRIS，并接收系统媒体键、耳机按键、任务栏控件的控制。
///
/// 只依赖 PlaybackService 门面，不碰具体播放引擎（符合六层架构）。
class MediaSessionService {
  final PlaybackService playback;
  bool _activated = false;
  final List<StreamSubscription> _subs = [];
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  PlaybackState _appState = PlaybackState.idle;
  double _speed = 1.0;

  MediaSessionService({required this.playback});

  Future<void> initialize() async {
    if (_activated) return;
    try {
      await ms.FlutterMediaSession().activate();
      _activated = true;
    } catch (_) {
      // 平台不支持媒体会话时静默降级，不影响本地播放。
      return;
    }

    // 系统控件 → 应用控制
    ms.FlutterMediaSession().setActionHandler(
      onPlay: () => playback.play(),
      onPause: () => playback.pause(),
      onSkipToNext: () => playback.next(),
      onSkipToPrevious: () => playback.previous(),
      onSeekTo: (pos) => playback.seek(pos),
      onStop: () => playback.pause(),
    );

    // 应用状态 → 系统会话
    _subs.add(playback.queue.currentStream.listen(_onTrackChanged));
    _subs.add(playback.stateStream.listen(_onStateChanged));
    _subs.add(playback.progressStream.listen(_onProgress));

    final current = playback.queue.current;
    if (current != null) await _pushMetadata(current);
  }

  Future<void> _onTrackChanged(Track? track) async {
    if (track != null) await _pushMetadata(track);
  }

  Future<void> _pushMetadata(Track track) async {
    if (!_activated) return;
    try {
      await ms.FlutterMediaSessionPlatform.instance.updateMetadata(
        ms.MediaMetadata(
          title: track.title,
          artist: track.artist.isEmpty ? null : track.artist,
          album: track.album,
          artworkUri: track.artworkUrl,
          duration: track.duration > Duration.zero ? track.duration : null,
        ),
      );
    } catch (_) {}
    await _pushState();
  }

  void _onStateChanged(PlaybackState state) {
    _appState = state;
    _pushState();
  }

  void _onProgress(ProgressEvent event) {
    _position = event.position;
    _duration = event.duration > Duration.zero ? event.duration : _duration;
    _pushState();
  }

  void setSpeed(double speed) {
    _speed = speed;
    _pushState();
  }

  Future<void> _pushState() async {
    if (!_activated) return;
    final status = switch (_appState) {
      PlaybackState.playing => ms.PlaybackStatus.playing,
      PlaybackState.loading => ms.PlaybackStatus.buffering,
      PlaybackState.paused => ms.PlaybackStatus.paused,
      PlaybackState.completed => ms.PlaybackStatus.ended,
      PlaybackState.error => ms.PlaybackStatus.error,
      _ => ms.PlaybackStatus.idle,
    };
    final mode = playback.queue.mode;
    try {
      await ms.FlutterMediaSessionPlatform.instance.updatePlaybackState(
        ms.PlaybackState(
          status: status,
          position: _position,
          speed: _speed,
          bufferedPosition: _duration,
          repeatMode: switch (mode) {
            QueueMode.loopOne => ms.MediaRepeatMode.one,
            QueueMode.loopAll => ms.MediaRepeatMode.all,
            _ => ms.MediaRepeatMode.none,
          },
          shuffleModeEnabled: mode == QueueMode.shuffle,
        ),
      );
    } catch (_) {}
  }

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    if (_activated) {
      ms.FlutterMediaSession().clearActionHandler();
      try {
        await ms.FlutterMediaSession().deactivate();
      } catch (_) {}
      _activated = false;
    }
  }
}
