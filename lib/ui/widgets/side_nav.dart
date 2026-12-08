import 'package:material_ui/material_ui.dart';

/// 左侧导航：按「音乐」和「系统」分组。
/// 播放面板已改为底部调出的抽屉，不再在侧栏常驻开关。
class SideNav extends StatelessWidget {
  final int selectedIndex;
  final void Function(int) onNavigate;

  const SideNav({
    super.key,
    required this.selectedIndex,
    required this.onNavigate,
  });

  /// 索引与 AppShell._screens 保持一致。
  static const _musicItems = [
    (Icons.library_music_outlined, Icons.library_music, '曲库'),
    (Icons.search_outlined, Icons.search, '在线搜索'),
    (Icons.playlist_play_outlined, Icons.playlist_play, '在线歌单'),
    (Icons.queue_music_outlined, Icons.queue_music, '我的歌单'),
  ];

  static const _systemItems = [(Icons.settings_outlined, Icons.settings, '设置')];
  static const int settingsIndex = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 212,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          right: BorderSide(color: theme.dividerColor.withValues(alpha: 0.55)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 26),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.audiotrack_rounded,
                    color: theme.colorScheme.onPrimary,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 11),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MyMusic',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'LISTEN YOUR WAY',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.42,
                        ),
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          _sectionLabel(theme, '音乐'),
          for (var i = 0; i < _musicItems.length; i++)
            _NavItem(
              icon: selectedIndex == i ? _musicItems[i].$2 : _musicItems[i].$1,
              label: _musicItems[i].$3,
              selected: selectedIndex == i,
              onTap: () => onNavigate(i),
            ),
          const SizedBox(height: 18),
          _sectionLabel(theme, '系统'),
          for (var i = 0; i < _systemItems.length; i++)
            _NavItem(
              icon: selectedIndex == settingsIndex + i
                  ? _systemItems[i].$2
                  : _systemItems[i].$1,
              label: _systemItems[i].$3,
              selected: selectedIndex == settingsIndex + i,
              onTap: () => onNavigate(settingsIndex + i),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: OutlinedButton.icon(
              onPressed: () => onNavigate(2),
              icon: const Icon(Icons.playlist_add_outlined, size: 18),
              label: const Text('发现歌单'),
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size.fromHeight(42),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Text(
              '社区音源可用性由提供者负责\n请自行判断来源可靠性',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.72),
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(ThemeData theme, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurface.withValues(alpha: 0.72);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: selected
            ? theme.colorScheme.primaryContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          children: [
            if (selected)
              Positioned(
                left: 0,
                top: 10,
                bottom: 10,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ListTile(
              leading: Icon(icon, color: color, size: 21),
              title: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: color,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              onTap: onTap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }
}
