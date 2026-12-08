import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/contracts/storage_plugin.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/services/preferences_service.dart';

class MemoryStorage extends StoragePlugin {
  final Map<String, Map<String, Object>> boxes = {};

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'memory-prefs',
    name: 'MemoryPrefs',
    version: '1',
    capabilities: {'storage'},
  );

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
  test('首次添加搜索历史不会因不可变空列表失败', () async {
    final prefs = PreferencesService(storage: MemoryStorage());
    await prefs.initialize();

    await expectLater(prefs.addSearchHistory('周杰伦'), completes);
    expect(await prefs.searchHistory(), ['周杰伦']);
  });

  test('音质偏好默认高音质且能持久化', () async {
    final storage = MemoryStorage();
    final prefs = PreferencesService(storage: storage);
    await prefs.initialize();
    expect(await prefs.preferredQuality(), TrackQuality.high);

    await prefs.setPreferredQuality(TrackQuality.lossless);
    final reopened = PreferencesService(storage: storage);
    expect(await reopened.preferredQuality(), TrackQuality.lossless);
  });

  test('重复关键词被置顶且不重复', () async {
    final prefs = PreferencesService(storage: MemoryStorage());
    await prefs.initialize();

    await prefs.addSearchHistory('晴天');
    await prefs.addSearchHistory('浮夸');
    await prefs.addSearchHistory('晴天');

    expect(await prefs.searchHistory(), ['晴天', '浮夸']);
  });
}
