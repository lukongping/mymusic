import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../contracts/errors.dart';
import '../../core/playlist.dart';
import '../../services/app_container.dart';
import 'lyric_view.dart';
import 'now_playing_panel.dart';
import 'queue_panel.dart';
import 'track_artwork.dart';

/// 底部播放条：播放控制 + 可拖动进度 + 音量 + 模式 + 倍速 + 队列 + 歌词入口。
class MiniPlayer extends StatefulWidget {
  final AppContainer container;

  /// 有右侧常驻面板时，队列/歌词按钮直接切换面板；窄窗口回退到弹窗。
  final ValueChanged<NowPlayingTab>? onOpenPanel;

  const MiniPlayer({super.key, required this.container, this.onOpenPanel});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  final List<StreamSubscription> _subs = [];

  PlaybackState _state = PlaybackState.idle;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _dragTarget = Duration.zero;
  bool _dragging = false;
  double _volume = 1.0;
  double _speed = 1.0;
  QueueMode _mode = QueueMode.sequential;

  @override
  void initState() {
    super.initState();
    _mode = widget.container.queue.mode;
    _speed = widget.container.currentSpeed;
    widget.container.prefs.volume().then((v) {
      if (mounted) setState(() => _volume = v);
    });
    _subs.add(
      widget.container.playback.stateStream.listen((s) {
        if (mounted) setState(() => _state = s);
      }),
    );
    _subs.add(
      widget.container.playback.progressStream.listen((e) {
        if (!mounted) return;
        if (_dragging) {
          // 拖动中只更新时长，进度由 _dragTarget 驱动，避免条回弹。
          if (e.duration != _duration) setState(() => _duration = e.duration);
          return;
        }
        setState(() {
          _position = e.position;
          _duration = e.duration;
        });
      }),
    );
    _subs.add(
      widget.container.playback.errorStream.listen((error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('播放错误：${error.message}')));
        }
      }),
    );
    _subs.add(
      widget.container.playback.queue.currentStream.listen((_) {
        if (mounted) setState(() {});
      }),
    );
    // 空队列加入首曲时只发 listStream（不发 currentStream，避免误自动播放），
    // 这里也刷新显示，让播放条立即反映新加入的曲目。
    _subs.add(
      widget.container.playback.queue.listStream.listen((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  String get _title => widget.container.playback.queue.current?.title ?? '未播放';
  String get _artist => widget.container.playback.queue.current?.artist ?? '';

  IconData get _modeIcon => switch (_mode) {
    QueueMode.loopOne => Icons.repeat_one,
    QueueMode.loopAll => Icons.repeat,
    QueueMode.shuffle => Icons.shuffle,
    QueueMode.sequential => Icons.linear_scale,
  };

  String get _modeLabel => _labelOf(_mode);

  String _labelOf(QueueMode mode) => switch (mode) {
    QueueMode.loopOne => '单曲循环',
    QueueMode.loopAll => '列表循环',
    QueueMode.shuffle => '随机播放',
    QueueMode.sequential => '顺序播放',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPlaying = _state == PlaybackState.playing;
    final isLoading = _state == PlaybackState.loading;
    final maxMs = _duration.inMilliseconds;
    final shownMs = _dragging
        ? _dragTarget.inMilliseconds
        : _position.inMilliseconds;

    // 主流播放器三段式：左=曲目信息，中=播放控制，右=辅助功能。
    // 进度条独立成顶部细条（网易云/QQ音乐同款），不与控制按钮抢空间。
    return Container(
      height: 96,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(color: theme.dividerColor.withValues(alpha: 0.7)),
        ),
      ),
      child: Column(
        children: [
          // ── 顶部：细进度条 + 时间 ───────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
            child: Row(
              children: [
                SizedBox(
                  width: 42,
                  child: Text(
                    _formatDuration(shownMs),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 16,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: Slider(
                        value: maxMs > 0
                            ? (shownMs / maxMs).clamp(0.0, 1.0)
                            : 0.0,
                        min: 0,
                        max: 1,
                        onChanged: maxMs > 0
                            ? (value) {
                                setState(() {
                                  _dragging = true;
                                  _dragTarget = Duration(
                                    milliseconds: (value * maxMs).toInt(),
                                  );
                                });
                              }
                            : null,
                        onChangeEnd: maxMs > 0
                            ? (value) {
                                final target = Duration(
                                  milliseconds: (value * maxMs).toInt(),
                                );
                                widget.container.playback.seek(target);
                                setState(() {
                                  _position = target;
                                  _dragging = false;
                                });
                              }
                            : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 42,
                  child: Text(
                    _formatDuration(maxMs),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // ── 下部：左信息 / 中控制 / 右辅助 ──────────────────
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: LayoutBuilder(
                builder: (context, box) {
                  // 三段等分而不是靠 spaceBetween 把控件挤到最右：
                  // 中间播放键始终位于整条播放栏的物理中心（酷狗/QQ音乐同款）。
                  // 窄窗口逐级隐藏次级控件，避免右侧溢出被裁切。
                  final wide = box.maxWidth >= 1180;
                  final compact = box.maxWidth < 1020;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 3,
                        child: _trackInfo(theme, isLoading),
                      ),
                      Expanded(
                        flex: 4,
                        child: Center(
                          child: _transportControls(theme, isPlaying, isLoading),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _auxControls(theme, wide, compact),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _trackInfo(ThemeData theme, bool isLoading) {
    final track = widget.container.playback.queue.current;
    // 左：当前曲目。点击整块调出正在播放面板（酷狗/QQ音乐同款），
    // 不再只有细小的歌词/队列图标才能打开，用户实测反馈"点了没反应"。
    return InkWell(
      onTap: () => _openPanel(NowPlayingTab.lyrics),
      borderRadius: BorderRadius.circular(8),
      child: Tooltip(
        message: '点击查看正在播放 / 歌词',
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                TrackArtwork(track: track, size: 48, radius: 8),
                if (isLoading)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _transportControls(ThemeData theme, bool isPlaying, bool isLoading) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _iconButton(
          icon: _modeIcon,
          tooltip: '播放模式：$_modeLabel',
          onPressed: _cycleMode,
        ),
        const SizedBox(width: 16),
        _iconButton(
          icon: Icons.skip_previous,
          tooltip: '上一曲',
          onPressed: () => widget.container.playback.previous(),
        ),
        const SizedBox(width: 20),
        _playButton(theme, isPlaying, isLoading),
        const SizedBox(width: 20),
        _iconButton(
          icon: Icons.skip_next,
          tooltip: '下一曲',
          onPressed: () => widget.container.playback.next(),
        ),
        const SizedBox(width: 16),
        _iconButton(
          icon: Icons.lyrics_outlined,
          tooltip: '歌词',
          onPressed: () => _openPanel(NowPlayingTab.lyrics),
        ),
      ],
    );
  }

  Widget _auxControls(ThemeData theme, bool wide, bool compact) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (wide)
          ValueListenableBuilder<Duration?>(
            valueListenable: widget.container.sleepTimer.remaining,
            builder: (context, remaining, _) => _sleepMenu(theme, remaining),
          ),
        if (wide) const SizedBox(width: 10),
        _speedButton(theme),
        const SizedBox(width: 10),
        _volumeControl(theme, width: compact ? 82 : 120),
        const SizedBox(width: 10),
        _iconButton(
          icon: Icons.queue_music_outlined,
          tooltip: '播放队列',
          onPressed: () => _openPanel(NowPlayingTab.queue),
        ),
        if (!compact)
          _iconButton(
            icon: widget.container.desktopLyrics.isOpen
                ? Icons.desktop_windows
                : Icons.desktop_windows_outlined,
            tooltip: widget.container.desktopLyrics.isOpen
                ? '关闭桌面歌词'
                : '打开桌面歌词',
            onPressed: () async {
              await widget.container.desktopLyrics.toggle();
              if (!mounted || !context.mounted) return;
              setState(() {});
              final lyrics = widget.container.desktopLyrics;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    lyrics.lastError ??
                        (lyrics.isOpen ? '桌面歌词已打开' : '桌面歌词已关闭'),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _volumeControl(ThemeData theme, {required double width}) {
    return SizedBox(
      width: width,
      child: Row(
        children: [
          IconButton(
            tooltip: _volume == 0 ? '取消静音' : '静音',
            icon: Icon(
              _volume == 0 ? Icons.volume_off : Icons.volume_up,
              size: 19,
            ),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: () {
              setState(() => _volume = _volume == 0 ? 1.0 : 0.0);
              widget.container.playback.setVolume(_volume);
              widget.container.prefs.setVolume(_volume);
            },
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5,
                ),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: _volume,
                min: 0,
                max: 1,
                onChanged: (value) {
                  setState(() => _volume = value);
                  widget.container.playback.setVolume(value);
                  widget.container.prefs.setVolume(value);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
  }) {
    return IconButton(
      icon: Icon(icon, size: 20, color: color),
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _playButton(ThemeData theme, bool isPlaying, bool isLoading) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () {
        if (isPlaying || isLoading) {
          // 加载中也要能点停：解析卡住时给用户一个明确的取消/暂停出口，
          // 否则会出现「点了没反应、还不能暂停」。
          widget.container.playback.pause();
        } else {
          widget.container.playback.play();
        }
      },
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: isLoading
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: theme.colorScheme.onPrimary,
                ),
              )
            : Icon(
                isPlaying ? Icons.pause : Icons.play_arrow,
                color: theme.colorScheme.onPrimary,
                size: 26,
              ),
      ),
    );
  }

  void _openPanel(NowPlayingTab tab) {
    final callback = widget.onOpenPanel;
    if (callback != null) {
      callback(tab);
      return;
    }
    if (tab == NowPlayingTab.queue) {
      _showQueue();
    } else {
      _showLyric();
    }
  }

  /// 倍速菜单由 PopupMenuButton 锚定在按钮正下方，不再用屏幕坐标硬算位置
  /// （此前菜单离按钮 200+ px，用户实测"相距太远"）。
  Widget _speedButton(ThemeData theme) {
    return PopupMenuButton<double>(
      tooltip: '播放倍速',
      offset: const Offset(0, 40),
      constraints: const BoxConstraints(minWidth: 130),
      onSelected: (value) async {
        await widget.container.setSpeed(value);
        if (mounted) setState(() => _speed = value);
      },
      itemBuilder: (ctx) => [
        for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          PopupMenuItem<double>(
            value: s,
            child: Text('${s}x${s == 1.0 ? '（正常）' : ''}'),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: theme.dividerColor),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          '${_speed.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '')}x',
          style: theme.textTheme.labelSmall,
        ),
      ),
    );
  }

  Widget _sleepMenu(ThemeData theme, Duration? remaining) {
    return PopupMenuButton<String>(
      tooltip: remaining != null
          ? '睡眠定时：剩余约 ${remaining.inMinutes + 1} 分钟'
          : '睡眠定时',
      offset: const Offset(0, 40),
      onSelected: _applySleepSelection,
      itemBuilder: (ctx) => [
        for (final m in const [15, 30, 45, 60])
          PopupMenuItem<String>(value: 'min:$m', child: Text('$m 分钟后停止')),
        const PopupMenuItem<String>(
          value: 'track',
          child: Text('播完当前曲后停止'),
        ),
        const PopupMenuItem<String>(value: 'cancel', child: Text('取消定时')),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          Icons.bedtime_outlined,
          size: 20,
          color: remaining != null ? theme.colorScheme.primary : null,
        ),
      ),
    );
  }

  void _cycleMode() {
    final next = switch (_mode) {
      QueueMode.sequential => QueueMode.loopAll,
      QueueMode.loopAll => QueueMode.loopOne,
      QueueMode.loopOne => QueueMode.shuffle,
      QueueMode.shuffle => QueueMode.sequential,
    };
    widget.container.queue.mode = next;
    widget.container.prefs.setQueueMode(next);
    setState(() => _mode = next);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('播放模式：${_labelOf(next)}')));
  }

  /// 睡眠定时菜单：15/30/45/60 分钟、播完当前曲、取消。
  void _applySleepSelection(String selected) {
    if (selected == 'cancel') {
      widget.container.cancelSleepTimer();
      _toast('已取消睡眠定时');
    } else if (selected == 'track') {
      widget.container.setSleepAfterTrack(true);
      _toast('将在播完当前曲后停止');
    } else {
      final minutes = int.parse(selected.split(':')[1]);
      widget.container.setSleepTimer(minutes);
      _toast('已设置 $minutes 分钟后停止');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  void _showQueue() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      builder: (_) => QueuePanel(container: widget.container),
    );
  }

  void _showLyric() {
    final track = widget.container.playback.queue.current;
    if (track == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先选择一首歌曲')));
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => LyricView(container: widget.container, track: track),
    );
  }

  String _formatDuration(int ms) {
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }
}
