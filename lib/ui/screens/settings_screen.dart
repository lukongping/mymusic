import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../adapters/script/js_runtime.dart';
import '../../adapters/script/script_detector.dart';
import '../../core/track.dart';
import '../../domain/plugin_manager.dart';
import '../../services/app_container.dart';
import '../../services/audio_cache_service.dart';
import '../../services/online_source_import_service.dart';
import '../../services/source_probe_service.dart';
import '../../services/source_repository.dart';

/// 设置页：音源管理（真实导入/启停/删除）、播放引擎、版权提示、关于。
class SettingsScreen extends StatefulWidget {
  final AppContainer container;

  const SettingsScreen({super.key, required this.container});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// 音源自检结果（仅内存，重启后需重新测试）。
  final Map<String, SourceProbeResult> _probeResults = {};
  final Set<String> _probingSources = {};
  final OnlineSourceImportService _urlImporter = OnlineSourceImportService();

  static const _eqFrequencies = [
    '31',
    '62',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];

  bool _busy = false;
  late List<double> _eqGains;
  int _audioDeviceIndex = -1;

  @override
  void initState() {
    super.initState();
    _eqGains = widget.container.equalizerGains;
  }

  @override
  void dispose() {
    _urlImporter.dispose();
    super.dispose();
  }

  /// 未签名脚本导入前的安全警告。返回 true 表示用户确认继续。
  Future<bool?> _confirmUnsignedScript(String name) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.orange),
          SizedBox(width: 8),
          Text('第三方脚本安全提示'),
        ],
      ),
      content: Text(
        '你正在导入「$name」。\n\n'
        '• 该脚本未经过签名或安全审核，来源由你自行判断；\n'
        '• 脚本由 QuickJS 沙箱执行，仅注入受限的网络能力；\n'
        '• 本项目不内置、不分发任何音源脚本，内容合法性由提供者负责。\n\n'
        '确认继续导入？',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('确认导入'),
        ),
      ],
    ),
  );

  Future<void> _importJsFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['js', 'txt'],
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null) return;

    setState(() => _busy = true);
    try {
      final content = await File(path).readAsString();
      final name = result.files.single.name;
      // 未签名第三方脚本安全确认（合规提示）：所有外部脚本统一视为未签名。
      final agreed = await _confirmUnsignedScript(name);
      if (agreed != true) return;
      // 自动识别协议：不再让用户手动选 LX / MF，避免选错即全盘失效。
      final kind = ScriptDetector.detect(content);
      final id = '$kind:${name.replaceAll(RegExp(r'\.[^.]+$'), '')}';
      await widget.container.addSource(
        SourceRecord(
          id: id,
          name: name,
          kind: kind,
          content: content,
          enabled: true,
        ),
      );
      final plugin = widget.container.pluginHost.plugins
          .where((p) => p.id == id)
          .firstOrNull;
      if (plugin == null) {
        _toast('已保存但加载失败：$name（${kind == 'lx' ? '落雪 LX' : 'MusicFree'} 协议）');
        return;
      }
      final canPlay = plugin.source.meta.capabilities.contains('playUrl');
      _toast(
        canPlay
            ? '已导入并启用音源：$name（自动识别为${kind == 'lx' ? '落雪 LX' : 'MusicFree'}）'
            : '已导入：$name，但该脚本不提供播放地址解析能力',
      );
    } catch (e) {
      _toast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 在线链接导入：仅接受用户自行粘贴的 HTTP 链接。
  /// 本项目不内置、不推荐、不提供任何音源，脚本内容由提供者负责。
  Future<void> _showImportUrlDialog() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入在线自定义源'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '请输入 HTTP / HTTPS 链接，下载后自动识别 LX / MusicFree 协议。'
                '本项目不内置、不推荐、不提供任何音源，内容由链接提供者负责。',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '请输入 HTTP 链接地址',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _importFromUrl(controller.text.trim());
  }

  Future<void> _importFromUrl(String url) async {
    if (url.isEmpty) return;
    setState(() => _busy = true);
    try {
      final result = await _urlImporter.fetch(url);
      final agreed = await _confirmUnsignedScript(result.name);
      if (agreed != true) return;
      final record = SourceRecord(
        id: result.sourceId(),
        name: result.name,
        kind: result.kind,
        content: result.content,
        enabled: true,
      );
      await widget.container.addSource(record);
      final plugin = widget.container.pluginHost.plugins
          .where((p) => p.id == record.id)
          .firstOrNull;
      if (plugin == null) {
        _toast(
          '已保存但加载失败：${result.name}（${result.header.version.isEmpty ? '' : 'v${result.header.version} · '}'
          '${result.kind == 'lx' ? '落雪 LX' : 'MusicFree'}）',
        );
        return;
      }
      final canPlay = plugin.source.meta.capabilities.contains('playUrl');
      _toast(
        '已导入 ${result.name}'
        '${result.header.version.isEmpty ? '' : ' v${result.header.version}'}'
        '（${(result.bytes / 1024).round()} KB · ${result.kind == 'lx' ? 'LX' : 'MusicFree'}）'
        '${canPlay ? '，可点试管按钮验证取流' : '，该脚本不提供播放地址解析'}',
      );
    } on FormatException catch (e) {
      _toast('链接无效：$e');
    } on TimeoutException {
      _toast('下载超时，请检查网络或代理设置后重试');
    } on SocketException {
      _toast('无法连接该地址，请检查网络或代理设置');
    } catch (e) {
      _toast('在线导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addYaml() async {
    final controller = TextEditingController(
      text: '''id: example
name: 示例音源
version: 1.0.0
baseUrl: https://api.example.com
endpoints:
  search:
    path: /search
    params:
      q: "{keyword}"
      page: "{page}"
  playUrl:
    path: /url
    params:
      id: "{track.id}"
mapping:
  list: "\$.data.songs[*]"
  track:
    id: "\$.id"
    title: "\$.name"
    artist: "\$.artist[0].name"
  url: "\$.data.url"''',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加声明式音源（YAML）'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: TextField(
            controller: controller,
            maxLines: null,
            expands: true,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: const InputDecoration(
              hintText: '粘贴音源 YAML 配置',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      final yaml = controller.text;
      // 从 YAML 中解析 id/name 用于记录（复用 DeclarativeConfig 的解析）
      final idMatch = RegExp(
        r'^id:\s*(.+)$',
        multiLine: true,
      ).firstMatch(yaml)?.group(1)?.trim();
      final nameMatch = RegExp(
        r'^name:\s*(.+)$',
        multiLine: true,
      ).firstMatch(yaml)?.group(1)?.trim();
      final id = 'yaml:${idMatch ?? DateTime.now().millisecondsSinceEpoch}';
      await widget.container.addSource(
        SourceRecord(
          id: id,
          name: nameMatch ?? idMatch ?? '未命名音源',
          kind: 'yaml',
          content: yaml,
          enabled: true,
        ),
      );
      final loaded = widget.container.pluginHost.plugins.any((p) => p.id == id);
      _toast(
        loaded
            ? '已添加声明式音源：${nameMatch ?? id}'
            : '已保存但加载失败：${nameMatch ?? id}（请检查 YAML 字段）',
      );
    } catch (e) {
      _toast('添加失败：$e（请检查 YAML 格式与必填字段 id/baseUrl）');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// 缓存管理弹窗：逐项查看已缓存歌曲、容量、创建时间，支持单条删除。
  void _showCacheManager() {
    final entries = widget.container.audioCache.entries;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.8,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '缓存管理（${entries.length} 首）',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('暂无缓存歌曲'))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final CacheEntry e = entries[index];
                        return ListTile(
                          leading: const Icon(Icons.audiotrack),
                          title: Text(
                            e.trackId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${(e.size / 1024 / 1024).toStringAsFixed(1)} MB · '
                            '缓存于 ${e.createdAt.toLocal().toString().substring(0, 16)}',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: '删除此缓存',
                            onPressed: () async {
                              await widget.container.audioCache.remove(
                                e.trackId,
                              );
                              if (mounted) setState(() {});
                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                                _showCacheManager();
                              }
                            },
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final records = widget.container.sources.records;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('设置', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 20),

            Card(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '音源由社区维护，可用性与内容合法性由提供者负责；本项目不内置、'
                        '不分发任何具体音源脚本。导入脚本请自行判断来源可靠性，'
                        '并遵守当地法律法规。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '音源管理'),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (records.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '内置搜索已覆盖网易云/QQ/酷我/酷狗/咪咕，无需额外配置即可找歌。'
                  '导入落雪 LX 脚本后，点击搜索结果会自动交给脚本解析播放地址。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.travel_explore),
                title: const Text('内置平台搜索'),
                subtitle: Text(
                  '已启用 ${widget.container.pluginHost.plugins.where((p) => p.id.startsWith('builtin:')).length} '
                  '平台：网易云 / QQ音乐 / 酷我 / 酷狗 / 咪咕。'
                  '仅负责关键词找歌，播放地址仍由导入的音源解析。',
                ),
              ),
            ),
            for (final record in records) _buildSourceCard(record),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _showImportUrlDialog,
                  icon: const Icon(Icons.link),
                  label: const Text('导入在线源（自行填写 HTTP 链接）'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importJsFile,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('本地 JS 文件'),
                ),
                if (records.any((r) => !r.enabled))
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            for (final r in records.where((r) => !r.enabled)) {
                              await widget.container.setSourceEnabled(r.id, true);
                            }
                            if (mounted) setState(() {});
                            _toast('已启用全部音源');
                          },
                    icon: const Icon(Icons.power_settings_new),
                    label: const Text('全部启用'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _addYaml,
                  icon: const Icon(Icons.add),
                  label: const Text('添加声明式 YAML'),
                ),
              ],
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '缓存与离线'),
            SwitchListTile(
              secondary: const Icon(Icons.offline_bolt),
              title: const Text('离线模式'),
              subtitle: const Text('只播放本地 + 已缓存歌曲，不发起网络请求'),
              value: widget.container.offlineMode,
              onChanged: (v) async {
                await widget.container.setOfflineMode(v);
                if (mounted) setState(() {});
              },
            ),
            FutureBuilder<bool>(
              future: widget.container.autoCache,
              builder: (context, snapshot) => SwitchListTile(
                secondary: const Icon(Icons.download_for_offline_outlined),
                title: const Text('自动缓存播放的歌曲'),
                subtitle: const Text('在线歌曲播放后自动保存到本地'),
                value: snapshot.data ?? false,
                onChanged: (v) async {
                  await widget.container.setAutoCache(v);
                  if (mounted) setState(() {});
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.storage),
              title: const Text('音频缓存'),
              subtitle: Text(
                '${widget.container.audioCache.stats['count']} 首 · '
                '${(widget.container.audioCache.stats['bytes']! / 1024 / 1024).toStringAsFixed(1)} MB；'
                'KV 缓存 ${widget.container.cache.count} 项',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: _showCacheManager,
                    child: const Text('管理'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () async {
                      final removed = await widget.container.audioCache.clear();
                      await widget.container.cache.clear();
                      if (mounted) setState(() {});
                      _toast('已清理 $removed 首缓存歌曲与 KV 缓存');
                    },
                    child: const Text('全部清理'),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.event_busy),
              title: const Text('清理 30 天前的缓存'),
              subtitle: const Text('按缓存创建时间淘汰，保留最近收听的歌曲'),
              trailing: OutlinedButton(
                onPressed: () async {
                  final removed = await widget.container.evictCacheByAge(30);
                  if (mounted) setState(() {});
                  _toast('已清理 $removed 首过期缓存');
                },
                child: const Text('清理'),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '网络与窗口'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FutureBuilder<String>(
                      future: widget.container.prefs.proxyUrl(),
                      builder: (context, snapshot) => TextField(
                        controller: TextEditingController(
                          text: snapshot.data ?? '',
                        ),
                        decoration: const InputDecoration(
                          labelText: '全局代理（留空为直连）',
                          hintText: 'http://127.0.0.1:7890 或 socks5://127.0.0.1:1080',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (value) async {
                          final applied = await widget.container.setProxy(
                            value.trim(),
                          );
                          _toast(
                            value.trim().isEmpty
                                ? '已恢复直连'
                                : applied
                                ? '代理已应用'
                                : 'SOCKS 代理已应用到播放引擎；搜索层仅支持 HTTP 代理',
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '说明：搜索/歌词请求仅支持 HTTP 代理；SOCKS5 由播放引擎（mpv）支持。',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    const SizedBox(height: 8),
                    FutureBuilder<bool>(
                      future: widget.container.prefs.autoOfflineOnDisconnect(),
                      builder: (context, snapshot) => SwitchListTile(
                        secondary: const Icon(Icons.wifi_off),
                        title: const Text('断网时自动切换离线模式'),
                        subtitle: const Text('连续网络请求失败后只播本地与已缓存歌曲'),
                        value: snapshot.data ?? false,
                        onChanged: (v) async {
                          await widget.container.prefs
                              .setAutoOfflineOnDisconnect(v);
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                    FutureBuilder<bool>(
                      future: widget.container.prefs.minimizeToTray(),
                      builder: (context, snapshot) => SwitchListTile(
                        secondary: const Icon(Icons.minimize),
                        title: const Text('关闭窗口时最小化到托盘'),
                        subtitle: const Text('关闭后从托盘图标恢复；关闭则直接退出'),
                        value: snapshot.data ?? false,
                        onChanged: (v) async {
                          await widget.container.prefs.setMinimizeToTray(v);
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '音质'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FutureBuilder<TrackQuality>(
                      future: widget.container.prefs.preferredQuality(),
                      builder: (context, snapshot) => DropdownButtonFormField<TrackQuality>(
                        initialValue: snapshot.data ?? widget.container.preferredQuality,
                        decoration: const InputDecoration(
                          labelText: '在线播放音质',
                          border: OutlineInputBorder(),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: TrackQuality.lossless,
                            child: Text('无损 FLAC（需音源支持）'),
                          ),
                          DropdownMenuItem(
                            value: TrackQuality.high,
                            child: Text('高音质 320k（推荐）'),
                          ),
                          DropdownMenuItem(
                            value: TrackQuality.medium,
                            child: Text('标准 128k'),
                          ),
                          DropdownMenuItem(
                            value: TrackQuality.low,
                            child: Text('省流（由音源决定码率）'),
                          ),
                        ],
                        onChanged: (value) async {
                          if (value == null) return;
                          await widget.container.setPreferredQuality(value);
                          if (mounted) setState(() {});
                          _toast('已设置音质：${_qualityLabel(value)}，取流失败时自动逐级降级');
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '首选音质会传给已导入的 LX / MusicFree 脚本；若该音源不支持，'
                      '自动按 无损 → 高音质 → 标准 → 省流 的顺序降级，不会直接播放失败。',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '播放引擎'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: widget.container.playbackEngineId,
                      decoration: const InputDecoration(
                        labelText: '引擎',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'audioplayers',
                          child: Text('Audioplayers（轻量，无 EQ/防盗链）'),
                        ),
                        DropdownMenuItem(
                          value: 'mpv',
                          child: Text('libmpv（支持请求头与 10 段 EQ）'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) async {
                              if (value == null ||
                                  value == widget.container.playbackEngineId) {
                                return;
                              }
                              setState(() => _busy = true);
                              try {
                                await widget.container.switchPlaybackEngine(
                                  value,
                                );
                                if (mounted) {
                                  setState(() {
                                    _eqGains = widget.container.equalizerGains;
                                  });
                                }
                                _toast(
                                  value == 'mpv'
                                      ? '已切换到 libmpv，可使用均衡器'
                                      : '已切换到 Audioplayers',
                                );
                              } catch (e) {
                                _toast('引擎切换失败，已保留原引擎：$e');
                              } finally {
                                if (mounted) {
                                  setState(() => _busy = false);
                                }
                              }
                            },
                    ),
                    const SizedBox(height: 12),
                    if (widget.container.playbackEngineId == 'mpv') ...[
                      _buildAudioDevices(theme),
                      const SizedBox(height: 12),
                      _buildEqualizer(theme),
                    ] else
                      const Text(
                        'Audioplayers 不支持真实 EQ。需要 10 段均衡器或防盗链请求头时，'
                        '请切换到 libmpv。',
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '外观与调试'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: widget.container.fontScale,
                      builder: (context, scale, _) => Row(
                        children: [
                          const SizedBox(width: 60, child: Text('字体大小')),
                          Expanded(
                            child: Slider(
                              value: scale,
                              min: 0.85,
                              max: 1.3,
                              divisions: 9,
                              label: '${(scale * 100).round()}%',
                              onChanged: (v) => widget.container.setFontScale(v),
                            ),
                          ),
                          Text('${(scale * 100).round()}%'),
                        ],
                      ),
                    ),
                    FutureBuilder<bool>(
                      future: widget.container.prefs.debugLogging(),
                      builder: (context, snapshot) => SwitchListTile(
                        secondary: const Icon(Icons.bug_report_outlined),
                        title: const Text('记录调试日志'),
                        subtitle: const Text('将运行期错误写入 startup_error.log'),
                        value: snapshot.data ?? true,
                        onChanged: (v) async {
                          await widget.container.prefs.setDebugLogging(v);
                          // 实时生效：脚本日志落盘开关。
                          JsRuntime.logSink = v
                              ? (line) {
                                  try {
                                    File(
                                      '${Directory.current.path}${Platform.pathSeparator}script_debug.log',
                                    ).writeAsStringSync(
                                      '${DateTime.now().toIso8601String()} $line\n',
                                      mode: FileMode.append,
                                    );
                                  } catch (_) {}
                                }
                              : null;
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            _SectionTitle(title: '关于'),
            const ListTile(
              leading: Icon(Icons.music_note),
              title: Text('MyMusic v0.2.0'),
              subtitle: Text('轻量、可插拔、开源的桌面音乐播放器'),
            ),
            ValueListenableBuilder<Map<String, int>>(
              valueListenable: widget.container.playStats.secondsByDay,
              builder: (context, byDay, _) {
                final todaySec = widget.container.playStats.todaySeconds;
                final totalDays = byDay.length;
                return ListTile(
                  leading: const Icon(Icons.bar_chart),
                  title: const Text('播放统计'),
                  subtitle: Text(
                    '今日 ${todaySec ~/ 60} 分钟 · 累计播放 '
                    '${widget.container.playStats.totalPlays.value} 次 · '
                    '记录 $totalDays 天',
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text('备份 / 恢复偏好设置'),
              subtitle: const Text('导出全部配置；导入后需重启应用生效'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    onPressed: _exportPrefs,
                    child: const Text('导出'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _importPrefs,
                    child: const Text('导入'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioDevices(ThemeData theme) {
    final devices = widget.container.audioDeviceDescriptions;
    if (devices.isEmpty) {
      return Row(
        children: [
          const Expanded(child: Text('音频输出设备列表需在开始播放后刷新。')),
          TextButton(onPressed: () => setState(() {}), child: const Text('刷新')),
        ],
      );
    }
    final selected =
        _audioDeviceIndex >= 0 && _audioDeviceIndex < devices.length
        ? _audioDeviceIndex
        : 0;
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: selected,
            decoration: const InputDecoration(
              labelText: '音频输出设备',
              border: OutlineInputBorder(),
            ),
            items: [
              for (var i = 0; i < devices.length; i++)
                DropdownMenuItem<int>(value: i, child: Text(devices[i])),
            ],
            onChanged: (value) async {
              if (value == null) return;
              await widget.container.setAudioDeviceByIndex(value);
              if (mounted) setState(() => _audioDeviceIndex = value);
            },
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: '刷新设备列表',
          onPressed: () => setState(() {}),
        ),
      ],
    );
  }

  Widget _buildEqualizer(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('10 段均衡器', style: theme.textTheme.titleSmall),
            const Spacer(),
            TextButton(
              onPressed: () async {
                final gains = List<double>.filled(10, 0.0);
                await widget.container.setEqualizer(gains);
                if (mounted) setState(() => _eqGains = gains);
              },
              child: const Text('重置'),
            ),
          ],
        ),
        for (var i = 0; i < _eqGains.length; i++)
          Row(
            children: [
              SizedBox(
                width: 36,
                child: Text(
                  _eqFrequencies[i],
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _eqGains[i],
                  min: -12,
                  max: 12,
                  divisions: 48,
                  label: '${_eqGains[i].toStringAsFixed(1)} dB',
                  onChanged: (value) async {
                    setState(() => _eqGains[i] = value);
                    await widget.container.setEqualizer(_eqGains);
                  },
                ),
              ),
              SizedBox(
                width: 52,
                child: Text(
                  '${_eqGains[i].toStringAsFixed(1)} dB',
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildSourceCard(SourceRecord record) {
    final plugin = widget.container.pluginHost.plugins
        .where((p) => p.id == record.id)
        .firstOrNull;
    final capabilities = plugin?.source.meta.capabilities ?? const <String>{};
    final capabilityLabels = <String>[
      if (capabilities.contains('search')) '搜索',
      if (capabilities.contains('playUrl')) '播放',
      if (capabilities.contains('lyric')) '歌词',
    ];
    final capability = capabilityLabels.isEmpty
        ? ''
        : ' · ${capabilityLabels.join('/')}';
    final state = plugin == null
        ? '未加载'
        : record.enabled
            ? '已启用'
            : '已停用（点右侧开关启用）';
    return Card(
      child: ListTile(
        leading: Icon(
          record.kind == 'yaml' ? Icons.description : Icons.javascript,
          color: record.enabled && plugin != null
              ? null
              : Theme.of(context).disabledColor,
        ),
        title: Text(record.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_kindLabel(record.kind)} · $state$capability'
              '${plugin != null ? ' · v${plugin.source.meta.version}' : ''}',
            ),
            if (plugin?.source.meta.description case final desc? when desc.isNotEmpty)
              Text(
                '${plugin!.source.meta.author.isNotEmpty
                        ? '${plugin.source.meta.author} · '
                        : ''}$desc',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface.withValues(
                    alpha: 0.6,
                  ),
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildProbeBadge(record.id),
            const SizedBox(width: 2),
            IconButton(
              icon: const Icon(Icons.science_outlined),
              tooltip: '测试此音源（真实搜索 + 取流）',
              onPressed: () => _testSource(record),
            ),
            IconButton(
              icon: const Icon(Icons.info_outline),
              tooltip: '插件详情与权限',
              onPressed: () => _showPluginDetails(record, plugin),
            ),
            Switch(
              value: record.enabled,
              onChanged: (value) async {
                await widget.container.setSourceEnabled(record.id, value);
                if (mounted) setState(() {});
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '删除',
              onPressed: () async {
                await widget.container.removeSource(record.id);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 插件详情：元信息 + 权限 + 能力 + 健康分。沙箱配置为只读说明
  /// （实际 JS 走 JsRuntime 注入，ScriptSandbox 仍是骨架，不提供假开关）。
  void _showPluginDetails(SourceRecord record, PluginEntry? plugin) {
    final meta = plugin?.source.meta;
    final permissions = meta?.permissions;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(record.name),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detailRow('类型', _kindLabel(record.kind)),
              if (meta != null) ...[
                _detailRow('版本', meta.version),
                _detailRow('协议版本', meta.protocolVersion),
                _detailRow('作者', meta.author.isEmpty ? '未声明' : meta.author),
                if (meta.description.isNotEmpty)
                  _detailRow('描述', meta.description),
                _detailRow('能力', meta.capabilities.join(' / ')),
                _detailRow('健康分', plugin!.healthScore.toStringAsFixed(0)),
                _detailRow(
                  '状态',
                  plugin.isInCooldown ? '冷却中（连续失败 3 次，2 分钟后恢复）' : '正常',
                ),
                const SizedBox(height: 12),
                Text('启用策略', style: Theme.of(ctx).textTheme.titleSmall),
                const Text(
                  '取流按「优先级 → 健康分」从高到低依次尝试；'
                  '同曲按 320k → 128k 逐档降级，每档超时 12 秒、重试 1 次。'
                  '连续失败 3 次的音源冷却 2 分钟。'
                  'LX 脚本仅负责取流与歌词，关键词搜索由 5 个内置平台承担。',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                Text('权限声明', style: Theme.of(ctx).textTheme.titleSmall),
                _detailRow(
                  '域名白名单',
                  permissions == null || permissions.domains.isEmpty
                      ? '未声明（默认拒绝全部网络访问）'
                      : permissions.domains.join(', '),
                ),
                _detailRow('Cookie', permissions?.allowCookie == true ? '允许' : '禁止'),
                _detailRow('超时', '${permissions?.timeout.inSeconds ?? 15} 秒'),
              ] else
                const Text('插件未加载（脚本有语法错误或不兼容），无法读取元信息。'),
              const SizedBox(height: 12),
              const Text(
                '安全提示：脚本音源来自第三方社区，本项目不审核其内容。'
                '导入未签名脚本前请自行判断来源可靠性。',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  /// 音源旁的小标识：绿勾=测试可用，红叉=不可用，灰点=未测试，转圈=测试中。
  Widget _buildProbeBadge(String sourceId) {
    if (_probingSources.contains(sourceId)) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final result = _probeResults[sourceId];
    final (IconData icon, Color color, String tip) = switch (result) {
      null => (Icons.circle_outlined, Colors.grey, '尚未测试'),
      final r when r.ok => (
        Icons.check_circle,
        Colors.green,
        '可用：${r.summary}',
      ),
      final r => (Icons.cancel_outlined, Colors.red, '不可用：${r.summary}'),
    };
    return Tooltip(
      message: tip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }

  /// 真实自检：对固定曲目调用该音源的搜索与取流，展示证据和耗时。
  Future<void> _testSource(SourceRecord record) async {
    if (!record.enabled) {
      _toast('请先启用该音源再测试');
      return;
    }
    final plugin = widget.container.pluginHost.plugins
        .where((p) => p.id == record.id)
        .firstOrNull;
    if (plugin == null) {
      _toast('音源未加载：脚本可能有语法错误或不兼容');
      return;
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('正在测试音源（搜索 + 取流，最多 30 秒）…'),
            ],
          ),
        ),
      ),
    );

    setState(() => _probingSources.add(record.id));
    SourceProbeResult result;
    try {
      result = await widget.container.sourceProbe.probe(record.id);
    } catch (e) {
      result = SourceProbeResult(
        sourceId: record.id,
        sourceName: record.name,
        initialized: true,
        searchSupported: false,
        searchCount: 0,
        playUrlSupported: false,
        elapsed: Duration.zero,
        healthScore: plugin.healthScore,
        isInCooldown: plugin.isInCooldown,
        playUrlError: e.toString(),
      );
    }
    if (mounted) {
      Navigator.of(context).pop();
      setState(() {
        _probingSources.remove(record.id);
        _probeResults[record.id] = result;
      });
    }
    if (!mounted) return;

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              result.ok ? Icons.check_circle : Icons.error_outline,
              color: result.ok ? Colors.green : Colors.red,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text('${record.name} · ${result.ok ? '可用' : '不可用'}')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _detailRow('结论', result.summary),
              _detailRow(
                '耗时',
                '${result.elapsed.inMilliseconds} ms',
              ),
              _detailRow(
                '健康分',
                '${result.healthScore.toStringAsFixed(0)} / 100'
                '${result.isInCooldown ? '（冷却中）' : ''}',
              ),
              if (result.playUrl != null)
                _detailRow(
                  '播放地址',
                  result.playUrl!.length > 70
                      ? '${result.playUrl!.substring(0, 70)}…'
                      : result.playUrl!,
                ),
              const SizedBox(height: 10),
              const Text(
                '测试固定曲目：网易云「后来」(1416840490)。'
                '测试通过只表示该音源当前可取流，不代表所有歌曲都可播放。',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportPrefs() async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出偏好设置',
      fileName: 'mymusic_preferences.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (path == null) return;
    try {
      await File(path).writeAsString(
        const JsonEncoder.withIndent('  ').convert(
          widget.container.exportPreferences(),
        ),
      );
      _toast('偏好设置已导出');
    } catch (e) {
      _toast('导出失败：$e');
    }
  }

  Future<void> _importPrefs() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '导入偏好设置',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final data = jsonDecode(await File(path).readAsString());
      if (data is! Map<String, dynamic>) throw const FormatException('格式错误');
      await widget.container.importPreferences(data);
      _toast('偏好已导入，重启应用后完全生效');
    } catch (e) {
      _toast('导入失败：$e');
    }
  }

  Widget _detailRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 84, child: Text('$label:', style: const TextStyle(fontWeight: FontWeight.w500))),
        Expanded(child: Text(value)),
      ],
    ),
  );

  String _qualityLabel(TrackQuality q) => switch (q) {
    TrackQuality.lossless => '无损 FLAC',
    TrackQuality.high => '高音质 320k',
    TrackQuality.medium => '标准 128k',
    TrackQuality.low => '省流',
    TrackQuality.unknown => '自动',
  };

  String _kindLabel(String kind) => switch (kind) {
    'yaml' => '声明式',
    'lx' => '落雪 LX 脚本',
    'mf' => 'MusicFree 脚本',
    _ => kind,
  };
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}
