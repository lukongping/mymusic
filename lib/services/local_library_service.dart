import 'dart:convert';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';

import '../contracts/errors.dart';
import '../core/track.dart';
import '../adapters/storage/inverted_index.dart';

/// 扫描进度回调。
class ScanProgress {
  final int scanned;
  final int total;
  final String currentPath;

  const ScanProgress({
    required this.scanned,
    required this.total,
    required this.currentPath,
  });
}

/// 本地曲库服务：扫描目录 -> 读元数据 -> 建倒排索引 -> 增量重扫。
/// 这是 P1 的质量重心：导入、分类、搜索、去重必须稳定可靠。
class LocalLibraryService {
  final InvertedIndex _index = InvertedIndex();
  final Map<String, Track> _tracks = {};
  final Map<String, DateTime> _fileModified = {};
  final Map<String, String> _localLyrics = {};
  final List<String> _roots = [];

  List<String> get roots => List.unmodifiable(_roots);

  /// 已读取的同名歌词原文（key 为 track.id），供歌词视图优先展示。
  Map<String, String> get localLyrics => Map.unmodifiable(_localLyrics);
  int get trackCount => _tracks.length;
  Iterable<Track> get allTracks => _tracks.values;

  void addRoot(String path) {
    if (!_roots.contains(path)) _roots.add(path);
  }

  void removeRoot(String path) => _roots.remove(path);

  /// 扫描单个目录，返回新增/更新/跳过的统计。
  /// [incremental]=true 时跳过未变更文件（按修改时间）。
  Future<ScanResult> scanDirectory(
    String rootPath, {
    bool incremental = true,
    void Function(ScanProgress)? onProgress,
  }) async {
    final root = Directory(rootPath);
    if (!await root.exists()) {
      throw AppError(AppErrorCode.storageError, '目录不存在: $rootPath');
    }

    final files = <File>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File && _isAudioFile(entity.path)) files.add(entity);
    }

    var added = 0;
    var updated = 0;
    var skipped = 0;
    var failed = 0;

    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      onProgress?.call(
        ScanProgress(
          scanned: i + 1,
          total: files.length,
          currentPath: file.path,
        ),
      );

      final modified = await file.lastModified();
      final stat = await file.stat();
      final id = _fileId(file.path, stat.size);

      if (incremental &&
          _fileModified[file.path] == modified &&
          _tracks.containsKey(id)) {
        skipped++;
        continue;
      }

      try {
        final track = _readTrack(file, id);
        if (track == null) {
          failed++;
          continue;
        }
        final existed = _tracks.containsKey(id);
        _tracks[id] = track;
        _fileModified[file.path] = modified;
        _loadLocalLyric(file, track.id);
        _index.add(id, {
          'title': track.title,
          'artist': track.artist,
          'album': track.album ?? '',
          'genre': track.genre ?? '',
          'year': track.year?.toString() ?? '',
        });
        if (existed) {
          updated++;
        } else {
          added++;
        }
      } catch (_) {
        failed++;
      }
    }

    return ScanResult(
      added: added,
      updated: updated,
      skipped: skipped,
      failed: failed,
      total: files.length,
    );
  }

  /// 读取与音频同目录、同名的 .lrc / .qrc 歌词文件。优先 .lrc。
  void _loadLocalLyric(File file, String trackId) {
    final dot = file.path.lastIndexOf('.');
    final base = dot > 0 ? file.path.substring(0, dot) : file.path;
    for (final ext in const ['.lrc', '.qrc']) {
      final lyricFile = File('$base$ext');
      if (!lyricFile.existsSync()) continue;
      try {
        final content = lyricFile.readAsStringSync();
        if (content.trim().isNotEmpty) {
          _localLyrics[trackId] = content;
          return;
        }
      } catch (_) {
        // 歌词文件编码异常时忽略，交给在线歌词兜底。
      }
    }
  }

  Track? _readTrack(File file, String id) {
    final metadata = readMetadata(file, getImage: false);
    final title = metadata.title?.trim().isNotEmpty == true
        ? metadata.title!
        : _fileNameWithoutExt(file.path);
    final artist = metadata.artist?.trim() ?? '';
    final duration = metadata.duration ?? Duration.zero;
    final year = metadata.year?.year;
    final genre = metadata.genres.isNotEmpty ? metadata.genres.first : null;

    return Track.local(
      id: id,
      title: title,
      path: file.path,
      artist: artist,
      album: metadata.album,
      duration: duration,
      year: year,
      genre: genre,
    );
  }

  /// 搜索本地曲库：多关键词 + 字段筛选 + 分页。
  List<Track> search(
    String keyword, {
    Map<String, String> filters = const {},
    int offset = 0,
    int limit = 50,
  }) {
    if (keyword.trim().isEmpty && filters.isEmpty) {
      final ids = _index.keys.toList()..sort();
      final end = (offset + limit).clamp(0, ids.length);
      if (offset >= end) return const [];
      return ids.sublist(offset, end).map((id) => _tracks[id]!).toList();
    }
    return _index
        .search(keyword, fieldFilters: filters, offset: offset, limit: limit)
        .where((id) => _tracks.containsKey(id))
        .map((id) => _tracks[id]!)
        .toList();
  }

  /// 按艺人/专辑/流派分类浏览。
  Map<String, List<Track>> groupBy(String field) {
    final result = <String, List<Track>>{};
    for (final track in _tracks.values) {
      final key = switch (field) {
        'artist' => track.artist.isEmpty ? '未知艺人' : track.artist,
        'album' => track.album ?? '未知专辑',
        'genre' => track.genre ?? '未知流派',
        'year' => track.year?.toString() ?? '未知年份',
        _ => '其他',
      };
      result.putIfAbsent(key, () => []).add(track);
    }
    return result;
  }

  /// 去重检测：按 fingerprint（标题+艺人+时长）分组。
  Map<String, List<Track>> findDuplicates() {
    final groups = <String, List<Track>>{};
    for (final track in _tracks.values) {
      groups.putIfAbsent(track.fingerprint, () => []).add(track);
    }
    return {
      for (final entry in groups.entries)
        if (entry.value.length > 1) entry.key: entry.value,
    };
  }

  void removeTrack(String id) {
    _tracks.remove(id);
    _index.remove(id);
    _localLyrics.remove(id);
  }

  void clear() {
    _tracks.clear();
    _index.clear();
    _fileModified.clear();
    _localLyrics.clear();
  }

  /// 稳定文件 ID：Dart 的 String.hashCode 按 isolate 随机加盐，跨进程不同，
  /// 重启后重新扫描会算出新 id 导致曲库重复。改用 md5(path:size) 保证跨进程一致。
  String _fileId(String path, int size) => stableFileId(path, size);

  /// 稳定文件 ID：Dart 的 String.hashCode 按 isolate 随机加盐，跨进程不同，
  /// 重启后重新扫描会算出新 id 导致曲库重复。改用 md5(path:size) 保证跨进程一致。
  static String stableFileId(String path, int size) {
    final digest = md5.convert(utf8.encode('$path:$size')).toString();
    return 'local:${digest.substring(0, 16)}';
  }

  String _fileNameWithoutExt(String path) {
    final name = path.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static bool _isAudioFile(String path) {
    const exts = {
      '.mp3',
      '.flac',
      '.mp4',
      '.m4a',
      '.ape',
      '.ogg',
      '.opus',
      '.wav',
      '.webm',
      '.mkv',
      '.aif',
      '.aiff',
      '.aifc',
      '.mov',
    };
    final lower = path.toLowerCase();
    return exts.any(lower.endsWith);
  }

  /// 持久化：导出所有 Track 为 JSON（由调用方写入 StoragePlugin）。
  List<Map<String, dynamic>> exportTracks() =>
      _tracks.values.map((t) => t.toJson()).toList();

  /// 导出本地歌词原文（trackId -> 原文），供跨会话恢复。
  Map<String, String> exportLyrics() => Map<String, String>.from(_localLyrics);

  /// 恢复本地歌词原文。
  void importLyrics(Map<String, String> lyrics) => _localLyrics.addAll(lyrics);

  /// 恢复：从 JSON 重建索引。
  void importTracks(List<Map<String, dynamic>> jsonList) {
    for (final json in jsonList) {
      final track = Track.fromJson(json);
      _tracks[track.id] = track;
      _index.add(track.id, {
        'title': track.title,
        'artist': track.artist,
        'album': track.album ?? '',
        'genre': track.genre ?? '',
        'year': track.year?.toString() ?? '',
      });
    }
  }
}

class ScanResult {
  final int added;
  final int updated;
  final int skipped;
  final int failed;
  final int total;

  const ScanResult({
    required this.added,
    required this.updated,
    required this.skipped,
    required this.failed,
    required this.total,
  });

  @override
  String toString() =>
      'ScanResult(total=$total, added=$added, updated=$updated, '
      'skipped=$skipped, failed=$failed)';
}
