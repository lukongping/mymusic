/// 轻量 JSONPath 子集解析器。
/// 支持：$.a.b、$.a[*].b、$.a[0].b、$.data.songs[*] 等常见路径。
/// 不支持过滤表达式、递归下降等高级语法——刻意保持简单可控。
class JsonPath {
  final String path;

  const JsonPath(this.path);

  List<dynamic> readAll(Object? root) {
    final segments = _tokenize(path);
    var current = <Object?>[root];
    for (final seg in segments) {
      final next = <Object?>[];
      for (final node in current) {
        switch (seg) {
          case WildcardSegment():
            if (node is List) next.addAll(node);
            break;
          case IndexSegment(:final index):
            if (node is List && index < node.length) next.add(node[index]);
            break;
          case KeySegment(:final key):
            if (node is Map && node.containsKey(key)) next.add(node[key]);
            break;
        }
      }
      current = next;
    }
    return current.where((e) => e != null).toList();
  }

  Object? readFirst(Object? root) {
    final all = readAll(root);
    return all.isEmpty ? null : all.first;
  }

  List<_Segment> _tokenize(String p) {
    final result = <_Segment>[];
    var s = p.trim();
    if (s.startsWith('\$')) s = s.substring(1);
    if (s.startsWith('.')) s = s.substring(1);
    final pattern = RegExp(r'([^.\[\]]+)|\[([^\]]+)\]');
    for (final m in pattern.allMatches(s)) {
      final key = m.group(1);
      final bracket = m.group(2);
      if (key != null && key.isNotEmpty) {
        result.add(KeySegment(key));
      } else if (bracket != null) {
        if (bracket == '*') {
          result.add(const WildcardSegment());
        } else {
          final idx = int.tryParse(bracket);
          if (idx != null) result.add(IndexSegment(idx));
        }
      }
    }
    return result;
  }
}

sealed class _Segment {
  const _Segment();
}

class KeySegment extends _Segment {
  final String key;
  const KeySegment(this.key);
}

class IndexSegment extends _Segment {
  final int index;
  const IndexSegment(this.index);
}

class WildcardSegment extends _Segment {
  const WildcardSegment();
}
