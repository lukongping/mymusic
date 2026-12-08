import '../contracts/errors.dart';
import '../contracts/music_source.dart';

/// 插件注册项：包装实例 + 健康分 + 启停状态。
class PluginEntry {
  final MusicSource source;
  bool enabled;
  int priority;
  int _consecutiveFailures = 0;
  int _successCount = 0;
  int _failureCount = 0;
  DateTime? _cooldownUntil;

  PluginEntry({required this.source, this.enabled = true, this.priority = 0});

  String get id => source.meta.id;

  /// 健康分 0..100，供排序与失效切换使用。
  double get healthScore {
    final total = _successCount + _failureCount;
    if (total == 0) return 80.0;
    final rate = _successCount / total;
    var score = rate * 100;
    score -= _consecutiveFailures * 10;
    if (_cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!)) {
      score -= 40;
    }
    return score.clamp(0.0, 100.0);
  }

  bool get isInCooldown =>
      _cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!);

  void recordSuccess() {
    _successCount++;
    _consecutiveFailures = 0;
    _cooldownUntil = null;
  }

  void recordFailure() {
    _failureCount++;
    _consecutiveFailures++;
    if (_consecutiveFailures >= 3) {
      _cooldownUntil = DateTime.now().add(const Duration(minutes: 2));
    }
  }

  void resetHealth() {
    _consecutiveFailures = 0;
    _successCount = 0;
    _failureCount = 0;
    _cooldownUntil = null;
  }
}

/// 插件管理器：负责加载、启用/禁用、版本校验、冲突检测、生命周期。
/// 严格遵循单一活跃实例：切换前先 dispose 旧实例。
class PluginManager {
  final Map<String, PluginEntry> _entries = {};

  Iterable<PluginEntry> get all => _entries.values;

  Iterable<PluginEntry> get enabled => _entries.values.where((e) => e.enabled);

  /// 注册并初始化一个音源插件。返回注册项，失败抛 AppError。
  Future<PluginEntry> register(
    MusicSource source, {
    bool enabled = true,
    int priority = 0,
  }) async {
    final meta = source.meta;

    // 版本校验
    if (!ProtocolCompatibility.isCompatible(meta.protocolVersion)) {
      throw AppError(
        AppErrorCode.protocolIncompatible,
        '插件 ${meta.id} 协议版本 ${meta.protocolVersion} 不兼容 '
        '宿主 ${ProtocolCompatibility.hostProtocolVersion}',
        sourceId: meta.id,
      );
    }

    // 冲突检测：同 id 已存在则拒绝
    if (_entries.containsKey(meta.id)) {
      throw AppError(
        AppErrorCode.pluginNotFound,
        '插件 id 冲突：${meta.id} 已注册',
        sourceId: meta.id,
      );
    }

    // 生命周期校验 + 初始化
    final validationError = source.validate();
    if (validationError != null) {
      throw AppError(
        AppErrorCode.normalizeError,
        '插件 ${meta.id} 校验失败：$validationError',
        sourceId: meta.id,
      );
    }
    await source.initialize();

    final entry = PluginEntry(
      source: source,
      enabled: enabled,
      priority: priority,
    );
    _entries[meta.id] = entry;
    return entry;
  }

  /// 禁用插件（不 dispose，保留实例便于快速启用）。
  void disable(String id) {
    final entry = _entries[id];
    if (entry != null) entry.enabled = false;
  }

  void enable(String id) {
    final entry = _entries[id];
    if (entry != null) entry.enabled = true;
  }

  /// 卸载插件：dispose 后移除，释放资源。
  Future<void> unregister(String id) async {
    final entry = _entries.remove(id);
    await entry?.source.dispose();
  }

  /// 替换插件（如升级）：先 dispose 旧的，再注册新的，杜绝双实例。
  Future<PluginEntry> replace(
    String id,
    MusicSource newSource, {
    bool enabled = true,
    int priority = 0,
  }) async {
    await unregister(id);
    return register(newSource, enabled: enabled, priority: priority);
  }

  PluginEntry? get(String id) => _entries[id];

  /// 按优先级 + 健康分排序的启用插件列表（供失效切换使用）。
  List<PluginEntry> rankedSources({String? capability}) {
    final list = enabled.where((e) {
      if (capability == null) return true;
      return e.source.meta.supports(capability);
    }).toList();
    list.sort((a, b) {
      final p = b.priority.compareTo(a.priority);
      if (p != 0) return p;
      return b.healthScore.compareTo(a.healthScore);
    });
    return list;
  }

  Future<void> disposeAll() async {
    for (final entry in _entries.values) {
      await entry.source.dispose();
    }
    _entries.clear();
  }
}
