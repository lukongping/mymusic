import 'package:material_ui/material_ui.dart';

import '../../core/track.dart';

/// 统一封面组件：网络封面失败时回落为稳定的音轨占位图。
class TrackArtwork extends StatelessWidget {
  final Track? track;
  final double? size;
  final double radius;
  final IconData fallbackIcon;

  const TrackArtwork({
    super.key,
    required this.track,
    this.size,
    this.radius = 10,
    this.fallbackIcon = Icons.album,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = track?.artworkUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: url == null || url.isEmpty
            ? _fallback(theme)
            : Image.network(
                url,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => _fallback(theme),
              ),
      ),
    );
  }

  Widget _fallback(ThemeData theme) {
    return Container(
      color: theme.colorScheme.primaryContainer,
      alignment: Alignment.center,
      child: Icon(
        fallbackIcon,
        color: theme.colorScheme.onPrimaryContainer,
        size: (size ?? 96) * 0.38,
      ),
    );
  }
}
