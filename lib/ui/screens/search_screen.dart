import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../contracts/music_source.dart';
import '../../core/track.dart';
import '../../domain/search_aggregation.dart';
import '../../services/app_container.dart';
import '../../services/playability_service.dart';
import '../widgets/track_action_menu.dart';
import '../widgets/track_artwork.dart';

/// 在线搜索页：聚合多音源，去重、排序、失败降级。
/// 无预置推荐位——搜索是唯一入口。
class SearchScreen extends StatefulWidget {
  final AppContainer container;
  final VoidCallback? onOpenSettings;

  const SearchScreen({super.key, required this.container, this.onOpenSettings});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _platformLabels = {
    'wy': '网易云',
    'tx': 'QQ音乐',
    'kw': '酷我',
    'kg': '酷狗',
    'mg': '咪咕',
    'bilibili': '哔哩哔哩',
  };

  final TextEditingController _controller = TextEditingController();
  AggregatedResult? _result;
  bool _searching = false;
  String? _error;
  List<String> _history = const [];
  SearchType _searchType = SearchType.song;

  /// 可用性探测：搜索完成后后台并发探测，结果按"可播放/待验证/不可播放"分组。
  bool _probing = false;
  final Map<String, Playability> _playability = {};
  int _probeEpoch = 0;

  /// 探测期间列表保持搜索原序；只在检测到最后一首后一次性重排分组。
  /// 逐首 setState + 逐首重排会让列表不停跳动，用户实测体验很差。
  Timer? _probeRefreshTimer;

  @override
  void initState() {
    super.initState();
    widget.container.prefs.searchHistory().then((list) {
      if (mounted) setState(() => _history = list);
    });
  }

  /// 本地请求序号：快速连续搜索时，旧请求返回后不得覆盖新结果或清掉搜索中态。
  int _searchEpoch = 0;

  Future<void> _doSearch() async {
    final keyword = _controller.text.trim();
    if (keyword.isEmpty) return;
    final epoch = ++_searchEpoch;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      await widget.container.prefs.addSearchHistory(keyword);
      final result = await widget.container.search.search(
        keyword,
        type: _searchType,
      );
      // 旧请求已被更新请求取消（返回 null），或期间又发了新搜索：丢弃。
      if (result == null || epoch != _searchEpoch) return;
      final history = await widget.container.prefs.searchHistory();
      if (mounted && epoch == _searchEpoch) {
        setState(() {
          _result = result;
          _history = history;
          _playability.clear();
        });
        _startProbe(result.tracks, epoch);
      }
    } catch (e) {
      if (mounted && epoch == _searchEpoch) setState(() => _error = e.toString());
    } finally {
      // 只有最新请求才有权结束「搜索中」态。
      if (mounted && epoch == _searchEpoch) setState(() => _searching = false);
    }
  }

  /// 后台并发探测，边出结果边刷新列表；新一轮搜索会取消上一轮。
  Future<void> _startProbe(List<Track> tracks, int epoch) async {
    final epochAtStart = ++_probeEpoch;
    setState(() => _probing = true);
    await widget.container.playability.probeAll(
      tracks,
      shouldCancel: () => epoch != _searchEpoch || _probeEpoch != epochAtStart,
      onUpdate: (track, result) {
        if (!mounted || epoch != _searchEpoch) return;
        // 静默累积，最多每 500ms 刷新一次图标；不做排序、不改分组。
        _playability[track.fingerprint] = result;
        _probeRefreshTimer ??= Timer(const Duration(milliseconds: 500), () {
          _probeRefreshTimer = null;
          if (mounted && epoch == _searchEpoch) setState(() {});
        });
      },
    );
    _probeRefreshTimer?.cancel();
    _probeRefreshTimer = null;
    if (mounted && epoch == _searchEpoch && _probeEpoch == epochAtStart) {
      // 全部探测完成，一次性重排为可播放 / 待验证 / 不可播放三组。
      setState(() => _probing = false);
    }
  }

  String _friendlyError(String raw) {
    if (raw.contains('unmodifiable')) {
      return '搜索历史写入失败，已自动恢复。请重试。';
    }
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Network is unreachable')) {
      return '网络不可用，请检查连接后重试。';
    }
    if (raw.contains('Timeout') || raw.contains('timeout')) {
      return '搜索超时，音源响应较慢，请重试。';
    }
    if (raw.contains('HTTP')) {
      return '音源服务暂时不可用，请稍后重试。';
    }
    return '搜索未能完成，请重试。';
  }

  /// 内置搜索无法覆盖的冷门曲目，可用「平台 + 歌曲 ID」手工构造后交给 LX 解析。
  Future<void> _showAddLxTrackDialog() async {
    var platform = 'wy';
    final idController = TextEditingController();
    final titleController = TextEditingController();
    final artistController = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从落雪 LX 音源添加曲目'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '内置搜索覆盖主流平台。若搜不到冷门曲目，'
                '请选择平台并填写歌曲 ID，交给已导入的 LX 脚本解析。',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: platform,
                decoration: const InputDecoration(labelText: '平台'),
                items:
                    const {
                          'wy': '网易云',
                          'tx': 'QQ音乐',
                          'kw': '酷我',
                          'kg': '酷狗',
                          'mg': '咪咕',
                          'bilibili': '哔哩哔哩',
                        }.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ),
                        )
                        .toList(),
                onChanged: (v) => platform = v ?? 'qq',
              ),
              const SizedBox(height: 8),
              TextField(
                controller: idController,
                decoration: const InputDecoration(labelText: '歌曲 ID（必填）'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: '歌曲名（必填）'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: artistController,
                decoration: const InputDecoration(labelText: '艺人'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (idController.text.trim().isEmpty ||
                  titleController.text.trim().isEmpty) {
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('加入队列'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final track = Track.online(
      sourceId: platform,
      rawId: idController.text.trim(),
      title: titleController.text.trim(),
      artist: artistController.text.trim(),
    );
    widget.container.queue.add(track);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已加入队列，点击播放条播放按钮取流')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = ((constraints.maxWidth - 980) / 2)
                .clamp(24.0, 96.0)
                .toDouble();
            return Padding(
              padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '在线搜索',
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '内置覆盖网易云 / QQ / 酷我 / 酷狗 / 咪咕，'
                              '点击结果即加入队列并播放；播放地址由已启用音源解析。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '5 个平台',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _controller,
                    onSubmitted: (_) => _doSearch(),
                    decoration: InputDecoration(
                      hintText: '搜索歌曲、艺人或专辑关键词',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        tooltip: '搜索',
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: _searching ? null : _doSearch,
                      ),
                      filled: true,
                      fillColor: theme.colorScheme.surfaceContainerLowest,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: theme.dividerColor.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in {
                        SearchType.song: '歌曲',
                        SearchType.album: '专辑',
                        SearchType.artist: '歌手',
                      }.entries)
                        ChoiceChip(
                          label: Text(entry.value),
                          selected: _searchType == entry.key,
                          onSelected: (_) {
                            setState(() => _searchType = entry.key);
                            if (_controller.text.trim().isNotEmpty) _doSearch();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _showAddLxTrackDialog,
                      icon: const Icon(Icons.add_link, size: 18),
                      label: const Text('搜不到？按平台 + 歌曲 ID 添加'),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    _buildErrorCard(theme),
                  ],
                  const SizedBox(height: 12),
                  Expanded(child: _buildResult(theme)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildErrorCard(ThemeData theme) {
    return Card(
      color: theme.colorScheme.errorContainer.withValues(alpha: 0.55),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Icon(
              Icons.error_outline,
              color: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _friendlyError(_error!),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _error!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer.withValues(
                        alpha: 0.65,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.tonal(onPressed: _doSearch, child: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _buildResult(ThemeData theme) {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_result == null) {
      if (_history.isEmpty) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.travel_explore_outlined,
                size: 64,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.25),
              ),
              const SizedBox(height: 16),
              const Text('输入关键词搜索全网音源'),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('搜索历史', style: theme.textTheme.titleSmall),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  await widget.container.prefs.clearSearchHistory();
                  if (mounted) setState(() => _history = const []);
                },
                child: const Text('清空'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final term in _history)
                ActionChip(
                  label: Text(term),
                  onPressed: () {
                    _controller.text = term;
                    _doSearch();
                  },
                ),
            ],
          ),
        ],
      );
    }
    if (_result!.tracks.isEmpty) {
      final noSearchSource = _result!.availableSources == 0;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off,
              size: 48,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 12),
            Text(
              noSearchSource ? '当前没有支持关键词搜索的音源' : '未找到结果',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                noSearchSource
                    ? '内置搜索未启用或全部平台请求失败。请在设置中检查网络，'
                          '或点上方按钮按「平台 + 歌曲 ID」手工添加曲目。'
                    : '试试更换关键词；若结果无法播放，请导入并启用匹配的 '
                          'LX / MusicFree 脚本。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (noSearchSource && widget.onOpenSettings != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: widget.onOpenSettings,
                icon: const Icon(Icons.settings),
                label: const Text('去设置导入可搜索音源'),
              ),
            ],
          ],
        ),
      );
    }

    // 取流源（playUrl）与搜索源是两回事：内置搜索能找到歌，但没有 LX/MusicFree
    // 脚本就无法解析播放地址。点播前必须让用户知道这一点，否则就是「搜得到、播不了」。
    final playSourceCount = widget.container.pluginHost
        .rankedSources(capability: 'playUrl')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '找到 ${_result!.tracks.length} 首'
          '${_result!.failedSources.isNotEmpty ? ' · ${_result!.failedSources.length} 个音源不可用' : ''}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (playSourceCount == 0)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.error.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前没有可用的播放音源，下面歌曲只能看、暂不能播放',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '内置搜索负责找歌；播放地址需由落雪 LX / MusicFree 脚本解析。'
                        '请到设置页导入并启用一个音源脚本，再点击歌曲即可播放。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer.withValues(
                            alpha: 0.85,
                          ),
                        ),
                      ),
                      if (widget.onOpenSettings != null) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: widget.onOpenSettings,
                            icon: const Icon(Icons.settings, size: 16),
                            label: const Text('去设置导入音源'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        if (_probing) _buildProbeStatus(theme),
        const SizedBox(height: 8),
        Expanded(
          child: _probing
              ? _buildFlatResults(theme)
              : _buildGroupedResults(theme),
        ),
      ],
    );
  }

  /// 状态条固定在结果区上方，不随列表滚动/重排而跳动。
  Widget _buildProbeStatus(ThemeData theme) {
    return Row(
      children: [
        SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '正在检测可播放性（${_playability.length}/${_result?.tracks.length ?? 0}）'
          ' · 不影响直接点播，检测完成后自动分组',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
          ),
        ),
      ],
    );
  }

  /// 检测中：保持搜索原序，只更新行尾状态图标，绝不重排列表。
  Widget _buildFlatResults(ThemeData theme) {
    final tracks = _result?.tracks ?? const <Track>[];
    return ListView.builder(
      itemCount: tracks.length,
      itemBuilder: (context, index) =>
          _buildTrackRow(theme, tracks[index], index, tracks),
    );
  }

  /// 按可用性分组：可播放 → 待验证 → 不可播放。
  /// 排序是稳定的，组内保留原搜索排序。
  List<Track> _sortedTracks() {
    final tracks = List<Track>.from(_result!.tracks);
    int rank(Track t) => switch (_playability[t.fingerprint] ?? Playability.unknown) {
      Playability.available => 0,
      Playability.unknown => 1,
      Playability.unavailable => 2,
    };
    tracks.sort((a, b) => rank(a).compareTo(rank(b)));
    return tracks;
  }

  Widget _buildGroupedResults(ThemeData theme) {
    final sorted = _sortedTracks();
    final groups = <Playability, List<Track>>{};
    for (final track in sorted) {
      final state = _playability[track.fingerprint] ?? Playability.unknown;
      groups.putIfAbsent(state, () => []).add(track);
    }

    final sections = <Widget>[];
    for (final state in [
      Playability.available,
      Playability.unknown,
      Playability.unavailable,
    ]) {
      final list = groups[state];
      if (list == null || list.isEmpty) continue;
      sections.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
          child: Row(
            children: [
              Icon(
                switch (state) {
                  Playability.available => Icons.check_circle,
                  Playability.unknown => Icons.help_outline,
                  Playability.unavailable => Icons.cancel_outlined,
                },
                size: 15,
                color: switch (state) {
                  Playability.available => theme.colorScheme.primary,
                  Playability.unknown => theme.colorScheme.onSurface
                      .withValues(alpha: 0.55),
                  Playability.unavailable => theme.colorScheme.error,
                },
              ),
              const SizedBox(width: 8),
              Text(
                switch (state) {
                  Playability.available => '可播放 · ${list.length}',
                  Playability.unknown => '待验证 · ${list.length}',
                  Playability.unavailable => '当前音源无法播放 · ${list.length}',
                },
                style: theme.textTheme.titleSmall?.copyWith(
                  color: switch (state) {
                    Playability.available => theme.colorScheme.primary,
                    Playability.unknown => theme.colorScheme.onSurface
                        .withValues(alpha: 0.7),
                    Playability.unavailable => theme.colorScheme.error,
                  },
                ),
              ),
            ],
          ),
        ),
      );
      for (var i = 0; i < list.length; i++) {
        sections.add(_buildTrackRow(theme, list[i], i, list));
      }
    }

    return ListView(children: sections);
  }

  Widget _buildTrackRow(
    ThemeData theme,
    Track track,
    int index,
    List<Track> group,
  ) {
    final playState = _playability[track.fingerprint] ?? Playability.unknown;
              return ListTile(
                leading: TrackArtwork(track: track, size: 46, radius: 9),
                title: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${track.artist.isEmpty ? '未知艺人' : track.artist}'
                  '${track.album == null || track.album!.isEmpty ? '' : ' · ${track.album}'}'
                  ' · ${_platformLabels[track.sourceId] ?? track.sourceId ?? '本地'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (track.duration > Duration.zero)
                      Text(
                        '${track.duration.inMinutes}:${track.duration.inSeconds.remainder(60).toString().padLeft(2, '0')}',
                        style: theme.textTheme.bodySmall,
                      ),
                    const SizedBox(width: 6),
                    if (playState == Playability.unavailable)
                      Tooltip(
                        message: '当前音源无法解析该曲播放地址',
                        child: Icon(
                          Icons.cancel_outlined,
                          size: 16,
                          color: theme.colorScheme.error,
                        ),
                      )
                    else if (playState == Playability.available)
                      Tooltip(
                        message: '已验证可播放',
                        child: Icon(
                          Icons.check_circle,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    const SizedBox(width: 6),
                    TrackActionMenu(
                      container: widget.container,
                      track: track,
                      playContext: group,
                      startIndex: index,
                      compact: true,
                    ),
                  ],
                ),
                onTap: () async {
                  // 点播前拦截：没有取流源就即时说明原因，不把歌塞进队列、
                  // 不启动播放，避免「进度在跑却没声音/放着旧曲」的错乱。
                  final canPlay = widget.container.pluginHost
                      .rankedSources(capability: 'playUrl')
                      .any((e) => e.enabled);
                  if (!canPlay && track.origin == TrackOrigin.online) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: const Text(
                          '无法播放：请先到设置页导入并启用落雪 LX / MusicFree 音源脚本，'
                          '内置搜索只负责找歌。',
                        ),
                        duration: const Duration(seconds: 4),
                        action: widget.onOpenSettings == null
                            ? null
                            : SnackBarAction(
                                label: '去设置',
                                onPressed: widget.onOpenSettings!,
                              ),
                      ),
                    );
                    return;
                  }
                  widget.container.queue.setList(
                    group,
                    startIndex: index,
                  );
                  await widget.container.playback.play();
                },
              );
  }

  @override
  void dispose() {
    _probeRefreshTimer?.cancel();
    _controller.dispose();
    widget.container.search.cancel();
    super.dispose();
  }
}
