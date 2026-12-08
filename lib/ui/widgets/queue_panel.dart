import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../contracts/errors.dart';
import '../../core/track.dart';
import '../../services/app_container.dart';
import 'track_action_menu.dart';

/// 播放队列面板：查看、跳播、移除单曲、清空、拖拽排序。
class QueuePanel extends StatefulWidget {
  final AppContainer container;

  /// 嵌入右侧「正在播放」面板时隐藏关闭按钮与底部弹窗约束。
  final bool embedded;

  const QueuePanel({super.key, required this.container, this.embedded = false});

  @override
  State<QueuePanel> createState() => _QueuePanelState();
}

class _QueuePanelState extends State<QueuePanel> {
  final List<StreamSubscription> _subs = [];
  late List<Track> _tracks;
  int _currentIndex = -1;
  PlaybackState _state = PlaybackState.idle;

  @override
  void initState() {
    super.initState();
    _tracks = widget.container.queue.tracks;
    _currentIndex = widget.container.queue.currentIndex;
    _subs.add(
      widget.container.queue.listStream.listen((_) {
        if (mounted) {
          setState(() {
            _tracks = widget.container.queue.tracks;
            _currentIndex = widget.container.queue.currentIndex;
          });
        }
      }),
    );
    _subs.add(
      widget.container.queue.currentStream.listen((_) {
        if (mounted) {
          setState(() => _currentIndex = widget.container.queue.currentIndex);
        }
      }),
    );
    _subs.add(
      widget.container.playback.stateStream.listen((s) {
        if (mounted) setState(() => _state = s);
      }),
    );
  }

  Future<void> _playAt(int index) async {
    await widget.container.queue.playAt(index);
    await widget.container.playback.play();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.embedded ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.embedded ? 16 : 20,
            widget.embedded ? 10 : 16,
            12,
            8,
          ),
          child: Row(
            children: [
              Icon(
                Icons.queue_music,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '播放队列 · ${_tracks.length} 首',
                  style: widget.embedded
                      ? theme.textTheme.titleSmall
                      : theme.textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('清空'),
                onPressed: _tracks.isEmpty
                    ? null
                    : () {
                        widget.container.queue.clear();
                        widget.container.playback.stop();
                      },
              ),
              if (!widget.embedded)
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _tracks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '队列为空。在曲库或搜索结果中点击曲目即可加入播放。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _tracks.length,
                  onReorderItem: (oldIndex, newIndex) {
                    // onReorderItem 已按移除项修正过 newIndex，可直接使用。
                    widget.container.queue.move(oldIndex, newIndex);
                  },
                  itemBuilder: (context, index) {
                    final track = _tracks[index];
                    final isCurrent = index == _currentIndex;
                    final isPlaying =
                        isCurrent && _state == PlaybackState.playing;
                    return ListTile(
                      key: ValueKey('${track.id}_$index'),
                      leading: isCurrent
                          ? Icon(
                              isPlaying
                                  ? Icons.play_arrow
                                  : Icons.play_arrow_outlined,
                              color: theme.colorScheme.primary,
                            )
                          : SizedBox(
                              width: 24,
                              child: Text(
                                '${index + 1}',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                      title: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isCurrent ? theme.colorScheme.primary : null,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        track.artist.isEmpty ? '未知艺人' : track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TrackActionMenu(
                            container: widget.container,
                            track: track,
                            playContext: _tracks,
                            startIndex: index,
                          ),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            tooltip: '移出队列',
                            onPressed: () =>
                                widget.container.queue.removeAt(index),
                          ),
                        ],
                      ),
                      onTap: () => _playAt(index),
                    );
                  },
                ),
        ),
      ],
    );
    return widget.embedded ? body : SafeArea(child: body);
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }
}
