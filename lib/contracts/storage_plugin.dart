import 'plugin_lifecycle.dart';
export 'plugin_lifecycle.dart';

/// 存储插件接口：业务层只依赖此接口，不直接依赖 hive_ce 或 sqflite。
/// 数据结构版本由 schemaVersion 标识，切换后端时靠 MigrationTool 迁移。
abstract class StoragePlugin extends PluginLifecycle {
  @override
  PluginMeta get meta;

  int get schemaVersion;

  /// 打开/确保一个存储盒可用（不同后端语义不同）。
  Future<void> openBox(String box);

  Future<void> put(String box, String key, Object value);
  Future<T?> get<T>(String box, String key);
  Future<List<T>> getAll<T>(String box);
  Future<void> delete(String box, String key);
  Future<void> clear(String box);

  /// 导出指定 box 为可序列化 JSON（用于备份/迁移）。
  Map<String, dynamic> exportBox(String box);

  /// 从 JSON 恢复 box（用于迁移/回滚）。
  Future<void> importBox(String box, Map<String, dynamic> data);
}
