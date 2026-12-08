import 'package:material_ui/material_ui.dart';

import '../../core/track.dart';
import '../../services/app_container.dart';
import '../../services/online_playlist_service.dart';
import '../widgets/track_artwork.dart';

/// 在线歌单页：分类浏览真实歌单，点开看曲目，支持整单加入播放队列。
/// 数据来源为网易云公开接口；曲目只是元数据，播放仍需用户已启用的音源脚本。
class OnlinePlaylistsScreen extends StatefulWidget {
  final AppContainer container;

  const OnlinePlaylistsScreen({super.key, required this.container});

  @override
  State<OnlinePlaylistsScreen> createState() => _OnlinePlaylistsScreenState();
}

class _OnlinePlaylistsScreenState extends State<OnlinePlaylistsScreen> {
  String _category = OnlinePlaylistService.categories.first;
  int _tab = 0; // 0 分类歌单 / 1 排行榜
  List<OnlinePlaylist> _playlists = const [];
  bool _loading = false;
  String? _error;
  bool _usingCache = false;
  DateTime? _cachedAt;
  String? _warning;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _warning = null;
    });
    try {
      final service = widget.container.onlinePlaylists;
      final list = await service.fetchCategory(_category);
      if (mounted) {
        setState(() {
          _playlists = list;
          _usingCache = service.lastFromCache;
          _cachedAt = service.lastCachedAt;
          _warning = service.lastFromCache ? service.lastWarning : null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
            child: Row(
              children: [
                Icon(
                  Icons.playlist_play,
                  color: theme.colorScheme.primary,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Text('在线歌单', style: theme.textTheme.headlineSmall),
                const Spacer(),
                IconButton(
                  tooltip: '刷新',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('分类歌单'), icon: Icon(Icons.playlist_play)),
                ButtonSegment(value: 1, label: Text('排行榜'), icon: Icon(Icons.leaderboard)),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ),
          if (_tab == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cat in OnlinePlaylistService.categories)
                    ChoiceChip(
                      label: Text(cat),
                      selected: cat == _category,
                      onSelected: (_) {
                        if (cat == _category) return;
                        setState(() => _category = cat);
                        _load();
                      },
                    ),
                ],
              ),
            ),
          if (_tab == 0 && _usingCache && _warning != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.history,
                      size: 16,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_warning!}'
                        '${_cachedAt == null ? '' : '（缓存于 ${_cachedAt!.toLocal().toString().substring(0, 16)}）'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _load,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _tab == 0
                  ? '歌单来自网易云公开接口，仅提供曲目元数据；播放需已启用能解析网易云的 LX / MusicFree 音源。'
                  : '榜单为网易云官方榜单，曲目元数据来自公开接口；播放需已启用能解析网易云的音源。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(child: _buildBody(theme)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_tab == 1) return _buildRankings(theme);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 40, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text('歌单加载失败：$_error'),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    if (_playlists.isEmpty) {
      return const Center(child: Text('该分类暂无歌单'));
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 260,
        mainAxisSpacing: 18,
        crossAxisSpacing: 18,
        childAspectRatio: 0.82,
      ),
      itemCount: _playlists.length,
      itemBuilder: (context, index) {
        final item = _playlists[index];
        return _PlaylistCard(item: item, onOpen: () => _openDetail(item));
      },
    );
  }

  /// 排行榜网格：彩色卡片对齐商业播放器（Any Listen / 酷狗）的榜单入口。
  Widget _buildRankings(ThemeData theme) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 1.05,
      ),
      itemCount: OnlinePlaylistService.rankings.length,
      itemBuilder: (context, index) {
        final rank = OnlinePlaylistService.rankings[index];
        return Material(
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openDetail(
              OnlinePlaylist(
                id: rank.id,
                name: rank.name,
                coverUrl: '',
                category: '排行榜',
                playCount: 0,
                description: rank.description,
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(rank.color),
                    Color(rank.color).withValues(alpha: 0.65),
                  ],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Icon(
                      Icons.leaderboard,
                      color: Colors.white.withValues(alpha: 0.9),
                      size: 26,
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rank.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          rank.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openDetail(OnlinePlaylist item) async {
    showDialog<void>(
      context: context,
      builder: (_) => _PlaylistDetailDialog(
        container: widget.container,
        playlist: item,
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  final OnlinePlaylist item;
  final VoidCallback onOpen;

  const _PlaylistCard({required this.item, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surfaceContainerLow,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: item.coverUrl.isEmpty
                  ? Container(
                      color: theme.colorScheme.primaryContainer,
                      child: Icon(
                        Icons.playlist_play,
                        size: 48,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    )
                  : Image.network(
                      item.coverUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: theme.colorScheme.primaryContainer,
                        child: const Icon(Icons.music_note),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        Icons.play_arrow,
                        size: 13,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _formatPlayCount(item.playCount),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        item.category,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatPlayCount(int count) {
    if (count >= 100000000) return '${(count / 100000000).toStringAsFixed(1)}亿';
    if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)}万';
    return '$count';
  }
}

class _PlaylistDetailDialog extends StatefulWidget {
  final AppContainer container;
  final OnlinePlaylist playlist;

  const _PlaylistDetailDialog({
    required this.container,
    required this.playlist,
  });

  @override
  State<_PlaylistDetailDialog> createState() => _PlaylistDetailDialogState();
}

class _PlaylistDetailDialogState extends State<_PlaylistDetailDialog> {
  List<Track> _tracks = const [];
  bool _loading = true;
  String? _error;
  String? _warning;
  DateTime? _cachedAt;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final service = widget.container.onlinePlaylists;
      final tracks = await service.fetchTracks(widget.playlist.id);
      if (mounted) {
        setState(() {
          _tracks = tracks;
          _warning = service.lastFromCache ? service.lastWarning : null;
          _cachedAt = service.lastCachedAt;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _addAll() {
    if (_tracks.isEmpty) return;
    widget.container.queue.setList(_tracks, startIndex: 0);
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将 ${_tracks.length} 首加入播放队列')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: SizedBox(
        width: 640,
        height: 620,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.playlist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                        Text(
                          '${_tracks.length} 首 · ${widget.playlist.category}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _tracks.isEmpty ? null : _addAll,
                    icon: const Icon(Icons.add_to_queue, size: 18),
                    label: const Text('全部加入播放列表'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_warning != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  '⚠ $_warning!'
                  '${_cachedAt == null ? '' : '（缓存于 ${_cachedAt!.toLocal().toString().substring(0, 16)}）'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text('加载失败：$_error'))
                  : ListView.builder(
                      itemCount: _tracks.length,
                      itemBuilder: (context, index) {
                        final t = _tracks[index];
                        return ListTile(
                          dense: true,
                          leading: TrackArtwork(track: t, size: 38, radius: 6),
                          title: Text(
                            t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            t.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Text(
                            '${index + 1}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
