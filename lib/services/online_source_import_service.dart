import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../adapters/script/script_detector.dart';
import '../adapters/script/script_header.dart';

/// 在线链接导入结果：内容已下载并完成协议/元信息识别，尚未持久化。
class OnlineSourceImportResult {
  final String url;
  final String kind;
  final String name;
  final String content;
  final ScriptHeaderInfo header;
  final int bytes;

  const OnlineSourceImportResult({
    required this.url,
    required this.kind,
    required this.name,
    required this.content,
    required this.header,
    required this.bytes,
  });

  /// 稳定的本地 id：同一 URL 重复导入会替换旧记录，而不是产生两份副本。
  String sourceId() {
    final uri = Uri.parse(url);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final file = segments.isEmpty
        ? 'latest'
        : segments.last.replaceAll(RegExp(r'\.[^.]+$'), '');
    final host = uri.host.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return '$kind:$host-$file';
  }
}

/// 从 HTTP(S) 链接下载并识别音源脚本。
///
/// 采用真实网络请求，不内置任何脚本内容；下载失败、非 200、超大文件、
/// 非脚本文本都会明确报错，绝不把空内容写成"导入成功"。
class OnlineSourceImportService {
  /// 本项目不内置、不推荐、不提供任何音源地址。
  /// 只接受用户自行填写的 HTTP(S) 链接，内容由链接提供者负责。
  static const Duration timeout = Duration(seconds: 20);
  static const int maxBytes = 2 * 1024 * 1024;

  /// 与浏览器/桌面客户端一致的 UA：部分 CDN 对 dart 默认 UA 返回 403。
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) MyMusic/0.2.0';

  final http.Client _client;

  OnlineSourceImportService({http.Client? client}) : _client = client ?? http.Client();

  Future<OnlineSourceImportResult> fetch(String rawUrl) async {
    final url = rawUrl.trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('请输入完整的 http:// 或 https:// 链接');
    }
    final response = await _client
        .get(
          uri,
          headers: const {'User-Agent': _ua, 'Accept': '*/*'},
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw StateError('下载失败：HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.length > maxBytes) {
      throw StateError('脚本超过 2 MB，已拒绝导入');
    }
    final content = utf8.decode(
      response.bodyBytes,
      allowMalformed: true,
    );
    if (content.trim().isEmpty) {
      throw const FormatException('链接返回空内容，可能不是有效的音源脚本');
    }
    final header = ScriptHeaderInfo.parse(content);
    final kind = ScriptDetector.detect(content);
    final name = header.name.isNotEmpty
        ? header.name
        : uri.pathSegments.isEmpty
            ? uri.host
            : uri.pathSegments.last.replaceAll(RegExp(r'\.[^.]+$'), '');
    return OnlineSourceImportResult(
      url: url,
      kind: kind,
      name: name,
      content: content,
      header: header,
      bytes: response.bodyBytes.length,
    );
  }

  void dispose() => _client.close();
}
