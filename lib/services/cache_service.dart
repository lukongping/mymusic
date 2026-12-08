import '../contracts/storage_plugin.dart';

/// 缓存服务：挂在 StoragePlugin 之上，统一缓存抽象。
/// 业务层不直接依赖具体存储后端。
class CacheService {
  final StoragePlugin storage;
  static const String _box = 'mymusic_cache';

  CacheService({required this.storage});

  Future<void> put(String key, Object value) => storage.put(_box, key, value);

  Future<T?> get<T>(String key) => storage.get<T>(_box, key);

  Future<void> delete(String key) => storage.delete(_box, key);

  Future<void> clear() => storage.clear(_box);

  /// 缓存条目数（歌词/元数据等以 KV 形式落盘）。
  int get count => storage.exportBox(_box).length;

  /// TTL 缓存：带过期时间。
  Future<void> putWithTtl(String key, Object value, Duration ttl) async {
    await storage.put(_box, key, {
      'value': value,
      'expiresAt': DateTime.now().add(ttl).toIso8601String(),
    });
  }

  Future<T?> getWithTtl<T>(String key) async {
    final envelope = await storage.get<Map>(_box, key);
    if (envelope == null) return null;
    final expiresAt = DateTime.tryParse(
      envelope['expiresAt']?.toString() ?? '',
    );
    if (expiresAt == null || DateTime.now().isAfter(expiresAt)) {
      await storage.delete(_box, key);
      return null;
    }
    return envelope['value'] as T?;
  }
}
