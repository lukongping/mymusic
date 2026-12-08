import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../contracts/storage_plugin.dart';

/// 单条音频缓存索引。
class CacheEntry {
  final String trackId;
  final String path;
  final int size;
  final DateTime createdAt;
  final DateTime lastAccess;

  const CacheEntry({
    required this.trackId,
    required this.path,
    required this.size,
    required this.createdAt,
    required this.lastAccess,
  });

  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'path': path,
    'size': size,
    'createdAt': createdAt.toIso8601String(),
    'lastAccess': lastAccess.toIso8601String(),
  };

  factory CacheEntry.fromJson(Map<String, dynamic> json) => CacheEntry(
    trackId: json['trackId'] as String,
    path: json['path'] as String,
    size: (json['size'] as num?)?.toInt() ?? 0,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    lastAccess:
        DateTime.tryParse(json['lastAccess'] as String? ?? '') ??
        DateTime.now(),
  );
}

/// 音频缓存服务：下载在线歌曲到本地，容量上限 + LRU 淘汰，离线可用。
///
/// 索引存 StoragePlugin（KV），文件存应用数据目录 audio_cache/。
/// 纯文件 + http，不依赖具体播放引擎。
class AudioCacheService {
  static const String _box = 'mymusic_audio_cache';
  final StoragePlugin storage;
  final http.Client _http;
  Directory? _dir;
  final Map<String, CacheEntry> _index = {};

  /// [cacheDir] 可注入自定义目录（测试用）；生产走应用支持目录。
  AudioCacheService({
    required this.storage,
    http.Client? httpClient,
    Directory? cacheDir,
  }) : _http = httpClient ?? http.Client(),
       _cacheDirOverride = cacheDir;

  final Directory? _cacheDirOverride;

  Future<void> initialize() async {
    await storage.openBox(_box);
    if (_cacheDirOverride != null) {
      _dir = _cacheDirOverride;
    } else {
      final dir = await getApplicationSupportDirectory();
      _dir = Directory('${dir.path}${Platform.pathSeparator}audio_cache');
    }
    if (!_dir!.existsSync()) await _dir!.create(recursive: true);
    // 恢复索引并清理失效文件。
    final raw = storage.exportBox(_box);
    for (final entry in raw.values) {
      if (entry is! Map) continue;
      try {
        final e = CacheEntry.fromJson(Map<String, dynamic>.from(entry));
        if (File(e.path).existsSync()) _index[e.trackId] = e;
      } catch (_) {}
    }
  }

  /// 命中缓存：返回本地文件路径，并刷新 lastAccess。
  String? cachedPath(String trackId) {
    final entry = _index[trackId];
    if (entry == null) return null;
    final file = File(entry.path);
    if (!file.existsSync()) {
      _index.remove(trackId);
      storage.delete(_box, trackId);
      return null;
    }
    final touched = CacheEntry(
      trackId: entry.trackId,
      path: entry.path,
      size: entry.size,
      createdAt: entry.createdAt,
      lastAccess: DateTime.now(),
    );
    _index[trackId] = touched;
    storage.put(_box, trackId, touched.toJson());
    return entry.path;
  }

  bool isCached(String trackId) => cachedPath(trackId) != null;

  /// 把任意 track id 转成跨平台安全文件名（去除 Windows 非法字符）。
  static String _safeFileName(String id) {
    final cleaned = id.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
    return cleaned.isEmpty ? 'cache' : cleaned;
  }

  /// 下载并缓存；返回本地文件路径。失败返回 null。
  Future<String?> cacheUrl(
    String trackId,
    String url, {
    Map<String, String> headers = const {},
    void Function(int received, int? total)? onProgress,
  }) async {
    final existing = cachedPath(trackId);
    if (existing != null) return existing;
    final dir = _dir;
    if (dir == null) return null;
    try {
      final request = http.Request('GET', Uri.parse(url));
      request.headers.addAll(headers);
      final response = await _http.send(request);
      if (response.statusCode != 200) return null;
      // track.id 形如 "wy:123" / "local:hash"，冒号在 Windows 文件名非法，
      // 必须转成安全文件名，否则 openWrite 抛错被 catch 吞掉 → 缓存永远为空。
      final safeId = _safeFileName(trackId);
      final tmpPath = '${dir.path}${Platform.pathSeparator}$safeId.part';
      final tmp = File(tmpPath);
      final sink = tmp.openWrite();
      var received = 0;
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, response.contentLength);
      }
      await sink.close();
      final finalPath = '${dir.path}${Platform.pathSeparator}$safeId.cache';
      if (tmp.existsSync()) await tmp.rename(finalPath);
      final entry = CacheEntry(
        trackId: trackId,
        path: finalPath,
        size: received,
        createdAt: DateTime.now(),
        lastAccess: DateTime.now(),
      );
      _index[trackId] = entry;
      await storage.put(_box, trackId, entry.toJson());
      return finalPath;
    } catch (_) {
      return null;
    }
  }

  /// 按容量上限（MB）执行 LRU 淘汰。返回清理的条目数。
  Future<int> enforceLimit(int limitMb) async {
    final limitBytes = limitMb * 1024 * 1024;
    var total = _index.values.fold<int>(0, (sum, e) => sum + e.size);
    if (total <= limitBytes) return 0;
    final sorted = _index.values.toList()
      ..sort((a, b) => a.lastAccess.compareTo(b.lastAccess));
    var removed = 0;
    for (final entry in sorted) {
      if (total <= limitBytes) break;
      try {
        final file = File(entry.path);
        if (file.existsSync()) await file.delete();
      } catch (_) {}
      _index.remove(entry.trackId);
      await storage.delete(_box, entry.trackId);
      total -= entry.size;
      removed++;
    }
    return removed;
  }

  /// 按创建时间淘汰超过 [maxAge] 的缓存。返回清理条目数。
  Future<int> evictOlderThan(Duration maxAge) async {
    final cutoff = DateTime.now().subtract(maxAge);
    final expired = _index.values
        .where((e) => e.createdAt.isBefore(cutoff))
        .map((e) => e.trackId)
        .toList();
    for (final id in expired) {
      await remove(id);
    }
    return expired.length;
  }

  /// 缓存统计：条目数 / 总字节。
  Map<String, int> get stats => {
    'count': _index.length,
    'bytes': _index.values.fold<int>(0, (sum, e) => sum + e.size),
  };

  List<CacheEntry> get entries =>
      _index.values.toList()
        ..sort((a, b) => b.lastAccess.compareTo(a.lastAccess));

  Future<void> remove(String trackId) async {
    final entry = _index.remove(trackId);
    if (entry != null) {
      try {
        final file = File(entry.path);
        if (file.existsSync()) await file.delete();
      } catch (_) {}
    }
    await storage.delete(_box, trackId);
  }

  Future<int> clear() async {
    final count = _index.length;
    for (final entry in _index.values) {
      try {
        final file = File(entry.path);
        if (file.existsSync()) await file.delete();
      } catch (_) {}
    }
    _index.clear();
    await storage.clear(_box);
    return count;
  }

  void dispose() => _http.close();
}
