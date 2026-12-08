import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../contracts/errors.dart';
import '../../contracts/network_plugin.dart';

/// 基于 dart:http 的网络适配器。所有外部请求经此，执行域名白名单与超时。
/// 支持全局 HTTP 代理（dart:io HttpClient.findProxy）。
/// SOCKS 代理 dart:io 原生不支持，由播放引擎（mpv/FFmpeg）层承担；
/// 搜索层保持直连并在设置页明确标注该限制。
/// 把底层 HttpClient 与包装它的 http.Client 绑成一对，避免两者不一致。
class _ClientPair {
  final HttpClient? io;
  final http.Client client;
  _ClientPair(this.io, this.client);

  static _ClientPair create(http.Client? injected) {
    if (injected != null) return _ClientPair(null, injected);
    final io = HttpClient();
    return _ClientPair(io, IOClient(io));
  }
}

class HttpNetwork extends NetworkPlugin {
  final _ClientPair _pair;
  http.Client get _client => _pair.client;
  HttpClient? get _ioClient => _pair.io;
  String _proxyUrl = '';

  HttpNetwork({http.Client? client}) : _pair = _ClientPair.create(client);

  /// 设置全局代理。仅 http(s) 代理对 dart:http 搜索层生效；
  /// socks5 需播放引擎层处理，此处返回 false 提示未生效。
  bool setProxy(String url) {
    _proxyUrl = url.trim();
    final io = _ioClient;
    if (io == null) return false; // 注入的测试 client 不支持代理配置
    if (_proxyUrl.isEmpty) {
      io.findProxy = (_) => 'DIRECT';
      return true;
    }
    final uri = Uri.tryParse(_proxyUrl);
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme == 'socks5' || uri.scheme == 'socks') {
      // dart:io 不支持 SOCKS，交给播放引擎；搜索层保持直连。
      io.findProxy = (_) => 'DIRECT';
      return false;
    }
    final proxy = 'PROXY ${uri.host}:${uri.port == 0 ? 8080 : uri.port}';
    io.findProxy = (_) => proxy;
    return true;
  }

  String get proxyUrl => _proxyUrl;

  @override
  PluginMeta get meta => const PluginMeta(
    id: 'network.http',
    name: 'HTTP Network',
    version: '1.0.0',
    capabilities: {'http'},
  );

  @override
  String? validate() => null;

  @override
  Future<void> onInitialize() async {}

  @override
  Future<void> onDispose() async => _client.close();

  @override
  bool isAllowed(String url, PluginPermissions permissions) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return false;
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    return permissions.isDomainAllowed(uri.host);
  }

  @override
  Future<NetworkResponse> get(
    String url, {
    Map<String, String> headers = const {},
    PluginPermissions? permissions,
  }) async {
    _checkPermission(url, permissions);
    final timeout = permissions?.timeout ?? const Duration(seconds: 15);
    try {
      final response = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(timeout);
      return _toResponse(response);
    } on http.ClientException catch (e) {
      throw AppError(AppErrorCode.networkError, 'GET 失败: $e');
    }
  }

  @override
  Future<NetworkResponse> post(
    String url, {
    Object? body,
    Map<String, String> headers = const {},
    PluginPermissions? permissions,
  }) async {
    _checkPermission(url, permissions);
    final timeout = permissions?.timeout ?? const Duration(seconds: 15);
    try {
      final response = await _client
          .post(Uri.parse(url), headers: headers, body: body)
          .timeout(timeout);
      return _toResponse(response);
    } on http.ClientException catch (e) {
      throw AppError(AppErrorCode.networkError, 'POST 失败: $e');
    }
  }

  void _checkPermission(String url, PluginPermissions? permissions) {
    if (permissions == null) return;
    if (permissions.domains.isEmpty || !isAllowed(url, permissions)) {
      throw AppError(AppErrorCode.permissionDenied, '域名不在白名单内: $url');
    }
  }

  NetworkResponse _toResponse(http.Response response) {
    return NetworkResponse(
      statusCode: response.statusCode,
      body: response.body,
      headers: response.headers,
    );
  }
}
