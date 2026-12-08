import 'plugin_meta.dart';

export 'plugin_meta.dart';

/// 统一插件生命周期契约。
/// 所有可插拔实现（音源、播放引擎、存储、网络）都应实现此接口。
/// 切换实现时严格按 initialize -> 使用 -> dispose 顺序，杜绝双实例并存。
abstract class PluginLifecycle {
  PluginMeta get meta;

  bool _initialized = false;

  bool get isInitialized => _initialized;

  /// 初始化：加载配置、建立句柄、订阅流。必须是幂等的。
  Future<void> initialize() async {
    if (_initialized) return;
    await onInitialize();
    _initialized = true;
  }

  /// 校验：协议版本、权限、依赖是否满足。返回 null 表示通过。
  String? validate();

  /// 销毁：取消订阅、释放句柄、清空资源。必须是幂等的。
  Future<void> dispose() async {
    if (!_initialized) return;
    await onDispose();
    _initialized = false;
  }

  Future<void> onInitialize();
  Future<void> onDispose();
}

/// 协议版本兼容性检查（语义化版本 x.y.z）。
/// 规则：主版本不同则不兼容；主版本相同、次版本/补丁版本向前兼容。
class ProtocolCompatibility {
  const ProtocolCompatibility._();

  static const String hostProtocolVersion = '1.0.0';

  static bool isCompatible(String pluginVersion, [String? hostVersion]) {
    final host = _parse(hostVersion ?? hostProtocolVersion);
    final plugin = _parse(pluginVersion);
    if (host == null || plugin == null) return false;
    if (host.$1 != plugin.$1) return false;
    if (host.$2 > plugin.$2) return false;
    return true;
  }

  static (int, int, int)? _parse(String v) {
    final cleaned = v.replaceFirst(RegExp(r'^v'), '');
    final parts = cleaned.split('.');
    if (parts.length != 3) return null;
    final nums = parts.map(int.tryParse).toList();
    if (nums.any((n) => n == null)) return null;
    return (nums[0]!, nums[1]!, nums[2]!);
  }
}
