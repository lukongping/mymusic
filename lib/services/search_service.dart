import '../contracts/music_source.dart';
import '../core/track.dart';
import '../domain/search_aggregation.dart';

/// 搜索服务：能力层对外门面。
/// 统一做去重、优先级排序、失败降级；支持取消旧请求。
class SearchService {
  final SearchAggregation aggregation;

  SearchService({required this.aggregation});

  Future<AggregatedResult?> search(
    String keyword, {
    int page = 1,
    SearchType type = SearchType.song,
  }) {
    return aggregation.search(
      SearchQuery(keyword: keyword, page: page, type: type),
    );
  }

  /// 加载更多（翻页）：合并到已有结果并再次去重。
  Future<List<Track>> loadMore(
    List<Track> existing,
    String keyword,
    int page,
  ) async {
    final result = await search(keyword, page: page);
    if (result == null) return existing;
    return aggregation.deduplicate([...existing, ...result.tracks]);
  }

  void cancel() => aggregation.cancelAll();
}
