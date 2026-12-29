# 找轨迹 · RoadBook

面向徒步和登山的 Flutter 轨迹工具。

只围绕一条轨迹，把「找路线 → 判断路线 → 离线带走 → 按轨迹走完」做完整。不生产攻略内容，不做分享社区，不记录足迹。

当前版本：**1.10.0**（Android 14+，arm64-v8a）

## 设计原则

- **只服务轨迹**：界面上的每个功能都必须直接服务搜索、判断或徒步导航。
- **3 km 内完整信息**：徒步详情页在距离轨迹 3 km 内展示完整信息与回轨指引，超出 3 km 收敛为精简状态。
- **离线优先**：收藏即自动缓存轨迹相关数据，进山没信号也能看、能走。
- **页面分工明确**：轨迹详情页用于「找路线」，徒步详情页用于「正式徒步」。

## 页面与功能

| 页面 | 作用 | 主要能力 |
| --- | --- | --- |
| 首页 | 发现路线 | 定位所在城市并展示热门轨迹；关键词搜索（匿名最多 50 条）；本地 GPX/KML 导入与分享链接打开 |
| 路网页 | 按位置找路线 | 进入自动定位并加载我附近的轨迹；地图选点换一处查看；两段式加载（先列表后折线）、上次结果快照与本地缓存回退；叠加「我的收藏」图层 |
| 轨迹详情页 | 找路线 | 地图、关键数据、海拔剖面、标注点、相册、7 天天气；底部「导航到起点」「导出 GPX」；收藏后自动进入离线缓存 |
| 徒步详情页 | 正式徒步 | 3 km 内完整信息与回轨指引；等高线默认开启、放大后读数加密；降水雷达默认关闭，开启后才运行；海拔剖面常显并与地图联动；方向箭头、拐弯/偏航震动提醒、原路返回、撤回起点/继续终点对比；熄屏与后台持续定位 |
| 收藏页 | 管理收藏 | 查看已收藏的轨迹，进入详情或徒步详情页 |
| 设置页 | 缓存与更新 | 轨迹、照片、底图与等高线、缩略图统计；清理地图/等高线/照片；清空全部缓存；检查更新 |

其他能力：

- **离线包**：包含轨迹详情、海拔、标注点、照片、底图瓦片、等高线与天气快照，最多保留 300 条，超出后淘汰最久未更新的离线包。
- **导出 GPX**：保存到「下载/找轨迹」，导出后提示保存位置并可分享文件。
- **应用内更新**：启动时与设置页从 GitHub Releases 检查新版本并下载安装。
- **匿名只读**：搜索、路网、轨迹详情均免登录匿名访问；搜索最多 50 条（第 6 页站点要求登录时按已到底处理，界面不出现登录引导）。

## 数据来源

当前版本通过两步路 App 原生接口（`helper.2bulu.com`）取数：

- 请求签名、公共参数与字段解析在 `lib/services/bulu_native_api.dart`，应用内数据源适配在 `lib/services/bulu_engine_native.dart`。
- 搜索最多返回 50 条；第 6 页触发站点登录限制时按已到底处理，不向界面抛登录提示。
- 地图使用 `flutter_map` + 高德栅格瓦片（GCJ-02，与两步路坐标对齐）。
- 接口路径与字段兼容逻辑参考了开源项目 [g-dxw/2bulu-track-exporter](https://github.com/g-dxw/2bulu-track-exporter)。

如果两步路改版导致取数失败，优先检查 `lib/services/bulu_native_api.dart` 与 `lib/services/bulu_engine_native.dart`。

## 项目结构

```text
lib/
  main.dart                 应用入口与生命周期
  theme.dart                主题与色板
  models/                   轨迹、标注点、统计模型
  pages/                    首页、路网页、轨迹详情页、徒步详情页、收藏页、设置页
  services/                 数据引擎、缓存与离线包、天气、降水雷达、等高线、定位、指南针、更新
  utils/                    坐标与轨迹计算、GPX、地图导航逻辑、筛选与格式化
  widgets/                  海拔剖面、天气组件、公共 UI 与图标
android/                    Android 原生工程（前台定位服务、传感器通道）
bridge/                     开发期 Web 预览桥接（Edge CDP + Node 服务）
test/                       单元与组件测试
```

## 开发与构建

环境要求：Flutter（Dart `^3.8.1`）、Android SDK（`minSdk 34`）、JDK 17+。

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug

# 正式包（只打 arm64，产物：build/app/outputs/flutter-apk/app-release.apk）
flutter build apk --release --target-platform android-arm64
```

国内网络如果下载 Flutter release 引擎较慢，可在构建前设置：

```bash
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

PowerShell：

```powershell
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
```

## 发布

1. 提升 `pubspec.yaml` 中的 `version`（例如 `1.1.0+2`）。
2. 运行 `flutter analyze`、`flutter test` 与 release 构建。
3. 在 GitHub 创建 `vX.Y.Z` Release，上传 `zhaoguiji-android-X.Y.Z.apk`。
4. 应用内「检查更新」会读取最新 Release 的 APK 资产并提示更新。

发布页：https://github.com/zzxiang007/RoadBook/releases

## Web 预览（开发调试用）

`bridge/` 提供一个可选的 Web 真实数据预览方案：Node 服务托管 Flutter Web 页面，通过 Edge 的 CDP 复用已登录的两步路页面取数，并在内存中缓存结果。

1. 启动带调试端口的 Edge：`--remote-debugging-port=9336 --user-data-dir=.bridge_profile`，并登录两步路。
2. 如修改过 `engine_js.dart`，运行 `node bridge/extract_scripts.mjs` 重新生成 `.bridge_scripts.json`。
3. 执行 `flutter build web --release`，再运行 `node bridge/server.mjs`，打开 `http://127.0.0.1:8097/`。