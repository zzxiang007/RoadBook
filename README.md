<p align="center">
  <img src="assets/logo.png" alt="找轨迹 Logo" width="112">
</p>

<h1 align="center">找轨迹</h1>

<p align="center">面向徒步与登山的 Android 轨迹工具：找路线 → 判断路线 → 离线带走 → 按轨迹走完。</p>

<p align="center">
  <a href="https://github.com/zzxiang007/RoadBook/releases/latest">
    <img src="https://img.shields.io/github/v/release/zzxiang007/RoadBook?display_name=tag&label=release&color=2E8B57" alt="最新版本">
  </a>
  <img src="https://img.shields.io/badge/platform-Android%2014%2B-2E8B57" alt="支持平台">
  <img src="https://img.shields.io/badge/ABI-arm64--v8a-2E8B57" alt="支持 ABI">
</p>

当前版本：**1.14.0**（Android 14+，arm64-v8a）。下载最新安装包：[GitHub Releases](https://github.com/zzxiang007/RoadBook/releases/latest)。

## 目录

- [项目简介](#项目简介)
- [页面与流程](#页面与流程)
- [功能亮点](#功能亮点)
- [下载安装](#下载安装)
- [技术栈](#技术栈)
- [项目结构](#项目结构)
- [数据来源](#数据来源)
- [本地开发](#本地开发)
- [构建与发布](#构建与发布)
- [Web 预览（开发调试）](#web-预览开发调试)
- [常见问题](#常见问题)
- [声明与致谢](#声明与致谢)

## 项目简介

找轨迹是一款只围绕「一条轨迹」设计的 Flutter Android 应用，专注于徒步、登山场景下的路线查找、判断与导航。

它不生产攻略内容，不做分享社区，也不记录个人足迹；所有功能都直接服务于同一件事：**找到一条合适的轨迹，判断它是否适合自己，离线带走，并安全走完。**

- **只服务轨迹**：界面上的每个功能都必须直接服务搜索、判断或徒步导航。
- **3 km 内完整信息**：徒步详情页在距离轨迹 3 km 内展示完整信息与回轨指引，超出 3 km 收敛为精简状态。
- **离线优先**：收藏即自动缓存轨迹相关数据，进山没信号也能看、能走。
- **页面分工明确**：轨迹详情页用于「找路线」，徒步详情页用于「正式徒步」。

## 页面与流程

| 页面 | 作用 | 主要能力 |
| --- | --- | --- |
| 首页 | 发现路线 | 定位所在城市并展示热门轨迹；关键词搜索（匿名最多 50 条）；按里程、时长、强度筛选，按热度、最近记录、距离、爬升排序；本地 GPX/KML 导入与分享链接打开 |
| 路网 | 按位置找路线 | 进入自动定位并加载我附近的轨迹；地图选点换一处查看；两段式加载（先列表后折线）、上次结果快照与本地缓存回退；叠加「我的收藏」图层 |
| 轨迹详情页 | 判断路线 | 地图、关键数据、海拔剖面、标注点（分类图标，可按类别筛选）、3D 地形预览、相册、出发计划（出发/到达/最晚出发与起点 7 天天气）；海拔剖面与地图联动；支持坡度着色与一键反向轨迹；长按取点（WGS-84 坐标 / 海拔 / 轨迹关系、复制、测距）；底图可切卫星影像、叠加山体阴影；底部「导航到起点」「导出 GPX」；收藏后自动进入离线缓存 |
| 徒步详情页 | 正式徒步 | 3 km 内完整信息与回轨指引；等高线默认开启、放大后读数加密；降水雷达默认关闭，开启后才运行；卫星影像、山体阴影、标注点分类筛选、3D 地形与测距工具；海拔剖面常显并与地图联动；方向箭头、拐弯/偏航提醒、标注点打卡、公里牌、语音播报、原路返回、撤回起点/继续终点对比；熄屏与后台持续定位 |
| 收藏页 | 管理收藏 | 查看已收藏的轨迹，进入详情或徒步详情页；选择两条收藏轨迹进行路线预览与海拔剖面对比 |
| 设置页 | 偏好、缓存与更新 | 出行偏好（步行节奏）置顶；查看轨迹、照片、底图、等高线、缩略图等缓存占用并分项清理；清空全部缓存；检查更新 |

## 功能亮点

### 路线判断与地形

- **标注点分类**：按名称与描述识别水源、营地、山峰、岔路、停车、厕所、补给、观景、亭庙、村落、车站等类别，地图显示分类图标并可多选筛选。
- **3D 地形预览**：复用等高线高程瓦片在本地构建地形网格，可单指旋转、双指缩放查看地形与轨迹，已缓存区域可离线使用。

### 离线与数据

- **离线包**：包含轨迹详情、海拔、标注点、照片、底图瓦片、等高线、起点天气快照与本地山体阴影；最多保留 300 条，超出后淘汰最久未更新的离线包。
- **导出 GPX**：保存到「下载/找轨迹」，导出后提示保存位置并可分享文件。
- **轨迹导入**：支持本地 GPX/KML 文件与两步路分享链接，解析后直接进入详情页。
- **徒步过滤**：只保留徒步、步行、登山、爬山、穿越类轨迹，剔除驾车、骑行、水上、飞行等类型，以及异常里程和 GPS 漂移数据。

### 界面与性能

- 采用浅色明亮设计，界面只保留直接服务当前任务的信息，优先保证地图、轨迹与关键数据的可读性。
- 海拔剖面与地图共用色阶；徒步页紧凑剖面直接以橙色、绿色标出最高点与最低点。
- 控制常驻动画的时长与帧率，地图折线按缩放级别简化；路网缓存使用分块异步编码并串行落盘，避免阻塞主线程。
- 交互与视觉约定详见 `AGENTS.md` 与 `.workbuddy/memory/MEMORY.md`。

### 应用内更新

- 启动时（6 小时内最多检查一次）与设置页可从 GitHub Releases 检查新版本，应用内下载 APK 并调起系统安装器。
- 下载地址优先使用 GitHub 直链，失败后依次回退到国内可访问的镜像；下载完成后校验文件大小与 SHA-256 摘要。

## 下载安装

前往 [GitHub Releases](https://github.com/zzxiang007/RoadBook/releases/latest) 下载最新 APK（文件名为 `zhaoguiji-android-X.Y.Z.apk`）。

- 支持系统：Android 14 及以上
- 支持架构：arm64-v8a
- 已安装旧版本的用户可直接覆盖升级，也可在应用内通过「设置 → 检查更新」升级
- 每个版本的更新说明与 APK SHA-256 见对应 Release 页面

## 技术栈

- **框架**：Flutter，Dart `^3.8.1`；Android 原生层使用 Kotlin，承载前台定位服务、传感器与语音通道。
- **地图与轨迹**：`flutter_map` + `latlong2`，底图使用高德栅格瓦片（GCJ-02，与两步路坐标对齐）。
- **本地存储**：`shared_preferences` + 本地 JSON 文件缓存，覆盖轨迹详情、路网、搜索、底图瓦片、照片与缩略图等。
- **定位与设备能力**：`geolocator` + 原生 Android 前台定位/传感器通道，支持熄屏与后台持续定位、方向、震动提醒与语音播报。
- **网络与数据**：`http`、`crypto`；两步路原生接口、Open-Meteo 天气、LibreWXR / RainViewer 雷达、AWS Terrain Tiles 等高线与本地山体阴影。

## 项目结构

```text
找轨迹/
├── lib/
│   ├── main.dart                  应用入口与生命周期
│   ├── theme.dart                 主题、色板与排版令牌
│   ├── models/                    轨迹、标注点与统计模型
│   ├── pages/
│   │   ├── home_page.dart         首页（发现与搜索）
│   │   ├── nearby_map_page.dart   路网（按位置找路线）
│   │   ├── track_detail_page.dart 轨迹详情页
│   │   ├── track_detail/          徒步详情、地图面板、图层与详情卡片
│   │   ├── favorites_page.dart    收藏与双轨迹对比入口
│   │   ├── track_compare_page.dart 路线对比
│   │   └── cache_page.dart        设置（出行偏好、缓存与更新）
│   ├── services/                  取数引擎、缓存与离线包、天气、雷达、等高线、定位、指南针、更新
│   ├── utils/                     坐标与轨迹计算、GPX、坡度、日落、徒步提示、筛选与格式化
│   └── widgets/                   海拔剖面、天气组件、路线卡片、公共 UI 与图标
├── android/                       Android 原生工程（Kotlin 前台定位服务与平台通道）
├── assets/                        应用图标
├── bridge/                        开发期 Web 预览桥接（Edge CDP + Node 服务）
├── test/                          单元与组件测试
├── tool/                          开发辅助脚本（模拟器启动、性能基准）
└── web/                           Flutter Web 壳
```

## 数据来源

| 类型 | 来源 | 说明 |
| --- | --- | --- |
| 轨迹数据 | 两步路 App 原生接口（`helper.2bulu.com`） | 非官方接口；请求签名、公共参数与字段解析在 `lib/services/bulu_native_api.dart`，应用内数据源适配在 `lib/services/bulu_engine_native.dart` |
| 地图底图 | 高德栅格瓦片 | 坐标系 GCJ-02，与两步路轨迹对齐；标准底图外支持卫星影像（影像 + 路网注记两层叠加，在线加载、浏览即缓存） |
| 等高线 | AWS Terrain Tiles（Terrarium） | 供徒步页等高线与本地生成的山体阴影使用，支持离线缓存 |
| 天气 | Open-Meteo | 免费、无需 API Key；缓存优先，过期缓存兜底 |
| 降水雷达 | LibreWXR / RainViewer | 优先 LibreWXR，失败时回退 RainViewer |

- 搜索最多返回 50 条；第 6 页触发站点登录限制时按已到底处理，不向界面抛登录提示。
- 接口路径与字段兼容逻辑参考了开源项目 [g-dxw/2bulu-track-exporter](https://github.com/g-dxw/2bulu-track-exporter)。
- 如果两步路改版导致取数失败，优先检查 `lib/services/bulu_native_api.dart` 与 `lib/services/bulu_engine_native.dart`。

## 本地开发

### 环境要求

- Flutter（Dart SDK `^3.8.1`）
- Android SDK（`minSdk 34`，即 Android 14）
- JDK 17+
- Android 14+ 真机或模拟器（arm64-v8a）

### 常用命令

```bash
flutter pub get
flutter analyze lib test
flutter test
flutter build apk --debug
```

Debug 包产物：`build/app/outputs/flutter-apk/app-debug.apk`。

### 正式包

```bash
flutter build apk --release --target-platform android-arm64
```

产物：`build/app/outputs/flutter-apk/app-release.apk`（仅 arm64-v8a，约 9.4–9.8 MB）。`--target-platform android-arm64` 不可省略，否则会打出包含多余 ABI 的更大安装包。

### 国内网络镜像

如果下载 Flutter release 引擎较慢，可在构建前设置镜像。

Bash：

```bash
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

PowerShell：

```powershell
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
```

## 构建与发布

版本号采用 `主版本.次版本.补丁+构建号`：

- 补丁版本：`1.x.y`，构建号 `+N` 加 1，只含修复与小打磨
- 小版本：`1.x.0`
- 大版本：`2.0.0`

发布步骤：

1. 更新 `pubspec.yaml` 的 `version` 与 README 中的当前版本。
2. 运行完整 `flutter test` 与 `flutter analyze lib test`（不得出现 error/warning）。
3. 构建 arm64 release APK，归档为 `dist/zhaoguiji-android-X.Y.Z.apk` 并计算 SHA-256。
4. 创建 `vX.Y.Z` tag 并推送，在 GitHub Releases 上传 APK 与发布说明。
5. 应用内「检查更新」会读取最新 Release 的 APK 资产并提示升级。

发布页：[GitHub Releases](https://github.com/zzxiang007/RoadBook/releases)

## Web 预览（开发调试）

`bridge/` 提供一个可选的 Web 真实数据预览方案：Node 服务托管 Flutter Web 页面，通过 Edge 的 CDP 复用已登录的两步路页面取数，并在内存中缓存结果。

1. 启动带调试端口的 Edge：`--remote-debugging-port=9336 --user-data-dir=.bridge_profile`，并登录两步路。
2. 如修改过 `engine_js.dart`，运行 `node bridge/extract_scripts.mjs` 重新生成 `.bridge_scripts.json`。
3. 执行 `flutter build web --release`，再运行 `node bridge/server.mjs`，打开 `http://127.0.0.1:8097/`。

## 常见问题

**支持哪些设备？**

当前正式安装包只支持 Android 14 及以上、arm64-v8a 设备；其他系统与架构未适配。

**为什么搜索最多 50 条？**

两步路匿名访问最多返回 50 条；第 6 页触发站点登录限制时按已到底处理，界面不会出现登录引导或登录入口。

**为什么定位离轨迹较远时信息变少？**

徒步详情页在距离轨迹 3 km 内展示完整信息与回轨指引；超出 3 km 自动收敛为精简状态，减少无关信息干扰。

**离线缓存如何清理？**

收藏轨迹会自动缓存离线包，最多保留 300 条，超出后淘汰最久未更新的数据。可在「设置 → 缓存管理」查看占用、分项清理或清空全部缓存。

**应用内更新失败怎么办？**

应用会依次尝试 GitHub 直链与国内镜像；仍失败时可直接前往 [GitHub Releases](https://github.com/zzxiang007/RoadBook/releases/latest) 手动下载 APK 覆盖安装。

**轨迹或路网加载失败？**

通常是上游接口调整或网络不可用。可先切换网络重试；开发排查优先检查 `lib/services/bulu_native_api.dart` 与 `lib/services/bulu_engine_native.dart`。

## 声明与致谢

- 本项目为个人自用工具，与两步路官方无关；轨迹数据的版权归原平台及上传者所有，请遵守来源站点条款，勿用于商业分发或批量抓取。
- 地图底图 © 高德地图；天气数据来自 Open-Meteo；降水雷达数据来自 LibreWXR / RainViewer；等高线数据来自 AWS Terrain Tiles。
- 两步路接口路径与字段兼容逻辑参考了 [g-dxw/2bulu-track-exporter](https://github.com/g-dxw/2bulu-track-exporter)，感谢原作者。
- 问题反馈：[GitHub Issues](https://github.com/zzxiang007/RoadBook/issues)。
- 许可证：本仓库暂未附带开源许可证文件，默认保留所有权利；如需复用代码请先联系作者。
