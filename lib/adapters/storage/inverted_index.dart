/// 纯 Dart 倒排索引：替代 SQLite FTS5，天然支持多条件筛选与分页。
/// 索引粒度为分词后的 token -> TrackId 集合。
class InvertedIndex {
  final Map<String, Set<String>> _index = {};
  final Map<String, Map<String, dynamic>> _documents = {};

  void add(String id, Map<String, dynamic> fields) {
    _documents[id] = fields;
    final tokens = <String>{};
    for (final value in fields.values) {
      if (value == null) continue;
      tokens.addAll(_tokenize(value.toString()));
    }
    for (final token in tokens) {
      _index.putIfAbsent(token, () => {}).add(id);
    }
  }

  void remove(String id) {
    final doc = _documents.remove(id);
    if (doc == null) return;
    final tokens = <String>{};
    for (final value in doc.values) {
      if (value == null) continue;
      tokens.addAll(_tokenize(value.toString()));
    }
    for (final token in tokens) {
      _index[token]?.remove(id);
      if (_index[token]?.isEmpty ?? false) _index.remove(token);
    }
  }

  void clear() {
    _index.clear();
    _documents.clear();
  }

  /// 多关键词 AND 搜索：所有词都必须命中。
  /// [fieldFilters] 精确字段筛选（如 artist == '周杰伦'）。
  List<String> search(
    String keyword, {
    Map<String, String> fieldFilters = const {},
    int offset = 0,
    int limit = 50,
  }) {
    final tokens = _tokenize(keyword);
    Set<String>? result;
    for (final token in tokens) {
      final hits = _index[token] ?? const <String>{};
      result = result == null
          ? Set<String>.from(hits)
          : result.intersection(hits);
      if (result.isEmpty) return const [];
    }
    result ??= _documents.keys.toSet();

    if (fieldFilters.isNotEmpty) {
      result = result.where((id) {
        final doc = _documents[id]!;
        return fieldFilters.entries.every(
          (e) => doc[e.key]?.toString().toLowerCase() == e.value.toLowerCase(),
        );
      }).toSet();
    }

    final sorted = result.toList()..sort();
    final end = (offset + limit).clamp(0, sorted.length);
    if (offset >= end) return const [];
    return sorted.sublist(offset, end);
  }

  Map<String, dynamic>? document(String id) => _documents[id];

  int get length => _documents.length;

  Iterable<String> get keys => _documents.keys;

  /// 中文按单字切分 + 英文按词切分，兼顾中文曲名检索。
  static List<String> _tokenize(String text) {
    final lower = text.toLowerCase();
    final tokens = <String>[];
    // 英文/数字词组
    for (final m in RegExp(r'[a-z0-9]+').allMatches(lower)) {
      tokens.add(m.group(0)!);
    }
    // 中文单字
    for (final m in RegExp(r'[\u4e00-\u9fa5]').allMatches(lower)) {
      tokens.add(m.group(0)!);
    }
    // 中文二字组合（提升短语命中率）
    final cjk = RegExp(r'[\u4e00-\u9fa5]+').allMatches(lower);
    for (final m in cjk) {
      final s = m.group(0)!;
      for (var i = 0; i + 1 < s.length; i++) {
        tokens.add(s.substring(i, i + 2));
      }
    }
    return tokens.toSet().toList();
  }
}
