import 'dart:async';

import '../core/track.dart';
import 'app_container.dart';

/// 单曲探测器：由 AppContainer 提供真实实现，测试可注入假实现。
abstract class PlayabilityProbe {
  Future<bool> canPlay(Track track);
}

/// 单曲可用性判定。
enum Playability {
  /// 已验证可取流（真实调用音源成功）。
  available,

  /// 无取流音源，或探测失败——明确不可用。
  unavailable,

  /// 还没探测（本地曲目直接视为 available）。
  unknown,
}

/// 曲目可用性探测服务。
///
/// 设计取舍：搜索结果一次可能几十首，逐首真取流会非常慢且打爆上游。
/// 因此采用：
///  - 本地曲目直接 available；
///  - 在线曲目并发探测（默认 4 并发），每首 4 秒超时；
///  - 结果按指纹缓存，同一曲在本次会话不再重复探测；
///  - 探测只判断"能否拿到播放地址"，不下载音频。
/// 用户在搜索页看到的是"可播放 / 待验证 / 不可播放"三组，可播放优先。
class PlayabilityService {
  static const Duration _probeTimeout = Duration(seconds: 4);
  static const int _concurrency = 4;

  final PlayabilityProbe _probe;
  final Map<String, Playability> _cache = {};
  final Set<String> _inFlight = {};

  PlayabilityService(PlayabilityProbe probe) : _probe = probe;

  /// 生产构造：直接用 AppContainer 的取流源列表。
  factory PlayabilityService.fromContainer(AppContainer container) =>
      PlayabilityService(_ContainerProbe(container));

  Playability of(Track track) {
    if (track.origin == TrackOrigin.local) return Playability.available;
    return _cache[track.fingerprint] ?? Playability.unknown;
  }

  bool get hasCached => _cache.isNotEmpty;

  void invalidate() => _cache.clear();

  /// 批量探测；[onUpdate] 每完成一首就回调，UI 可渐进刷新。
  Future<void> probeAll(
    List<Track> tracks, {
    void Function(Track track, Playability result)? onUpdate,
    bool Function()? shouldCancel,
  }) async {
    final pending = <Track>[];
    for (final track in tracks) {
      if (track.origin == TrackOrigin.local) continue;
      final key = track.fingerprint;
      if (_cache.containsKey(key)) {
        onUpdate?.call(track, _cache[key]!);
        continue;
      }
      if (_inFlight.contains(key)) continue;
      pending.add(track);
    }
    if (pending.isEmpty) return;

    var index = 0;
    final workers = List.generate(
      pending.length < _concurrency ? pending.length : _concurrency,
      (_) async {
        while (index < pending.length) {
          if (shouldCancel?.call() ?? false) return;
          final track = pending[index++];
          final key = track.fingerprint;
          if (_inFlight.contains(key) || _cache.containsKey(key)) continue;
          _inFlight.add(key);
          final result = await _probeOne(track);
          _inFlight.remove(key);
          if (shouldCancel?.call() ?? false) return;
          _cache[key] = result;
          onUpdate?.call(track, result);
        }
      },
    );
    await Future.wait(workers);
  }

  Future<Playability> _probeOne(Track track) async {
    try {
      final ok = await _probe.canPlay(track).timeout(_probeTimeout);
      return ok ? Playability.available : Playability.unavailable;
    } catch (_) {
      return Playability.unavailable;
    }
  }
}

class _ContainerProbe implements PlayabilityProbe {
  final AppContainer _container;

  _ContainerProbe(this._container);

  @override
  Future<bool> canPlay(Track track) async {
    final sources = _container.pluginHost.rankedSources(capability: 'playUrl');
    for (final entry in sources) {
      try {
        final result = await entry.source.getPlayUrl(track);
        if (result != null && result.url.isNotEmpty) return true;
      } catch (_) {
        // 换下一个音源继续试。
      }
    }
    return false;
  }
}
