import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/playlist.dart';
import '../../services/app_container.dart';
import '../widgets/track_action_menu.dart';

/// 歌单页：歌单 CRUD + 曲目管理 + 播放（持久化）。
class PlaylistsScreen extends StatefulWidget {
  final AppContainer container;

  const PlaylistsScreen({super.key, required this.container});

  @override
  State<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends State<PlaylistsScreen> {
  final TextEditingController _nameController = TextEditingController();

  List<Playlist> get _playlists => widget.container.playlists.all;

  Future<void> _createPlaylist() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('请先输入歌单名称')));
      }
      return;
    }
    try {
      await widget.container.playlists.create(name);
      _nameController.clear();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('歌单「$name」已创建'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('创建失败：$e')));
      }
    }
  }

  void _showPlaylist(Playlist pl) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.9,
        builder: (ctx, scrollController) {
          final tracks = widget.container.playlists.tracksOf(pl.id);
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        pl.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.play_arrow),
                      tooltip: '播放全部',
                      onPressed: tracks.isEmpty
                          ? null
                          : () async {
                              widget.container.queue.setList(tracks);
                              await widget.container.playback.play();
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                    ),
                    IconButton(
                      icon: const Icon(Icons.add),
                      tooltip: '添加当前播放曲目',
                      onPressed: () async {
                        final current = widget.container.queue.current;
                        if (current == null) return;
                        await widget.container.playlists.addTrack(
                          pl.id,
                          current,
                        );
                        if (mounted) setState(() {});
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _showPlaylist(pl);
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: tracks.isEmpty
                    ? const Center(child: Text('歌单为空，点右上角 + 添加当前曲目'))
                    : ReorderableListView.builder(
                        scrollController: scrollController,
                        itemCount: tracks.length,
                        onReorderItem: (oldIndex, newIndex) async {
                          await widget.container.playlists.reorderTracks(
                            pl.id,
                            oldIndex,
                            newIndex,
                          );
                          if (mounted) setState(() {});
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                            _showPlaylist(pl);
                          }
                        },
                        itemBuilder: (context, index) {
                          final track = tracks[index];
                          return ListTile(
                            key: ValueKey('${pl.id}:${track.id}:$index'),
                            leading: const Icon(Icons.reorder),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(track.artist),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TrackActionMenu(
                                  container: widget.container,
                                  track: track,
                                  playContext: tracks,
                                  startIndex: index,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  tooltip: '从此歌单移除',
                                  onPressed: () async {
                                    await widget.container.playlists
                                        .removeTrack(pl.id, track.id);
                                    if (mounted) setState(() {});
                                    if (!ctx.mounted) return;
                                    Navigator.pop(ctx);
                                    _showPlaylist(pl);
                                  },
                                ),
                              ],
                            ),
                            onTap: () async {
                              widget.container.queue.setList(
                                tracks,
                                startIndex: index,
                              );
                              await widget.container.playback.play();
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('歌单', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _nameController,
                      onSubmitted: (_) => _createPlaylist(),
                      decoration: InputDecoration(
                        hintText: '新建歌单名称',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _createPlaylist,
                    icon: const Icon(Icons.add),
                    label: const Text('创建'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.save_alt_outlined),
                    label: const Text('保存当前队列为歌单'),
                    onPressed: _saveQueueAsPlaylist,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.backup_outlined),
                    label: const Text('导出备份'),
                    onPressed: _exportPlaylists,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.restore_outlined),
                    label: const Text('导入备份'),
                    onPressed: _importPlaylists,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.input_outlined),
                    label: const Text('导入 M3U'),
                    onPressed: _importM3u,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _playlists.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.queue_music_outlined,
                              size: 64,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.25,
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text('还没有歌单，创建一个吧'),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemCount: _playlists.length,
                        itemBuilder: (context, index) {
                          final pl = _playlists[index];
                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor:
                                    theme.colorScheme.secondaryContainer,
                                child: Icon(
                                  Icons.queue_music,
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                              title: Text(pl.name),
                              subtitle: Text(
                                '${widget.container.playlists.tracksOf(pl.id).length} 首曲目',
                              ),
                              onTap: () => _showPlaylist(pl),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined),
                                    tooltip: '重命名',
                                    onPressed: () => _renameDialog(pl),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    tooltip: '删除',
                                    onPressed: () async {
                                      await widget.container.playlists.delete(
                                        pl.id,
                                      );
                                      if (mounted) setState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _saveQueueAsPlaylist() async {
    final tracks = widget.container.queue.tracks;
    if (tracks.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前播放队列为空')),
        );
      }
      return;
    }
    final name = await _promptText('保存队列为歌单', '歌单名称');
    if (name == null || name.trim().isEmpty) return;
    await widget.container.saveQueueAsPlaylist(name.trim());
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('队列已保存为歌单「${name.trim()}」')),
      );
    }
  }

  Future<void> _exportPlaylists() async {
    final data = widget.container.exportPlaylists();
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出歌单备份',
      fileName: 'mymusic_playlists.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (path == null) return;
    try {
      await File(path).writeAsString(
        const JsonEncoder.withIndent('  ').convert(data),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('歌单已导出')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败：$e')),
        );
      }
    }
  }

  Future<void> _importPlaylists() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '导入歌单备份',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final data = jsonDecode(await File(path).readAsString());
      if (data is! Map<String, dynamic>) throw const FormatException('格式错误');
      final count = await widget.container.importPlaylists(data);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已导入 $count 个歌单')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$e')),
        );
      }
    }
  }

  Future<void> _importM3u() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '导入 M3U / M3U8 歌单',
      type: FileType.custom,
      allowedExtensions: ['m3u', 'm3u8'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    final name = await _promptText('导入歌单名称', '例如：我的 M3U 歌单');
    if (name == null || name.trim().isEmpty) return;
    try {
      final (imported, skipped) = await widget.container.importM3uPlaylist(
        path,
        name.trim(),
      );
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              imported > 0
                  ? '已导入 $imported 首本地曲目'
                        '${skipped > 0 ? '；$skipped 条网络地址已跳过（需音源支持）' : ''}'
                  : '未找到可导入的本地音频路径${skipped > 0 ? '（$skipped 条网络地址已跳过）' : ''}',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$e')),
        );
      }
    }
  }

  Future<String?> _promptText(String title, String hint) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  void _renameDialog(Playlist pl) {
    final controller = TextEditingController(text: pl.name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名歌单'),
        content: TextField(controller: controller),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              if (controller.text.trim().isEmpty) return;
              await widget.container.playlists.rename(pl.id, controller.text);
              if (mounted) setState(() {});
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }
}
