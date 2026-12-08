import 'package:hive_ce_flutter/hive_flutter.dart';

import '../../contracts/errors.dart';
import '../../contracts/storage_plugin.dart';

/// 基于 hive_ce 的纯 Dart 存储适配器。
/// 业务层只认 StoragePlugin 接口，切换后端时靠 exportBox/importBox 迁移。
class HiveStorage extends StoragePlugin {
  static const int currentSchemaVersion = 1;

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'storage.hive',
    name: 'Hive Storage',
    version: '1.0.0',
    capabilities: {'storage'},
  );

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  String? validate() => null;

  static bool _hiveInitialized = false;

  @override
  Future<void> onInitialize() async {
    // Hive 必须先设置存储路径，否则 openBox 抛异常导致启动白屏。
    if (!_hiveInitialized) {
      await Hive.initFlutter('mymusic_data');
      _hiveInitialized = true;
    }
    if (!Hive.isBoxOpen('mymusic_meta')) {
      await Hive.openBox('mymusic_meta');
    }
  }

  @override
  Future<void> onDispose() async {
    await Hive.close();
  }

  Box _box(String name) {
    if (Hive.isBoxOpen(name)) return Hive.box(name);
    throw AppError(AppErrorCode.storageError, '存储盒未打开: $name');
  }

  @override
  Future<void> put(String box, String key, Object value) async {
    try {
      await _box(box).put(key, value);
    } catch (e) {
      throw AppError(AppErrorCode.storageError, '写入失败: $e');
    }
  }

  @override
  Future<T?> get<T>(String box, String key) async {
    try {
      return _box(box).get(key) as T?;
    } catch (e) {
      throw AppError(AppErrorCode.storageError, '读取失败: $e');
    }
  }

  @override
  Future<List<T>> getAll<T>(String box) async {
    try {
      return _box(box).values.whereType<T>().toList();
    } catch (e) {
      throw AppError(AppErrorCode.storageError, '读取全部失败: $e');
    }
  }

  @override
  Future<void> delete(String box, String key) async {
    await _box(box).delete(key);
  }

  @override
  Future<void> clear(String box) async {
    await _box(box).clear();
  }

  /// 打开额外的 box（如 tracks / playlists），供应用启动时调用。
  @override
  Future<void> openBox(String name) async {
    if (!Hive.isBoxOpen(name)) await Hive.openBox(name);
  }

  @override
  Map<String, dynamic> exportBox(String box) {
    final source = _box(box);
    return {for (final key in source.keys) key.toString(): source.get(key)};
  }

  @override
  Future<void> importBox(String box, Map<String, dynamic> data) async {
    final target = _box(box);
    for (final entry in data.entries) {
      await target.put(entry.key, entry.value);
    }
  }
}
