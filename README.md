# MyMusic

轻量、可插拔、开源的桌面音乐播放器。本地曲库与在线音源共存，不绑定任何商业音乐平台或固定音源。

## 特性

- **本地曲库**：目录扫描、元数据读取、纯 Dart 倒排索引搜索、分类浏览、去重检测、增量重扫
- **在线音源**：内置 6 平台搜索 + 用户自行粘贴 HTTP 链接导入 LX / MusicFree 脚本（不内置、不推荐、不提供任何音源，真实下载与安全提示）
- **统一播放**：队列混排本地与在线曲目，多音源失效自动切换，支持倍速、音质首选与逐级降级、进度/队列恢复
- **全屏播放面板**：左侧大封面+控制、右侧队列/歌词，`IndexedStack` 保活可稳定切换
- **歌词**：本地同名 .lrc/.qrc 优先 + 插件歌词；LRC 逐行 / QRC 逐字 / 翻译双行
- **播放队列**：侧滑面板查看队列、拖拽排序、移除单曲、清空
- **桌面适配**：托盘播放控制、关闭最小化到托盘
- **桌面 UI**：左侧导航 + 全宽内容 + 底部播放条；在线歌单双域名/缓存回退，搜索结果按可播放性稳定分组；浅深主题跟随系统
- **轻量架构**：六层解耦、核心零自有 FFI、接口定死实现可插拔

## 技术栈

Flutter 3.50+ / Dart 3.14+ · **mpv（默认播放引擎）** / audioplayers（回落） · hive_ce · audio_metadata_reader · http · flutter_riverpod · quickjs_engine · window_manager / tray_manager / hotkey_manager / flutter_media_session / desktop_multi_window / desktop_drop

## 快速开始

```bash
# 需要 Flutter 3.50+（Windows 需桌面构建工具链）
flutter pub get
flutter run -d windows        # 或 linux / macos

# 验证
flutter analyze
flutter test
flutter build windows --release
```

## 使用

1. 首次进入「曲库」页，点击右上角「导入目录」选择本地音乐文件夹
2. 扫描完成后可在曲库搜索、按艺人/专辑/流派分类浏览
3. 「在线搜索」内置网易云/QQ/酷我/酷狗/咪咕/B站；要播放在线曲目，去「设置 → 音源管理」点「导入在线源」粘贴 HTTP 链接；本项目不提供任何音源，也可导入本地 JS / YAML
4. 点击曲目加入播放队列，底部播放条支持播放/暂停/切歌/倍速/音量/队列管理；点封面或队列图标唤出全屏播放面板，可切换队列/歌词并调整音质
5. 退出后重开会自动恢复播放队列、当前曲目与进度

## 声明式音源配置示例

```yaml
id: example
name: 示例音源
version: 1.0.0
baseUrl: https://api.example.com
headers: {}
endpoints:
  search:
    path: /search
    params:
      q: "{keyword}"
      page: "{page}"
  playUrl:
    path: /url
    params:
      id: "{track.rawId}"
  lyric:
    path: /lyric
    params:
      id: "{track.rawId}"
mapping:
  list: "$.data.songs[*]"
  track:
    id: "$.id"
    title: "$.name"
    artist: "$.artist[0].name"
    duration: "$.duration"
  url: "$.data.url"
  lyric: "$.lrc"
```

模板变量：`{keyword}` / `{page}` / `{track.id}` / `{track.rawId}` / `{track.title}`。
映射支持 JSONPath 子集：`$.a.b`、`$.a[*].b`、`$.a[0].b`。

## 重要声明

本项目**不内置、不分发任何音源脚本**。社区音源大多为第三方逆向解析，
稳定性与内容合法性由提供者负责，本项目不保证其可用性。请遵守当地法律法规。

## 文档

- `docs/ARCHITECTURE.md`：六层架构、协议接口、验收标准、已知边界

## 音源说明

本项目**不内置、不推荐、不提供任何音源脚本或音源链接**。在线播放需使用者自行导入
LX / MusicFree 脚本或声明式 YAML 配置，来源与合法性由提供者负责。

## 许可证

[MIT](LICENSE) © 2026 lukongping
