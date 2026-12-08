# MyMusic 架构说明

## 六层结构

```
lib/
  ui/           表现层：player / playlist / search / lyric / settings（三栏布局）
  domain/       领域层：PlayerState / Queue / SearchAgg / LyricMatcher / FailureRecovery
                       / PluginManager / EventBus（纯 Dart，无平台依赖）
  services/     能力层：MusicSource / Search / Playback / Lyric / Cache / PluginHost
  contracts/    插件协议层：MusicSource / PlaybackEngine / StoragePlugin / NetworkPlugin
                          + PluginMeta / PluginLifecycle / 权限模型 / 标准错误码
  adapters/     社区实现层：declarative / script(LX,MF) / mpv(默认) / audioplayers / hive / http
  platform/     桌面适配层：Windows / macOS / Linux（仅窗口、托盘、标准路径）
```

依赖方向严格单向：`ui → domain → services → contracts ← adapters`。
`platform/` 禁止 import `domain/`、`services/`、`adapters/`（防止平台散逻辑）。

## 三条设计原则

1. **主程序不绑定具体播放器**：所有播放调用只走 `PlaybackEngine` 抽象
   （play/pause/seek/state/volume）。audioplayers 与 libmpv 是两个实现类。
2. **插件不侵入主逻辑**：插件只实现 `MusicSource` 的 search/playUrl/lyric；
   聚合、去重、排序、缓存、失败切换全在主程序。
3. **外部能力都走接口**：网络、存储、播放、音源四类接口，社区实现只做适配。

## 关键机制与验收标准（P2）

| 要求 | 落点 | 验证 |
|---|---|---|
| 协议版本兼容 | `PluginMeta.protocolVersion` + `ProtocolCompatibility` 校验 | 单测：主版本不同拒绝、次版本向前兼容 |
| 生命周期管理 | `PluginLifecycle.initialize/dispose` 幂等；切引擎先建后替再销毁 | 单测：replace 严格先 dispose 旧实例 |
| 音源权限模型 | `PluginPermissions` 域名白名单（支持 `*.` 通配）、超时、cookie 开关 | 单测：精确/通配域名校验 |
| 跨实现行为归一 | `PlaybackState`/`ProgressEvent`/`AppError` 标准模型，mpv / audioplayers 适配层翻译 | `audioplayers_state_test.dart` + 引擎契约测试 |
| 存储迁移成本 | `StoragePlugin.schemaVersion` + `exportBox/importBox` 迁移工具 | 待切换 sqflite 时验证 |
| 适配层边界 | `platform/` 仅系统能力，业务动作经 `AppContainer` 门面转发 | 静态检查 |
| 双独立沙箱 | `LxScriptSandbox` / `MfScriptSandbox` 骨架各自实例、独立权限、独立注入；实际 JS 执行走 `JsMusicSource` + `JsRuntime` | 代码走查 + 单测 |
| 适配器归一化 | `DeclarativeSource._mapTrack` / `JsMusicSource` 过滤 id/title 缺失的脏数据 | 单测：JS 脏数据过滤 |
| 加载开关与包体积 | QuickJS 引擎已作为可选依赖接入，用户导入脚本时才执行 | pubspec 检查 |
| 版权风险提示 | 设置页固定提示 + 左侧导航常驻提示 | UI 走查 |
| 并发取消 | 搜索带 `requestId + shouldCancel`，过期请求丢弃 | 代码走查 |
| SearchService 聚合 | 去重（标题+艺人+时长指纹）、优先级排序、失败降级 | 单测：多源去重 + 失败源降级 |

## 数据流

```
搜索词 → SearchService → SearchAggregation
  → 并发调用各 enabled 的 MusicSource（声明式 / LX / MF）
  → 各适配器内部归一化校验 → 统一 Track
  → SearchService 去重 → 优先级+健康分排序 → 失败降级
  → UI 结果列表

播放 → PlaybackQueue（当前 Track）
  → PlaybackService → FailureRecovery.resolvePlayable
  → 本地文件直读 / MusicSource.getPlayUrl（按健康分切换）
  → PlaybackEngine（audioplayers / libmpv）→ 标准事件流 → UI

歌词 → LyricService
  → 本地同名 .lrc/.qrc → 内嵌标签 → 插件 getLyric → 缓存
  → LyricMatcher 匹配 → LRC/QRC 解析 → 逐行/逐字/翻译展示
```

## 协议接口版本

当前 `protocolVersion = 1.0.0`。演进规则：
- 新增字段/方法可选化，旧字段不删只标记 deprecated → 不升主版本
- 破坏性改动才升主版本，并保留一个版本的适配器

## 社区音源适配策略

- **声明式音源**（默认）：YAML 配置描述 endpoint / 参数模板 / JSONPath 映射 / 归一化校验，
  零代码执行，安全轻量。
- **LX / MF 脚本音源**（可选）：`ScriptSandbox` 骨架提供独立沙箱抽象与权限配置；
  实际执行由 `JsMusicSource` 调用 `JsRuntime`（`quickjs_engine`）完成，支持
  `module.exports` 风格脚本的 search / getMediaSource / getLyric，并做归一化校验。
  落雪 LX 专有脚本并非全量开箱兼容，需按 `docs/source_example_mf.js` 适配。
- **不内置、不分发任何具体音源脚本**；音源合法性由使用者自行判断。

## 已知能力边界

- **默认引擎为 mpv**（`preferences_service.dart`），支持自定义 header、真 EQ、输出设备与缓冲状态；
  `audioplayers` 6.x 的 `UrlSource` 不支持自定义请求头（防盗链），仅作为稳定回落实现保留。
- 落雪 LX 专有脚本并非全量开箱兼容；`ScriptSandbox` 仍为骨架，实际脚本执行走 `JsMusicSource`。
- 播放状态（队列/进度/倍速）通过 `PreferencesService` 快照恢复；在线曲目重启后需重新取流。
- macOS / Linux 未在本机实测；托盘图标依赖各平台资源文件。

## 验证状态（定版 2026-12-07）

- `flutter analyze`：通过（0 issues）
- `flutter test`：127 passed / 6 skipped（23 单元 + 1 widget + 5 e2e）
- 真网络 e2e（`RUN_E2E=1`）：PASS，真实下载 2,365,275 字节 `audio/mpeg`
- `flutter build windows --release`：成功，产物 `build/windows/x64/runner/Release/mymusic.exe`，原生 DLL 齐全
- 启动冒烟：15 秒无 `startup_error.log`
- macOS / Linux 构建：本机无法实测（仅窗口/托盘代码就绪）
- 完整交付结论与已知限制见 `docs/FINAL_DELIVERY.md`
