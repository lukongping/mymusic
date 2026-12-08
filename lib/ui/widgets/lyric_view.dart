import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../contracts/errors.dart';
import '../../core/lyric.dart';
import '../../core/track.dart';
import '../../services/app_container.dart';

/// 歌词视图：逐行滚动（LRC）/ 逐字（QRC）/ 翻译双行。
class LyricView extends StatefulWidget {
  final AppContainer container;
  final Track track;

  /// 嵌入右侧「正在播放」面板时不使用 Dialog 外壳和关闭按钮。
  final bool embedded;

  const LyricView({
    super.key,
    required this.container,
    required this.track,
    this.embedded = false,
  });

  @override
  State<LyricView> createState() => _LyricViewState();
}

class _LyricViewState extends State<LyricView> {
  Lyric? _lyric;
  int _currentLine = -1;
  bool _loading = true;
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<ProgressEvent>? _progressSub;

  @override
  void initState() {
    super.initState();
    _loadLyric();
    _progressSub = widget.container.playback.progressStream.listen((event) {
      if (_lyric == null || !mounted) return;
      final index = _lyric!.indexAt(event.position);
      if (index != _currentLine) {
        setState(() => _currentLine = index);
        _scrollTo(index);
      }
    });
  }

  Future<void> _loadLyric() async {
    final raw = widget.container.lyric.getRaw(widget.track.id);
    if (raw != null) {
      setState(() {
        _lyric = widget.container.lyric.parseLocal(raw);
        _loading = false;
      });
      return;
    }
    final lyric = await widget.container.lyric.fetchFromPlugins(widget.track);
    if (mounted) {
      setState(() {
        _lyric = lyric;
        _loading = false;
      });
    }
  }

  /// 桌面歌词样式设置：字号 / 颜色 / 透明度，持久化并实时下发。
  Future<void> _showStyleDialog() async {
    final prefs = widget.container.prefs;
    var fontSize = await prefs.lyricFontSize();
    var color = await prefs.lyricColor();
    var opacity = await prefs.lyricOpacity();
    const colors = <int, String>{
      0xFFFFFFFF: '白',
      0xFFFF5252: '红',
      0xFF69F0AE: '绿',
      0xFF40C4FF: '蓝',
      0xFFFFD740: '黄',
      0xFFE040FB: '紫',
    };
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('桌面歌词样式'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 60, child: Text('字号')),
                  Expanded(
                    child: Slider(
                      value: fontSize,
                      min: 16,
                      max: 48,
                      divisions: 16,
                      label: fontSize.round().toString(),
                      onChanged: (v) => setDialogState(() => fontSize = v),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 60, child: Text('透明度')),
                  Expanded(
                    child: Slider(
                      value: opacity,
                      min: 0.2,
                      max: 1.0,
                      onChanged: (v) => setDialogState(() => opacity = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final entry in colors.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: color == entry.key,
                      avatar: CircleAvatar(
                        backgroundColor: Color(entry.key),
                        radius: 8,
                      ),
                      onSelected: (_) => setDialogState(() => color = entry.key),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                await widget.container.setLyricStyle(
                  fontSize: fontSize,
                  color: color,
                  opacity: opacity,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }

  /// 手动搜索歌词：搜候选曲目选一个，或直接切换到其它歌词源取词。
  Future<void> _showLyricPicker() async {
    final keywordController = TextEditingController(
      text: widget.track.title,
    );
    List<Track> candidates = const [];
    var searching = false;
    String? error;
    final sourceIds = widget.container.lyric.lyricSourceIds();

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.8,
          ),
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: Column(
              children: [
                Text('搜索歌词', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: keywordController,
                        decoration: const InputDecoration(
                          hintText: '歌名 / 歌手',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: searching
                          ? null
                          : () async {
                              setSheetState(() {
                                searching = true;
                                error = null;
                              });
                              try {
                                final result = await widget.container.lyric
                                    .searchCandidates(
                                  widget.track,
                                  keywordController.text,
                                );
                                if (ctx.mounted) {
                                  setSheetState(() {
                                    candidates = result;
                                    searching = false;
                                  });
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setSheetState(() {
                                    error = '$e';
                                    searching = false;
                                  });
                                }
                              }
                            },
                      child: const Text('搜索'),
                    ),
                  ],
                ),
                if (sourceIds.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '仅用指定音源取词',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final sid in sourceIds)
                        ActionChip(
                          label: Text(sid),
                          onPressed: () async {
                            final lyric = await widget.container.lyric
                                .fetchFromSource(sid, widget.track);
                            if (lyric != null && mounted) {
                              setState(() {
                                _lyric = lyric;
                                _currentLine = -1;
                              });
                            }
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                        ),
                    ],
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ],
                const SizedBox(height: 8),
                Expanded(
                  child: searching
                      ? const Center(child: CircularProgressIndicator())
                      : candidates.isEmpty
                          ? const Center(child: Text('输入关键词后点搜索'))
                          : ListView.builder(
                              itemCount: candidates.length,
                              itemBuilder: (context, index) {
                                final c = candidates[index];
                                return ListTile(
                                  leading: const Icon(Icons.lyrics_outlined),
                                  title: Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    c.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () async {
                                    final lyric = await widget.container.lyric
                                        .fetchFromPlugins(c);
                                    if (lyric != null && mounted) {
                                      setState(() {
                                        _lyric = lyric;
                                        _currentLine = -1;
                                      });
                                    }
                                    if (ctx.mounted) Navigator.pop(ctx);
                                  },
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scrollTo(int index) {
    if (index < 0 || !_scrollController.hasClients) return;
    _scrollController.animateTo(
      (index * 44.0).clamp(0.0, _scrollController.position.maxScrollExtent),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.embedded ? 16 : 20,
            widget.embedded ? 10 : 20,
            12,
            widget.embedded ? 10 : 20,
          ),
          child: Row(
            children: [
              Icon(Icons.lyrics, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.track.title,
                      style: widget.embedded
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      widget.track.artist,
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.manage_search_outlined),
                tooltip: '手动搜索歌词 / 切换歌词源',
                onPressed: _showLyricPicker,
              ),
              IconButton(
                icon: const Icon(Icons.palette_outlined),
                tooltip: '桌面歌词样式设置',
                onPressed: _showStyleDialog,
              ),
              IconButton(
                icon: Icon(
                  widget.container.desktopLyrics.isOpen
                      ? Icons.desktop_windows
                      : Icons.desktop_windows_outlined,
                ),
                tooltip: widget.container.desktopLyrics.isOpen
                    ? '关闭桌面歌词'
                    : '开启桌面歌词',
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
        Expanded(child: _buildLyricBody(theme)),
      ],
    );

    if (widget.embedded) return content;
    return Dialog(child: SizedBox(width: 480, height: 600, child: content));
  }

  Widget _buildLyricBody(ThemeData theme) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_lyric == null || _lyric!.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 48,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 12),
            const Text('暂无歌词'),
          ],
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(vertical: 100),
      itemCount: _lyric!.lines.length,
      itemBuilder: (context, index) {
        final line = _lyric!.lines[index];
        final isCurrent = index == _currentLine;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          child: Column(
            children: [
              Text(
                line.text,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: isCurrent
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.4),
                  fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
                  fontSize: isCurrent ? 20 : 17,
                ),
              ),
              if (_lyric!.translation != null &&
                  index < _lyric!.translation!.length)
                Text(
                  _lyric!.translation![index].text,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: isCurrent
                        ? theme.colorScheme.primary.withValues(alpha: 0.8)
                        : theme.colorScheme.onSurface.withValues(alpha: 0.3),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _scrollController.dispose();
    super.dispose();
  }
}
