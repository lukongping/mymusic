import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/track.dart';
import '../../services/app_container.dart';

/// 曲目统一操作菜单：播放、加入队列、加入歌单、红心喜欢。
/// 供曲库页 / 搜索页 / 队列面板复用，避免"没有按钮"的分散实现。
class TrackActionMenu extends StatelessWidget {
  final AppContainer container;
  final Track track;
  final List<Track> playContext;
  final int? startIndex;
  final VoidCallback? onChanged;

  /// 是否显示行内快捷按钮。曲库/搜索列表传 true，
  /// 让「下一首播放 / 加入队列」一步到位，减少弹出菜单的额外点击。
  final bool compact;

  const TrackActionMenu({
    super.key,
    required this.container,
    required this.track,
    required this.playContext,
    this.startIndex,
    this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!compact) return _buildMenu(context);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _quickButton(
          theme,
          icon: Icons.playlist_play,
          tooltip: '下一首播放',
          onPressed: () {
            container.queue.playNext(track);
            _toast(context, '已设为下一首');
          },
        ),
        _quickButton(
          theme,
          icon: Icons.queue_music_outlined,
          tooltip: '加入播放队列',
          onPressed: () {
            container.queue.add(track);
            _toast(context, '已加入播放队列');
          },
        ),
        _buildMenu(context),
      ],
    );
  }

  Widget _quickButton(
    ThemeData theme, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon, size: 19),
      tooltip: tooltip,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
    );
  }

  Widget _buildMenu(BuildContext context) {
    final isFavorite = container.playlists.isFavorite(track.id);
    final canDownload = track.origin == TrackOrigin.online;
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert),
      onSelected: (action) => _handle(context, action),
      // compact 模式行内已有「下一首播放 / 加入队列」和双击行的「立即播放」，
      // 菜单只保留行内没有的操作，避免同一功能出现两次。
      itemBuilder: (context) => [
        if (!compact)
          const PopupMenuItem(
            value: 'play',
            child: ListTile(
              leading: Icon(Icons.play_arrow),
              title: Text('立即播放'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        if (!compact)
          const PopupMenuItem(
            value: 'queue',
            child: ListTile(
              leading: Icon(Icons.queue_music),
              title: Text('加入播放队列'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        const PopupMenuItem(
          value: 'playlist',
          child: ListTile(
            leading: Icon(Icons.playlist_add),
            title: Text('加入歌单…'),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'favorite',
          child: ListTile(
            leading: Icon(
              isFavorite ? Icons.favorite : Icons.favorite_border,
              color: isFavorite ? Colors.red : null,
            ),
            title: Text(isFavorite ? '取消喜欢' : '添加到我喜欢'),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        if (canDownload)
          const PopupMenuItem(
            value: 'download',
            child: ListTile(
              leading: Icon(Icons.download_for_offline_outlined),
              title: Text('下载到本地（离线可播）'),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        const PopupMenuItem(
          value: 'share',
          child: ListTile(
            leading: Icon(Icons.share_outlined),
            title: Text('复制歌曲信息'),
            dense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }

  Future<void> _handle(BuildContext context, String action) async {
    switch (action) {
      case 'play':
        final idx =
            startIndex ?? playContext.indexWhere((t) => t.id == track.id);
        container.queue.setList(playContext, startIndex: idx < 0 ? 0 : idx);
        break;
      case 'queue':
        container.queue.add(track);
        _toast(context, '已加入播放队列');
        break;
      case 'playlist':
        await _showPlaylistPicker(context);
        break;
      case 'favorite':
        final nowFavorite = await container.playlists.toggleFavorite(track);
        if (context.mounted) {
          _toast(context, nowFavorite ? '已添加到「我喜欢」' : '已取消喜欢');
        }
        onChanged?.call();
        break;
      case 'download':
        _toast(context, '开始下载「${track.title}」…');
        final path = await container.downloadTrack(track);
        if (context.mounted) {
          _toast(
            context,
            path != null ? '已下载，可离线播放' : '下载失败，请检查音源或网络',
          );
        }
        break;
      case 'share':
        final text = '${track.title} - ${track.artist}'
            '${track.album != null ? '（专辑：${track.album}）' : ''}';
        await Clipboard.setData(ClipboardData(text: text));
        if (context.mounted) _toast(context, '歌曲信息已复制到剪贴板');
        break;
    }
  }

  Future<void> _showPlaylistPicker(BuildContext context) async {
    final playlists = container.playlists.all;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('加入歌单', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('还没有歌单，可先在「歌单」页创建一个。'),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: playlists.length,
                  itemBuilder: (_, i) => ListTile(
                    leading: const Icon(Icons.queue_music),
                    title: Text(playlists[i].name),
                    subtitle: Text(
                      '${container.playlists.tracksOf(playlists[i].id).length} 首',
                    ),
                    onTap: () => Navigator.pop(ctx, playlists[i].id),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('新建歌单并加入'),
                onPressed: () async {
                  final name = await _promptName(ctx);
                  if (name == null || name.trim().isEmpty) return;
                  final pl = await container.playlists.create(name.trim());
                  await container.playlists.addTracks(pl.id, [track]);
                  if (ctx.mounted) Navigator.pop(ctx, pl.id);
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !context.mounted) return;
    final added = await container.playlists.addTracks(result, [track]);
    if (context.mounted) {
      _toast(context, added > 0 ? '已加入歌单' : '已在该歌单中');
    }
    onChanged?.call();
  }

  Future<String?> _promptName(BuildContext context) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  void _toast(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }
}
