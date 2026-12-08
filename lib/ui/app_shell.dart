import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop_lyrics/lyrics_protocol.dart';
import '../services/app_container.dart';
import 'screens/library_screen.dart';
import 'screens/search_screen.dart';
import 'screens/online_playlists_screen.dart';
import 'screens/playlists_screen.dart';
import 'screens/settings_screen.dart';
import 'widgets/mini_player.dart';
import 'widgets/now_playing_panel.dart';
import 'widgets/side_nav.dart';

/// 桌面播放器布局（对齐主流商业播放器）：
/// 左侧导航 + 全宽内容区 + 底部播放条；
/// 正在播放面板不再常驻右侧，而是从底部点击调出的抽屉，避免挤压内容。
class AppShell extends StatefulWidget {
  final AppContainer container;

  const AppShell({super.key, required this.container});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;
  NowPlayingTab _panelTab = NowPlayingTab.queue;
  bool _dragging = false;
  bool _panelOpen = false;
  final GlobalKey<NowPlayingPanelState> _panelKey = GlobalKey<NowPlayingPanelState>();

  late final List<Widget> _screens;

  @override
  void initState() {
    super.initState();
    _screens = [
      LibraryScreen(container: widget.container),
      SearchScreen(
        container: widget.container,
        onOpenSettings: () => _onNavigate(4),
      ),
      OnlinePlaylistsScreen(container: widget.container),
      PlaylistsScreen(container: widget.container),
      SettingsScreen(container: widget.container),
    ];
    // TEMP SELFTEST：自动化验证桌面歌词子窗口，验证后移除。
    if (Platform.environment['MYMUSIC_SELFTEST_LYRICS'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await widget.container.desktopLyrics.toggle();
        LyricsProtocol.selftestLog(
          'MAIN opened isOpen=${widget.container.desktopLyrics.isOpen} '
          'error=${widget.container.desktopLyrics.lastError}',
        );
        // 再等 3 秒确认子引擎通道稳定、进程未崩。
        await Future<void>.delayed(const Duration(seconds: 3));
        LyricsProtocol.selftestLog(
          'MAIN after3s isOpen=${widget.container.desktopLyrics.isOpen} '
          'error=${widget.container.desktopLyrics.lastError} DONE',
        );
        // 自测完成后自行退出，避免 SIGKILL 丢失缓冲输出。
        exit(0);
      });
    }
  }

  void _onNavigate(int index) {
    setState(() => _selectedIndex = index);
  }

  /// 从底部弹出「正在播放」抽屉。酷狗/QQ音乐同款：内容区始终全宽，
  /// 队列/歌词按需调出，不长期占用横向空间。
  void _openPanel(NowPlayingTab tab) {
    // 面板已打开时只切页，不再叠一层弹窗。
    if (_panelOpen) {
      _panelKey.currentState?.switchTo(tab);
      return;
    }
    _panelTab = tab;
    _panelOpen = true;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.94,
      ),
      builder: (_) => NowPlayingPanel(
        key: _panelKey,
        container: widget.container,
        tab: _panelTab,
        // 这里不能 setState：showModalBottomSheet 的 builder 只调用一次，
        // 外部重建根本传不到弹窗内部（旧版 tab 切不动的根因）。
        onTabChanged: (next) => _panelTab = next,
        onClose: () => Navigator.of(context).pop(),
        embedded: false,
      ),
    ).whenComplete(() => _panelOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) async {
        setState(() => _dragging = false);
        await _handleDrop(details.files.map((f) => f.path).toList());
      },
      child: Stack(
        children: [
          Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      SideNav(
                        selectedIndex: _selectedIndex,
                        onNavigate: _onNavigate,
                      ),
                      // 内容区全宽：不再被右侧常驻面板挤压。
                      // IndexedStack 保活所有页面：切到设置/曲库再切回搜索时保留结果。
                      Expanded(
                        child: IndexedStack(
                          index: _selectedIndex,
                          children: _screens,
                        ),
                      ),
                    ],
                  ),
                ),
                MiniPlayer(
                  container: widget.container,
                  onOpenPanel: _openPanel,
                ),
              ],
            ),
          ),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Theme.of(context).colorScheme.primary.withValues(
                    alpha: 0.12,
                  ),
                  alignment: Alignment.center,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 20,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.file_download_outlined,
                            size: 40,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(height: 12),
                          const Text('松开以导入音频文件或文件夹'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 处理拖入的文件/文件夹：音频文件直接扫描入曲库，文件夹递归扫描。
  Future<void> _handleDrop(List<String> paths) async {
    if (paths.isEmpty) return;
    var added = 0;
    var folders = 0;
    for (final path in paths) {
      try {
        final entity = FileSystemEntity.typeSync(path);
        if (entity == FileSystemEntityType.directory) {
          final result = await widget.container.library.scanDirectory(path);
          added += result.added + result.updated;
          folders++;
        } else if (entity == FileSystemEntityType.file) {
          // 单文件：把所在目录作为根做增量扫描（底层按扩展名过滤，非音频被跳过）。
          final dir = Directory(path).parent.path;
          final result = await widget.container.library.scanDirectory(dir);
          added += result.added + result.updated;
        }
      } catch (_) {
        // 单个路径失败不影响其它拖入项。
      }
    }
    if (added > 0) await widget.container.persistLibrary();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added > 0
                ? '已导入 $added 首曲目${folders > 0 ? '（含 $folders 个文件夹）' : ''}'
                : '未发现可导入的音频文件',
          ),
        ),
      );
    }
  }
}
