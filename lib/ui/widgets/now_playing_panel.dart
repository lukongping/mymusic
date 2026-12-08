import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../contracts/errors.dart';
import '../../core/playlist.dart';
import '../../core/track.dart';
import '../../services/app_container.dart';
import 'lyric_view.dart';
import 'queue_panel.dart';
import 'track_artwork.dart';

enum NowPlayingTab { queue, lyrics }

/// 正在播放面板：全屏抽屉模式下左侧大封面 + 曲目 + 控制，
/// 右侧是队列/歌词内容区；窄窗口回退为上下布局。
///
/// tab 状态放在面板内部（State），因为 showModalBottomSheet 的 builder 只执行一次：
/// 之前由外部 AppShell.setState 传新 tab 进来，弹窗内的 widget 根本不会重建，
/// 这就是用户实测"播放队列/歌词切不动"的根因。IndexedStack 保活两个页面。
class NowPlayingPanel extends StatefulWidget {
  final AppContainer container;
  final NowPlayingTab tab;
  final ValueChanged<NowPlayingTab>? onTabChanged;
  final VoidCallback onClose;

  /// true = 旧版右侧常驻窄栏；false = 全屏底部抽屉。
  final bool embedded;

  const NowPlayingPanel({
    super.key,
    required this.container,
    required this.tab,
    this.onTabChanged,
    required this.onClose,
    this.embedded = true,
  });

  @override
  NowPlayingPanelState createState() => NowPlayingPanelState();
}

class NowPlayingPanelState extends State<NowPlayingPanel> {
  StreamSubscription<Track?>? _currentSub;
  StreamSubscription<void>? _listSub;
  Track? _track;
  late NowPlayingTab _tab;
  double _speed = 1.0;
  QueueMode _mode = QueueMode.sequential;

  @override
  void initState() {
    super.initState();
    _tab = widget.tab;
    _track = widget.container.queue.current;
    _mode = widget.container.queue.mode;
    _speed = widget.container.currentSpeed;
    _currentSub = widget.container.queue.currentStream.listen((track) {
      if (mounted) setState(() => _track = track);
    });
    // 空队列加入首曲后刷新显示（此时只有 listStream 变化）。
    _listSub = widget.container.queue.listStream.listen((_) {
      final c = widget.container.queue.current;
      if (mounted && c?.id != _track?.id) setState(() => _track = c);
    });
  }

  /// 面板已打开时，播放条再次点击"队列/歌词"直接切页，不重复弹窗。
  void switchTo(NowPlayingTab tab) {
    if (!mounted || tab == _tab) return;
    setState(() => _tab = tab);
  }

  void _changeTab(NowPlayingTab tab) {
    setState(() => _tab = tab);
    widget.onTabChanged?.call(tab);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final track = _track;

    final panel = Container(
      width: widget.embedded ? 324 : double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: widget.embedded
            ? null
            : const BorderRadius.vertical(top: Radius.circular(22)),
        border: widget.embedded
            ? Border(
                left: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.55),
                ),
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: widget.embedded ? MainAxisSize.max : MainAxisSize.max,
        children: [
          if (!widget.embedded)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
            child: Row(
              children: [
                Icon(
                  Icons.graphic_eq,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Text('正在播放', style: theme.textTheme.titleMedium),
                const Spacer(),
                if (!widget.embedded) _qualityChip(theme),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: '收起面板',
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: widget.embedded
                ? _oldNarrowBody(theme, track)
                : LayoutBuilder(
                    builder: (context, box) => box.maxWidth >= 880
                        ? _wideBody(theme, track)
                        : _narrowBody(theme, track),
                  ),
          ),
        ],
      ),
    );
    if (widget.embedded) return panel;
    return SafeArea(child: panel);
  }

  /// 全屏宽屏布局：左侧封面/曲目/进度/控制，右侧队列或歌词。
  Widget _wideBody(ThemeData theme, Track? track) {
    final leftWidth = 380.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: leftWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
            child: _nowPlayingHero(theme, track, artworkSize: 330),
          ),
        ),
        VerticalDivider(width: 1, color: theme.dividerColor.withValues(alpha: 0.6)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _tabSwitcher(theme),
                ),
              ),
              Expanded(child: _tabBody(theme, track)),
            ],
          ),
        ),
      ],
    );
  }

  /// 窄窗口：封面缩小，信息在上、内容在下，仍保持 tab 不抢空间。
  Widget _narrowBody(ThemeData theme, Track? track) {
    return Column(
      children: [
        SizedBox(
          height: 230,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: _nowPlayingHero(theme, track, artworkSize: 118, compact: true),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _tabSwitcher(theme),
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _tabBody(theme, track)),
      ],
    );
  }

  /// 旧版右侧窄栏保留兼容，避免其它调用点受影响。
  Widget _oldNarrowBody(ThemeData theme, Track? track) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: AspectRatio(
            aspectRatio: 1,
            child: TrackArtwork(
              track: track,
              radius: 18,
              fallbackIcon: Icons.album,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: _trackText(theme, track),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _PanelProgress(container: widget.container),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _tabSwitcher(theme),
        ),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _tabBody(theme, track)),
      ],
    );
  }

  Widget _nowPlayingHero(
    ThemeData theme,
    Track? track, {
    required double artworkSize,
    bool compact = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TrackArtwork(
                track: track,
                size: artworkSize,
                radius: 12,
                fallbackIcon: Icons.album,
              ),
              const SizedBox(width: 14),
              Expanded(child: _trackText(theme, track)),
            ],
          )
        else
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: artworkSize),
              child: AspectRatio(
                aspectRatio: 1,
                child: TrackArtwork(
                  track: track,
                  radius: 18,
                  fallbackIcon: Icons.album,
                ),
              ),
            ),
          ),
        if (!compact) ...[
          const SizedBox(height: 20),
          _trackText(theme, track),
        ],
        const SizedBox(height: 14),
        _PanelProgress(container: widget.container),
        const SizedBox(height: 14),
        _transportControls(theme),
      ],
    );
  }

  Widget _trackText(ThemeData theme, Track? track) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          track?.title ?? '暂无曲目',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          track == null
              ? '从曲库或搜索结果中选择一首歌'
              : (track.artist.isEmpty
                    ? '未知艺人'
                    : track.artist) +
                  (track.album == null || track.album!.isEmpty
                      ? ''
                      : ' · ${track.album}'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
          ),
        ),
      ],
    );
  }

  Widget _transportControls(ThemeData theme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: '播放模式',
          icon: Icon(
            switch (_mode) {
              QueueMode.loopOne => Icons.repeat_one,
              QueueMode.loopAll => Icons.repeat,
              QueueMode.shuffle => Icons.shuffle,
              QueueMode.sequential => Icons.linear_scale,
            },
            size: 20,
          ),
          onPressed: () {
            final next = switch (_mode) {
              QueueMode.sequential => QueueMode.loopAll,
              QueueMode.loopAll => QueueMode.loopOne,
              QueueMode.loopOne => QueueMode.shuffle,
              QueueMode.shuffle => QueueMode.sequential,
            };
            widget.container.queue.mode = next;
            widget.container.prefs.setQueueMode(next);
            setState(() => _mode = next);
          },
        ),
        const SizedBox(width: 12),
        IconButton(
          icon: const Icon(Icons.skip_previous, size: 26),
          tooltip: '上一曲',
          onPressed: () => widget.container.playback.previous(),
        ),
        const SizedBox(width: 16),
        StreamBuilder<PlaybackState>(
          stream: widget.container.playback.stateStream,
          initialData: widget.container.playback.state,
          builder: (context, snapshot) {
            final playing = snapshot.data == PlaybackState.playing;
            return InkWell(
              onTap: () => playing
                  ? widget.container.playback.pause()
                  : widget.container.playback.play(),
              child: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  playing ? Icons.pause : Icons.play_arrow,
                  color: theme.colorScheme.onPrimary,
                  size: 30,
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 16),
        IconButton(
          icon: const Icon(Icons.skip_next, size: 26),
          tooltip: '下一曲',
          onPressed: () => widget.container.playback.next(),
        ),
        const SizedBox(width: 12),
        PopupMenuButton<double>(
          tooltip: '播放倍速',
          offset: const Offset(0, 40),
          onSelected: (value) async {
            await widget.container.setSpeed(value);
            if (mounted) setState(() => _speed = value);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              '${_speed}x',
              style: theme.textTheme.labelMedium,
            ),
          ),
          itemBuilder: (ctx) => [
            for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
              PopupMenuItem<double>(
                value: s,
                child: Text('${s}x${s == 1.0 ? '（正常）' : ''}'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _qualityChip(ThemeData theme) {
    return FutureBuilder<TrackQuality>(
      future: widget.container.prefs.preferredQuality(),
      builder: (context, snapshot) => PopupMenuButton<TrackQuality>(
        tooltip: '在线播放音质',
        offset: const Offset(0, 40),
        onSelected: (q) => widget.container.setPreferredQuality(q),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            switch (snapshot.data ?? widget.container.preferredQuality) {
              TrackQuality.lossless => '无损',
              TrackQuality.high => '320k',
              TrackQuality.medium => '128k',
              TrackQuality.low => '省流',
              TrackQuality.unknown => '自动',
            },
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ),
        itemBuilder: (ctx) => const [
          PopupMenuItem(value: TrackQuality.lossless, child: Text('无损 FLAC')),
          PopupMenuItem(value: TrackQuality.high, child: Text('高音质 320k')),
          PopupMenuItem(value: TrackQuality.medium, child: Text('标准 128k')),
          PopupMenuItem(value: TrackQuality.low, child: Text('省流')),
        ],
      ),
    );
  }

  /// 紧凑分段控件：tab 不再各占半行大按钮。
  Widget _tabSwitcher(ThemeData theme) {
    return SegmentedButton<NowPlayingTab>(
      segments: const [
        ButtonSegment(
          value: NowPlayingTab.queue,
          label: Text('播放队列'),
          icon: Icon(Icons.queue_music_outlined, size: 16),
        ),
        ButtonSegment(
          value: NowPlayingTab.lyrics,
          label: Text('歌词'),
          icon: Icon(Icons.lyrics_outlined, size: 16),
        ),
      ],
      selected: {_tab},
      onSelectionChanged: (value) => _changeTab(value.first),
    );
  }

  /// IndexedStack 保活：切到歌词再切回队列时滚动位置、展开状态不丢。
  Widget _tabBody(ThemeData theme, Track? track) {
    return IndexedStack(
      index: _tab == NowPlayingTab.queue ? 0 : 1,
      children: [
        QueuePanel(container: widget.container, embedded: true),
        track == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '选择歌曲后即可查看歌词',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              )
            : LyricView(
                container: widget.container,
                track: track,
                embedded: true,
              ),
      ],
    );
  }

  @override
  void dispose() {
    _currentSub?.cancel();
    _listSub?.cancel();
    super.dispose();
  }
}

class _PanelProgress extends StatelessWidget {
  final AppContainer container;

  const _PanelProgress({required this.container});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<ProgressEvent>(
      stream: container.playback.progressStream,
      builder: (context, snapshot) {
        final event = snapshot.data;
        final duration = event?.duration ?? Duration.zero;
        final position = event?.position ?? Duration.zero;
        final ratio = duration.inMilliseconds > 0
            ? (position.inMilliseconds / duration.inMilliseconds).clamp(
                0.0,
                1.0,
              )
            : 0.0;
        final buffered = event?.buffered ?? 0.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Stack(
                children: [
                  if (buffered > 0.01)
                    LinearProgressIndicator(
                      value: buffered.clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      color: theme.colorScheme.primary.withValues(alpha: 0.25),
                    ),
                  LinearProgressIndicator(
                    value: ratio,
                    minHeight: 4,
                    backgroundColor: buffered > 0.01
                        ? Colors.transparent
                        : theme.colorScheme.surfaceContainerHighest,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_format(position), style: theme.textTheme.bodySmall),
                Text(_format(duration), style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        );
      },
    );
  }

  String _format(Duration value) {
    final m = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
