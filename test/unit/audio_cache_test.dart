import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mymusic/contracts/storage_plugin.dart';
import 'package:mymusic/services/audio_cache_service.dart';

class MemoryStorage extends StoragePlugin {
  final Map<String, Map<String, Object>> boxes = {};
  @override
  PluginMeta get meta => const PluginMeta(
    id: 'memory', name: 'Memory', version: '1', capabilities: {'storage'});
  @override
  int get schemaVersion => 1;
  @override
  String? validate() => null;
  @override
  Future<void> onInitialize() async {}
  @override
  Future<void> onDispose() async {}
  @override
  Future<void> openBox(String box) async => boxes.putIfAbsent(box, () => {});
  @override
  Future<void> put(String box, String key, Object value) async =>
      boxes.putIfAbsent(box, () => {})[key] = value;
  @override
  Future<T?> get<T>(String box, String key) async => boxes[box]?[key] as T?;
  @override
  Future<List<T>> getAll<T>(String box) async =>
      boxes[box]?.values.whereType<T>().toList() ?? <T>[];
  @override
  Future<void> delete(String box, String key) async => boxes[box]?.remove(key);
  @override
  Future<void> clear(String box) async => boxes[box]?.clear();
  @override
  Map<String, dynamic> exportBox(String box) =>
      Map<String, dynamic>.from(boxes[box] ?? {});
  @override
  Future<void> importBox(String box, Map<String, dynamic> data) async =>
      boxes[box] = Map<String, Object>.from(data);
}

void main() {
  test('含冒号的 track.id 也能缓存并命中（Windows 文件名安全）', () async {
    final tmp = await Directory.systemTemp.createTemp('mm_cache_test_');
    final audio = Uint8List.fromList(List<int>.filled(20480, 0x41));
    final client = MockClient((_) async => http.Response.bytes(audio, 200));
    final cache = AudioCacheService(
      storage: MemoryStorage(),
      httpClient: client,
      cacheDir: tmp,
    );
    await cache.initialize();

    // track.id 含冒号（真实形态 wy:1416840490）
    final path = await cache.cacheUrl('wy:1416840490', 'https://x.test/a.mp3');
    expect(path, isNotNull, reason: '含冒号的 id 不应导致缓存失败');
    expect(File(path!).existsSync(), isTrue);
    expect(cache.isCached('wy:1416840490'), isTrue, reason: '缓存后应能命中');
    expect(cache.cachedPath('wy:1416840490'), path);

    cache.dispose();
    await tmp.delete(recursive: true);
  });

  test('按时间淘汰清理过期缓存（Wave2）', () async {
    final tmp = await Directory.systemTemp.createTemp('mm_cache_evict_');
    final audio = Uint8List.fromList(List<int>.filled(1024, 0x41));
    final client = MockClient((_) async => http.Response.bytes(audio, 200));
    final cache = AudioCacheService(
      storage: MemoryStorage(),
      httpClient: client,
      cacheDir: tmp,
    );
    await cache.initialize();
    await cache.cacheUrl('t:1', 'https://x.test/a.mp3');
    expect(cache.stats['count'], 1);

    // maxAge=0 意味着 cutoff=now，所有刚创建的条目都算过期。
    final removed = await cache.evictOlderThan(Duration.zero);
    expect(removed, 1);
    expect(cache.stats['count'], 0);
    expect(cache.isCached('t:1'), isFalse);

    cache.dispose();
    await tmp.delete(recursive: true);
  });
}
