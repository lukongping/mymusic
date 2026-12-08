import '../../contracts/network_plugin.dart';

/// 脚本沙箱接口：LX / MF 各自实现独立实例，不共用注入。
/// 权限策略（域名白名单、超时、cookie）由各沙箱独立配置。
abstract class ScriptSandbox {
  String get kind; // 'lx' | 'mf'
  PluginPermissions get permissions;

  /// 注入受限 API：只允许 http / crypto / store / log，无 fs / process。
  Map<String, Object> buildInjectedApi({
    required NetworkPlugin network,
    required void Function(String) logger,
  });

  /// 执行脚本并返回元信息。实际 JS 引擎（QuickJS）接入点。
  /// 默认构建不含引擎，未启用时抛 AppError(pluginDisabled)。
  Future<Map<String, dynamic>> evaluate(String scriptSource);
}

/// LX 脚本沙箱骨架。独立权限配置，与 MF 完全隔离。
class LxScriptSandbox implements ScriptSandbox {
  @override
  final String kind = 'lx';

  @override
  final PluginPermissions permissions;

  LxScriptSandbox({PluginPermissions? permissions})
    : permissions =
          permissions ??
          const PluginPermissions(
            domains: [],
            timeout: Duration(seconds: 15),
            allowCookie: false,
          );

  @override
  Map<String, Object> buildInjectedApi({
    required NetworkPlugin network,
    required void Function(String) logger,
  }) {
    return {
      'http': _HttpBridge(network: network, permissions: permissions),
      'log': logger,
    };
  }

  @override
  Future<Map<String, dynamic>> evaluate(String scriptSource) async {
    throw UnimplementedError(
      'LX JS 引擎未启用：需要引入 QuickJS 可选依赖并实现沙箱执行。'
      '默认构建不包含 JS 引擎。',
    );
  }
}

/// MF 脚本沙箱骨架。独立权限配置，与 LX 完全隔离。
class MfScriptSandbox implements ScriptSandbox {
  @override
  final String kind = 'mf';

  @override
  final PluginPermissions permissions;

  MfScriptSandbox({PluginPermissions? permissions})
    : permissions =
          permissions ??
          const PluginPermissions(
            domains: [],
            timeout: Duration(seconds: 20),
            allowCookie: true,
          );

  @override
  Map<String, Object> buildInjectedApi({
    required NetworkPlugin network,
    required void Function(String) logger,
  }) {
    return {
      'http': _HttpBridge(network: network, permissions: permissions),
      'log': logger,
    };
  }

  @override
  Future<Map<String, dynamic>> evaluate(String scriptSource) async {
    throw UnimplementedError(
      'MF JS 引擎未启用：需要引入 QuickJS 可选依赖并实现沙箱执行。'
      '默认构建不包含 JS 引擎。',
    );
  }
}

/// 注入给脚本的受限 HTTP 桥：所有请求经 NetworkPlugin 做白名单校验。
class _HttpBridge {
  final NetworkPlugin network;
  final PluginPermissions permissions;

  const _HttpBridge({required this.network, required this.permissions});

  Future<String> get(String url) async {
    final response = await network.get(url, permissions: permissions);
    if (!response.isOk) {
      throw StateError('HTTP ${response.statusCode}');
    }
    return response.body;
  }
}
