/// 插件元信息：版本兼容校验与权限声明的载体。
/// protocolVersion 遵循语义化版本，宿主按支持的区间校验。
class PluginMeta {
  final String id;
  final String name;
  final String version;
  final String author;

  /// 脚本作者声明的功能描述（如「GDAPI | 聚合 | 全平台支持24FLAC」）。
  /// 与 UI 展示用，不参与协议校验。
  final String description;

  /// 本插件实现的音源协议版本，如 '1.0.0'。
  final String protocolVersion;

  /// 声明的能力集合：search / playUrl / lyric / album / detail。
  final Set<String> capabilities;

  /// 权限声明：未声明的权限默认拒绝。
  final PluginPermissions permissions;

  const PluginMeta({
    required this.id,
    required this.name,
    required this.version,
    this.author = '',
    this.description = '',
    this.protocolVersion = '1.0.0',
    this.capabilities = const {'search', 'playUrl'},
    this.permissions = const PluginPermissions(),
  });

  factory PluginMeta.fromJson(Map<String, dynamic> json) {
    return PluginMeta(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? json['id'] as String? ?? '',
      version: json['version'] as String? ?? '1.0.0',
      author: json['author'] as String? ?? '',
      description: json['description'] as String? ?? '',
      protocolVersion: json['protocolVersion'] as String? ?? '1.0.0',
      capabilities:
          (json['capabilities'] as List?)?.map((e) => e.toString()).toSet() ??
          {'search', 'playUrl'},
      permissions: json['permissions'] is Map
          ? PluginPermissions.fromJson(
              Map<String, dynamic>.from(json['permissions'] as Map),
            )
          : const PluginPermissions(),
    );
  }

  bool supports(String capability) => capabilities.contains(capability);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'author': author,
    'description': description,
    'protocolVersion': protocolVersion,
    'capabilities': capabilities.toList(),
    'permissions': permissions.toJson(),
  };
}

/// 权限模型：域名白名单、超时、cookie、本地读目录。
/// 空域名列表表示不允许任何网络访问（由宿主解释）。
class PluginPermissions {
  final List<String> domains;
  final Duration timeout;
  final bool allowCookie;

  /// 允许读取的本地目录前缀；空列表表示不允许本地读取。
  final List<String> localReadPaths;

  const PluginPermissions({
    this.domains = const [],
    this.timeout = const Duration(seconds: 15),
    this.allowCookie = false,
    this.localReadPaths = const [],
  });

  factory PluginPermissions.fromJson(Map<String, dynamic> json) {
    return PluginPermissions(
      domains:
          (json['domains'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      timeout: Duration(milliseconds: json['timeoutMs'] as int? ?? 15000),
      allowCookie: json['allowCookie'] as bool? ?? false,
      localReadPaths:
          (json['localReadPaths'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }

  /// 校验 URL 主机是否在白名单内（支持 '*.example.com' 通配）。
  bool isDomainAllowed(String host) {
    final lower = host.toLowerCase();
    for (final rule in domains) {
      final r = rule.toLowerCase();
      if (r == '*') return true;
      if (r.startsWith('*.')) {
        if (lower.endsWith(r.substring(1))) return true;
      } else if (lower == r) {
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
    'domains': domains,
    'timeoutMs': timeout.inMilliseconds,
    'allowCookie': allowCookie,
    'localReadPaths': localReadPaths,
  };
}
