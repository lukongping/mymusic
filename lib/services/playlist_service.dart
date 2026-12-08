import '../contracts/storage_plugin.dart';
import '../core/playlist.dart';
import '../core/track.dart';

/// 歌单服务：歌单 CRUD + 曲目增删 + 持久化。
/// 通过 StoragePlugin 抽象存储，不绑定具体后端。
class PlaylistService {
  static const String _box = 'mymusic_playlists';
  static const String _indexKey = '__playlist_index__';
  final StoragePlugin storage;
  final Map<String, Playlist> _playlists = {};
  final Map<String, Track> _trackCache = {};

  PlaylistService({required this.storage});

  Future<void> initialize() async {
    await storage.openBox(_box);
    final raw = await storage.get<List>(_box, _indexKey);
    if (raw == null) return;
    for (final item in raw) {
      try {
        final pl = Playlist.fromJson(Map<String, dynamic>.from(item as Map));
        _playlists[pl.id] = pl;
      } catch (_) {
        // 单条损坏不影响其它歌单。
      }
    }
    // 恢复曲目缓存
    for (final pl in _playlists.values) {
      for (final tid in pl.trackIds) {
        final t = await storage.get<Map>(_box, 'track:$tid');
        if (t != null) {
          try {
            _trackCache[tid] = Track.fromJson(Map<String, dynamic>.from(t));
          } catch (_) {}
        }
      }
    }
  }

  List<Playlist> get all =>
      _playlists.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Playlist? get(String id) => _playlists[id];

  /// 内置「我喜欢」歌单 ID（稳定标识，跨安装一致）。
  static const String favoriteId = 'pl___favorites__';

  /// 查找或创建「我喜欢」歌单。红心标记写入此歌单。
  Future<Playlist> ensureFavorites() async {
    final existing = _playlists[favoriteId];
    if (existing != null) return existing;
    final now = DateTime.now();
    final pl = Playlist(
      id: favoriteId,
      name: '我喜欢',
      createdAt: now,
      updatedAt: now,
    );
    _playlists[favoriteId] = pl;
    await _persist();
    return pl;
  }

  /// 按名称查找歌单（大小写敏感）。
  Playlist? findByName(String name) => _playlists.values
      .cast<Playlist?>()
      .firstWhere((p) => p?.name == name, orElse: () => null);

  /// 曲目是否已被红心收藏。
  bool isFavorite(String trackId) =>
      _playlists[favoriteId]?.trackIds.contains(trackId) ?? false;

  /// 切换红心收藏，返回切换后是否已收藏。
  Future<bool> toggleFavorite(Track track) async {
    final favorites = await ensureFavorites();
    if (isFavorite(track.id)) {
      await removeTrack(favorites.id, track.id);
      return false;
    }
    await addTrack(favorites.id, track);
    return true;
  }

  /// 批量加入曲目，去重。
  Future<int> addTracks(String id, Iterable<Track> tracks) async {
    final pl = _playlists[id];
    if (pl == null) return 0;
    final existing = pl.trackIds.toSet();
    var added = 0;
    for (final track in tracks) {
      if (existing.contains(track.id)) continue;
      existing.add(track.id);
      _trackCache[track.id] = track;
      await storage.put(_box, 'track:${track.id}', track.toJson());
      added++;
    }
    if (added == 0) return 0;
    _playlists[id] = pl.copyWith(
      trackIds: existing.toList(),
      updatedAt: DateTime.now(),
    );
    await _persist();
    return added;
  }

  Future<Playlist> create(String name) async {
    final now = DateTime.now();
    final pl = Playlist(
      id: 'pl_${now.microsecondsSinceEpoch}',
      name: name.trim(),
      createdAt: now,
      updatedAt: now,
    );
    _playlists[pl.id] = pl;
    await _persist();
    return pl;
  }

  Future<void> rename(String id, String newName) async {
    final pl = _playlists[id];
    if (pl == null) return;
    _playlists[id] = pl.copyWith(
      name: newName.trim(),
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> delete(String id) async {
    _playlists.remove(id);
    await storage.delete(_box, id);
    await _persist();
  }

  Future<void> setTracks(String id, List<Track> tracks) async {
    final pl = _playlists[id];
    if (pl == null) return;
    for (final track in tracks) {
      _trackCache[track.id] = track;
      await storage.put(_box, 'track:${track.id}', track.toJson());
    }
    _playlists[id] = pl.copyWith(
      trackIds: tracks.map((t) => t.id).toList(),
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  /// 歌单内曲目重排（拖拽排序）。
  /// [newIndex] 已按「移除项后」的目标位置修正（与 ReorderableListView.onReorderItem 一致）。
  Future<void> reorderTracks(String id, int oldIndex, int newIndex) async {
    final tracks = tracksOf(id);
    if (oldIndex < 0 || oldIndex >= tracks.length) return;
    if (newIndex < 0 || newIndex >= tracks.length || newIndex == oldIndex) {
      return;
    }
    final reordered = <Track>[...tracks];
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    await setTracks(id, reordered);
  }

  /// 导出全部歌单（含曲目详情）为可序列化结构，用于备份。
  Map<String, dynamic> exportAll() => {
    'version': 1,
    'playlists': _playlists.values.map((pl) {
      return {
        'playlist': pl.toJson(),
        'tracks': tracksOf(pl.id).map((t) => t.toJson()).toList(),
      };
    }).toList(),
  };

  /// 导入备份。merge=true 时按 id 覆盖同名歌单、保留其余；返回导入数量。
  /// 单条损坏跳过，不影响其它歌单。
  Future<int> importAll(Map<String, dynamic> data, {bool merge = true}) async {
    final raw = data['playlists'];
    if (raw is! List) return 0;
    if (!merge) {
      _playlists.clear();
      _trackCache.clear();
      await storage.clear(_box);
    }
    var imported = 0;
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        final pl = Playlist.fromJson(
          Map<String, dynamic>.from(item['playlist'] as Map),
        );
        final rawTracks = item['tracks'];
        final tracks = rawTracks is List
            ? rawTracks
                  .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
                  .toList()
            : <Track>[];
        _playlists[pl.id] = pl;
        for (final t in tracks) {
          _trackCache[t.id] = t;
          await storage.put(_box, 'track:${t.id}', t.toJson());
        }
        imported++;
      } catch (_) {
        // 单条歌单损坏跳过。
      }
    }
    await _persist();
    return imported;
  }

  Future<void> addTrack(String id, Track track) async {
    final pl = _playlists[id];
    if (pl == null || pl.trackIds.contains(track.id)) return;
    _trackCache[track.id] = track;
    await storage.put(_box, 'track:${track.id}', track.toJson());
    _playlists[id] = pl.copyWith(
      trackIds: [...pl.trackIds, track.id],
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> removeTrack(String id, String trackId) async {
    final pl = _playlists[id];
    if (pl == null) return;
    _playlists[id] = pl.copyWith(
      trackIds: pl.trackIds.where((t) => t != trackId).toList(),
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  List<Track> tracksOf(String id) {
    final pl = _playlists[id];
    if (pl == null) return const [];
    return pl.trackIds
        .map((tid) => _trackCache[tid])
        .whereType<Track>()
        .toList();
  }

  Future<void> _persist() async {
    await storage.put(
      _box,
      _indexKey,
      _playlists.values.map((p) => p.toJson()).toList(),
    );
  }
}
