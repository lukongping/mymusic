import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/contracts/storage_plugin.dart';
import 'package:mymusic/core/track.dart';
import 'package:mymusic/services/playlist_service.dart';

/// 内存 StoragePlugin：忠实模拟 Hive 的 KV 语义（含 List<Map> 往返）。
class MemoryStorage extends StoragePlugin {
  final Map<String, Map<String, Object>> boxes = {};

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'memory',
    name: 'Memory',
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
      (boxes[box]?.values.whereType<T>().toList() ?? <T>[]);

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
  TestWidgetsFlutterBinding.ensureInitialized();

  test('歌单创建后立即出现在 all 列表', () async {
    final storage = MemoryStorage();
    final service = PlaylistService(storage: storage);
    await service.initialize();
    final pl = await service.create('我的歌单');
    expect(service.all.length, 1);
    expect(service.all.first.name, '我的歌单');
    expect(service.get(pl.id), isNotNull);
  });

  test('歌单创建后重启（重建 service）仍持久化', () async {
    final storage = MemoryStorage();
    final first = PlaylistService(storage: storage);
    await first.initialize();
    await first.create('持久歌单');

    final second = PlaylistService(storage: storage);
    await second.initialize();
    expect(second.all.length, 1);
    expect(second.all.first.name, '持久歌单');
  });

  test('歌单加曲目后重启，曲目与歌单都保留', () async {
    final storage = MemoryStorage();
    final first = PlaylistService(storage: storage);
    await first.initialize();
    final pl = await first.create('带曲歌单');
    final track = Track.online(sourceId: 'test', rawId: 't1', title: '歌曲一');
    await first.addTrack(pl.id, track);

    final second = PlaylistService(storage: storage);
    await second.initialize();
    expect(second.all.length, 1);
    expect(second.tracksOf(second.all.first.id).length, 1);
    expect(second.tracksOf(second.all.first.id).first.title, '歌曲一');
  });

  group('Wave2 歌单增强', () {
    test('红心 toggle 可加可取消', () async {
      final storage = MemoryStorage();
      final svc = PlaylistService(storage: storage);
      await svc.initialize();
      final track = Track.online(sourceId: 'test', rawId: 'f1', title: '喜欢曲');

      expect(svc.isFavorite(track.id), false);
      expect(await svc.toggleFavorite(track), true);
      expect(svc.isFavorite(track.id), true);
      expect(await svc.toggleFavorite(track), false);
      expect(svc.isFavorite(track.id), false);
    });

    test('歌单曲目拖拽重排', () async {
      final storage = MemoryStorage();
      final svc = PlaylistService(storage: storage);
      await svc.initialize();
      final pl = await svc.create('排序测试');
      final tracks = [
        Track.online(sourceId: 't', rawId: 'a', title: 'A'),
        Track.online(sourceId: 't', rawId: 'b', title: 'B'),
        Track.online(sourceId: 't', rawId: 'c', title: 'C'),
      ];
      await svc.setTracks(pl.id, tracks);
      await svc.reorderTracks(pl.id, 0, 2); // A 移到末尾
      expect(
        svc.tracksOf(pl.id).map((t) => t.title).toList(),
        ['B', 'C', 'A'],
      );
    });

    test('导出后导入可还原歌单与曲目', () async {
      final storage = MemoryStorage();
      final svc = PlaylistService(storage: storage);
      await svc.initialize();
      final pl = await svc.create('备份歌单');
      await svc.addTrack(
        pl.id,
        Track.online(sourceId: 't', rawId: 'x', title: '备份曲'),
      );
      final data = svc.exportAll();

      final restored = PlaylistService(storage: MemoryStorage());
      await restored.initialize();
      final count = await restored.importAll(data);
      expect(count, 1);
      expect(restored.all.first.name, '备份歌单');
      expect(restored.tracksOf(restored.all.first.id).first.title, '备份曲');
    });

    test('导入损坏的单条不影响其它歌单', () async {
      final storage = MemoryStorage();
      final svc = PlaylistService(storage: storage);
      await svc.initialize();
      final data = {
        'playlists': [
          {'playlist': {'bad': true}},
          {
            'playlist': {
              'id': 'ok',
              'name': '正常',
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
              'trackIds': [],
            },
            'tracks': [],
          },
        ],
      };
      final count = await svc.importAll(data);
      expect(count, 1);
      expect(svc.all.first.name, '正常');
    });
  });
}
