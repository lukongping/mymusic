import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 音源配置仓库：把用户导入的脚本 / YAML 持久化到应用数据目录。
/// 每条记录含 kind（mf/lx/yaml）、名称、源文本、启用状态。
class SourceRecord {
  final String id;
  final String name;
  final String kind; // 'mf' | 'lx' | 'yaml'
  final String content;
  bool enabled;

  SourceRecord({
    required this.id,
    required this.name,
    required this.kind,
    required this.content,
    this.enabled = true,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'content': content,
    'enabled': enabled,
  };

  factory SourceRecord.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String) {
      throw const FormatException('音源记录缺少合法 id');
    }
    return SourceRecord(
      id: id,
      name: json['name'] as String? ?? id,
      kind: json['kind'] as String? ?? 'mf',
      content: json['content'] as String? ?? '',
      enabled: json['enabled'] as bool? ?? true,
    );
  }
}

/// 逐条容错解析音源记录：跳过损坏项，保留其余。供持久化与测试共用。
List<SourceRecord> parseSourceRecords(List decoded) {
  final loaded = <SourceRecord>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    try {
      loaded.add(SourceRecord.fromJson(Map<String, dynamic>.from(item)));
    } catch (_) {
      // 跳过单条坏记录。
    }
  }
  return loaded;
}

class SourceRepository {
  static const String _fileName = 'sources.json';
  final List<SourceRecord> _records = [];
  String? _dir;

  List<SourceRecord> get records => List.unmodifiable(_records);

  Future<void> initialize() async {
    final dir = await getApplicationDocumentsDirectory();
    _dir = '${dir.path}${Platform.pathSeparator}mymusic_data';
    await Directory(_dir!).create(recursive: true);
    final file = File('$_dir${Platform.pathSeparator}$_fileName');
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        // 逐条解析：一条损坏记录不应导致之前/之后的所有音源丢失。
        _records
          ..clear()
          ..addAll(parseSourceRecords(decoded));
      }
    } catch (_) {
      // 整个文件损坏（非法 JSON）时忽略，避免启动崩溃；保留已有内存记录。
    }
  }

  Future<void> add(SourceRecord record) async {
    _records.removeWhere((r) => r.id == record.id);
    _records.add(record);
    await _save();
  }

  Future<void> remove(String id) async {
    _records.removeWhere((r) => r.id == id);
    await _save();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final record = _records.firstWhere(
      (r) => r.id == id,
      orElse: () => throw StateError('音源不存在: $id'),
    );
    record.enabled = enabled;
    await _save();
  }

  Future<void> _save() async {
    if (_dir == null) return;
    final file = File('$_dir${Platform.pathSeparator}$_fileName');
    await file.writeAsString(
      jsonEncode(_records.map((r) => r.toJson()).toList()),
    );
  }
}
