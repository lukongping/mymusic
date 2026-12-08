import 'plugin_lifecycle.dart';
export 'plugin_lifecycle.dart';

/// 网络响应：归一化后的 HTTP 结果。
class NetworkResponse {
  final int statusCode;
  final String body;
  final Map<String, String> headers;

  const NetworkResponse({
    required this.statusCode,
    required this.body,
    this.headers = const {},
  });

  bool get isOk => statusCode >= 200 && statusCode < 300;
}

/// 网络插件接口：所有外部请求必须经此接口，便于做域名白名单、
/// 超时、cookie 策略与审计。JS 脚本音源只能通过此接口出网。
abstract class NetworkPlugin extends PluginLifecycle {
  @override
  PluginMeta get meta;

  Future<NetworkResponse> get(
    String url, {
    Map<String, String> headers = const {},
    PluginPermissions? permissions,
  });

  Future<NetworkResponse> post(
    String url, {
    Object? body,
    Map<String, String> headers = const {},
    PluginPermissions? permissions,
  });

  /// 校验 URL 是否符合给定权限策略（域名白名单）。
  bool isAllowed(String url, PluginPermissions permissions);
}
