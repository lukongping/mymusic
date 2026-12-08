import 'package:flutter_test/flutter_test.dart';
import 'package:mymusic/services/source_repository.dart';

void main() {
  test('一条损坏记录不会导致其它音源丢失', () {
    final decoded = [
      {'id': 'lx:good1', 'name': '好音源1', 'kind': 'lx', 'content': 'x'},
      {'id': 123, 'name': '坏记录-id非字符串'}, // 损坏
      'not a map', // 损坏
      {'id': 'lx:good2', 'name': '好音源2', 'kind': 'lx', 'content': 'y'},
    ];
    final records = parseSourceRecords(decoded);
    expect(records.length, 2, reason: '应保留两条好记录，跳过损坏项');
    expect(records.map((r) => r.id), containsAll(['lx:good1', 'lx:good2']));
  });
}
