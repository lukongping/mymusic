import '../contracts/music_source.dart';
import '../contracts/network_plugin.dart';
import '../domain/event_bus.dart';
import '../domain/plugin_manager.dart';

/// 插件宿主服务：统一管理音源的加载/启停/替换，隔离脚本沙箱。
class PluginHostService {
  final PluginManager manager;
  final NetworkPlugin network;
  final EventBus eventBus;

  PluginHostService({
    required this.manager,
    required this.network,
    required this.eventBus,
  });

  Future<PluginEntry> register(MusicSource source, {int priority = 0}) {
    return manager.register(source, priority: priority);
  }

  void enable(String id) => manager.enable(id);
  void disable(String id) => manager.disable(id);
  Future<void> unregister(String id) => manager.unregister(id);

  Future<PluginEntry> replace(
    String id,
    MusicSource source, {
    int priority = 0,
  }) {
    return manager.replace(id, source, priority: priority);
  }

  Iterable<PluginEntry> get plugins => manager.all;

  /// 用户可配置的优先级排序（供 SearchService 使用）。
  List<PluginEntry> rankedSources({String? capability}) =>
      manager.rankedSources(capability: capability);

  Future<void> dispose() => manager.disposeAll();
}
