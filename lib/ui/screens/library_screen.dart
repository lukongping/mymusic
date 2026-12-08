import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import '../../services/app_container.dart';
import '../../services/local_library_service.dart';
import '../../core/track.dart';
import '../widgets/track_action_menu.dart';

/// 曲库页：本地音乐首页。导入目录、扫描、搜索、分类、列表。
class LibraryScreen extends StatefulWidget {
  final AppContainer container;

  const LibraryScreen({super.key, required this.container});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<Track> _tracks = [];
  bool _scanning = false;
  ScanResult? _lastScan;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _tracks = widget.container.library.search(_searchController.text);
    if (mounted) setState(() {});
  }

  Future<void> _importDirectory() async {
    final path = await FilePicker.platform.getDirectoryPath();
    if (path == null) return;

    setState(() => _scanning = true);
    try {
      final result = await widget.container.addLibraryRootAndScan(path);
      if (mounted) {
        setState(() {
          _lastScan = result;
        });
      }
      _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '扫描完成：新增 ${result.added} 首，更新 ${result.updated} 首，'
              '跳过 ${result.skipped} 首，失败 ${result.failed} 首',
            ),
          ),
        );
      }
    } catch (e) {
      // 扫描含无权限子目录/损坏文件时底层会抛错；必须恢复按钮并给出提示，
      // 否则 _scanning 永远为 true，「导入目录」按钮永久禁用、界面卡死。
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('扫描失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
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
              Row(
                children: [
                  Text('本地曲库', style: theme.textTheme.headlineMedium),
                  const Spacer(),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('管理目录'),
                    onPressed: _scanning ? null : _showRootsManager,
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _scanning ? null : _importDirectory,
                    icon: _scanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.folder_open),
                    label: Text(_scanning ? '扫描中…' : '导入目录'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${widget.container.library.trackCount} 首曲目 · '
                '${widget.container.library.roots.length} 个目录',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              if (_lastScan != null) ...[
                const SizedBox(height: 8),
                Text(
                  '上次扫描：新增 ${_lastScan!.added} / 更新 ${_lastScan!.updated} '
                  '/ 跳过 ${_lastScan!.skipped} / 失败 ${_lastScan!.failed}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 20),
              _buildSearchBar(theme),
              const SizedBox(height: 12),
              _buildCategoryChips(theme),
              const SizedBox(height: 12),
              Expanded(child: _buildTrackList(theme)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar(ThemeData theme) {
    return TextField(
      controller: _searchController,
      onChanged: (_) => _refresh(),
      decoration: InputDecoration(
        hintText: '搜索曲名、艺人、专辑…',
        prefixIcon: const Icon(Icons.search),
        filled: true,
        fillColor: theme.colorScheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildCategoryChips(ThemeData theme) {
    const categories = ['全部', 'artist', 'album', 'genre'];
    const labels = {
      '全部': '全部',
      'artist': '艺人',
      'album': '专辑',
      'genre': '流派',
    };
    return Wrap(
      spacing: 8,
      children: [
        for (final cat in categories)
          FilterChip(
            label: Text(labels[cat]!),
            selected: _filter == (cat == '全部' ? '' : cat),
            onSelected: (_) {
              if (cat == '全部') {
                _filter = '';
                _refresh();
              } else {
                _showCategory(theme, cat);
              }
            },
          ),
        ActionChip(
          avatar: const Icon(Icons.folder_outlined, size: 18),
          label: const Text('文件夹'),
          onPressed: _showFolders,
        ),
        ActionChip(
          avatar: const Icon(Icons.merge_type, size: 18),
          label: const Text('重复歌曲'),
          onPressed: _showDuplicates,
        ),
      ],
    );
  }

  /// 按文件所在文件夹分组浏览（路径的父目录）。
  void _showFolders() {
    final groups = <String, List<Track>>{};
    for (final track in widget.container.library.allTracks) {
      final path = track.playableUrl ?? '';
      final sep = path.contains('\\') ? '\\' : '/';
      final parts = path.split(sep);
      final folder = parts.length > 1 ? parts.sublist(0, parts.length - 1).join(sep) : path;
      groups.putIfAbsent(folder, () => []).add(track);
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
        child: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('按文件夹浏览', style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final entry in groups.entries)
              ListTile(
                leading: const Icon(Icons.folder),
                title: Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${entry.value.length} 首'),
                onTap: () {
                  setState(() {
                    _tracks = entry.value;
                    _filter = 'folder';
                  });
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 重复歌曲识别：按指纹分组，只展示有重复的组。
  void _showDuplicates() {
    final groups = widget.container.library.findDuplicates();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
        child: groups.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('未发现重复歌曲')),
              )
            : ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '发现 ${groups.length} 组重复歌曲',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                  for (final entry in groups.entries)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final track in entry.value)
                          ListTile(
                            leading: const Icon(Icons.audiotrack),
                            title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              track.playableUrl ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: '从曲库移除（不删除文件）',
                              onPressed: () {
                                widget.container.library.removeTrack(track.id);
                                _persistAndRefresh();
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                            ),
                          ),
                        const Divider(),
                      ],
                    ),
                ],
              ),
      ),
    );
  }

  Future<void> _persistAndRefresh() async {
    await widget.container.persistLibrary();
    _refresh();
  }

  /// 扫描目录管理：查看已保存目录、移除、重新扫描全部。
  void _showRootsManager() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '扫描目录（${widget.container.library.roots.length}）',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('添加目录'),
                        onPressed: () async {
                          final path = await FilePicker.platform.getDirectoryPath();
                          if (path == null) return;
                          await widget.container.addLibraryRootAndScan(path);
                          if (ctx.mounted) setSheetState(() {});
                          _refresh();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.refresh),
                      label: const Text('重扫全部'),
                      onPressed: () async {
                        final count = await widget.container.rescanAllRoots();
                        if (ctx.mounted) {
                          setSheetState(() {});
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('重新扫描完成：更新 $count 首')),
                          );
                        }
                        _refresh();
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: widget.container.library.roots.isEmpty
                    ? const Center(child: Text('还没有扫描目录'))
                    : ListView.builder(
                        itemCount: widget.container.library.roots.length,
                        itemBuilder: (context, index) {
                          final root = widget.container.library.roots[index];
                          return ListTile(
                            leading: const Icon(Icons.folder),
                            title: Text(
                              root,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: '移除目录（不删除文件）',
                              onPressed: () async {
                                await widget.container.removeLibraryRoot(root);
                                if (ctx.mounted) setSheetState(() {});
                              },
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

  void _showCategory(ThemeData theme, String field) {
    final groups = widget.container.library.groupBy(field);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '按${field == 'artist'
                  ? '艺人'
                  : field == 'album'
                  ? '专辑'
                  : '流派'}浏览',
              style: theme.textTheme.titleMedium,
            ),
          ),
          for (final entry in groups.entries)
            ListTile(
              title: Text(entry.key),
              subtitle: Text('${entry.value.length} 首'),
              onTap: () {
                setState(() {
                  _tracks = entry.value;
                  _filter = field;
                });
                Navigator.pop(ctx);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildTrackList(ThemeData theme) {
    if (_tracks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_note_outlined,
              size: 64,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.25),
            ),
            const SizedBox(height: 16),
            Text('曲库为空，点击右上角「导入目录」开始', style: theme.textTheme.bodyMedium),
          ],
        ),
      );
    }
    return ListView.builder(
      itemCount: _tracks.length,
      itemBuilder: (context, index) {
        final track = _tracks[index];
        return ListTile(
          leading: _buildArtwork(theme),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${track.artist}${track.album != null ? ' · ${track.album}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatDuration(track.duration),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(width: 4),
              TrackActionMenu(
                container: widget.container,
                track: track,
                playContext: _tracks,
                startIndex: index,
                onChanged: _refresh,
                compact: true,
              ),
            ],
          ),
          onTap: () async {
            widget.container.queue.setList(_tracks, startIndex: index);
            await widget.container.playback.play();
          },
        );
      },
    );
  }

  Widget _buildArtwork(ThemeData theme) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        Icons.audiotrack,
        color: theme.colorScheme.onPrimaryContainer,
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }
}
