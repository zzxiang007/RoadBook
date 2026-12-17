# 找轨迹 · 徒步登山轨迹查看器（个人自用）

一个 Flutter 写的轻量客户端：搜索两步路（2bulu.com）上的徒步/登山轨迹，点开即可在高德底图上查看轨迹线、海拔剖面与标注点。只保留“搜索 → 详情”一条主线。

## 功能

- 关键词搜索两步路轨迹；首页自动定位所在城市并展示“城市+徒步”的热门轨迹（按下载量排序），城市可手动切换
- **登录入口**：首页右上角显示登录状态；Web 预览点击后在 Edge 打开登录页并自动检测登录结果，Android 端在应用内打开可交互登录页
- **地图选点**：首页点“地图选点”，在高德底图上点任意位置，自动列出附近轨迹并叠出轨迹线
- 轨迹详情：高德底图 + 轨迹线 + 起终点 + 标注点 + 统计（距离、用时、配速、累计爬升/下降、最高/最低海拔）+ 海拔剖面图（Y 轴海拔刻度、X 轴距离刻度、可叠加我的位置）
- **我在这里**：详情页可“定位一次”或“持续跟踪”，把 GPS 位置（WGS-84→GCJ-02 校正）投影到轨迹上，实时显示已走距离、剩余距离、进度与偏离距离，并在地图和剖面图上标出我的位置。Web 预览无 GPS 时会明确提示，不使用假数据；需在 Android 真机（已声明定位权限）使用

## 数据是怎么来的（重要）

两步路网页端有 WAF（JS 挑战）和响应加密，纯 HTTP 客户端直接请求会得到 `468` 或“系统异常”。本项目**不逆向加密接口**，而是：

1. App 里常驻一个不可见的 WebView（`lib/main.dart` 的离屏宿主），让它像真实浏览器一样加载两步路页面：先通过安全检测，再带着登录 Cookie 执行页面自己的 JS；
2. 搜索：加载 `https://www.2bulu.com/track/search-<双重 URL 编码的关键词>.htm`，注入脚本（`lib/services/engine_js.dart`）从渲染后的 DOM 里抽出轨迹卡片；
3. 详情：加载轨迹详情页，复用页面自带的 `window.request` 封装（它负责签名与响应解密）请求
   - `/track/get_track_positions_list.htm`
   - `/track/get_track_marker_list_new.htm`
   再把规整后的 JSON 回传给 Flutter；
3a. 地图选点：加载 `/track/track_nearby_map.htm?lng=..&lat=..`，复用页面请求封装调用
   - `/track/find_around_track_list.htm`（返回附近列表 HTML）
   - `/track/get_around_track_positions_list.htm`（返回各条轨迹线）
   解析后一次性回传；
4. Flutter 侧用 `flutter_map` + 高德栅格瓦片（GCJ-02，与两步路坐标天然对齐）绘制轨迹。

> 接口路径与字段兼容逻辑参考了开源用户脚本 [g-dxw/2bulu-track-exporter](https://github.com/g-dxw/2bulu-track-exporter)（v1.8.1）的做法。
> 如果两步路改版导致取数失败，优先检查 `lib/services/engine_js.dart` 里的脚本。

## 两种运行方式

### A. 本机真实预览（推荐先看这个）

电脑上看到的就是**两步路实时返回的真实数据**，不是演示数据。三个进程协同：

```bash
# 终端 1：启动带登录态的浏览器（首次会打开两步路登录页，请自己登录一次）
#   user-data-dir 固定为 .bridge_profile，登录态会保留
"/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" \
  --user-data-dir="D:\MyApp\RoadBook\.bridge_profile" \
  --remote-debugging-port=9336 --no-first-run --no-default-browser-check \
  --new-window "https://www.2bulu.com/login.htm"

# 终端 2：启动桥接服务（同时托管 Web 页面与 /api 真实取数接口）
node bridge/server.mjs

# 浏览器打开：http://127.0.0.1:8097/
```

- 桥接服务用 CDP 在已登录会话里执行 `engine_js.dart` 导出的真实脚本，返回搜索、详情、附近轨迹数据：**常驻复用同一个工作标签页**（不再每次请求新建/关闭），内部按“内存缓存 + 并发请求合并（单飞）”处理，搜索/详情/附近只真正取数一次；静态资源与接口响应均启用 **gzip、ETag/304 与 Cache-Control**，页面资源本地化（不依赖外网 CDN）。
- 接口自检：`http://127.0.0.1:8097/api/status?fast=1`（`cdp:true, logged:true, username:...` 表示会话就绪，约 100–150ms 返回）。
- 两步路 WAF 对“正在被调试”的浏览器会下发人机验证页：若本机调试窗口出现验证提示，需在可见的 Edge 窗口中手动完成验证后再用；Android 端走离屏 WebView，不涉及 CDP。
- 密钥矩阵见 `.bridge_scripts.json`（由 `engine_js.dart` 抽取，服务启动时需要）。修改取数脚本后需重新抽取并重启服务。
- 登录态只存在 `.bridge_profile` 浏览器配置里，账号密码不写入项目文件。注意：`token`/`utoken` 是会话级 Cookie，**关闭 Edge 后会失效**，下次启动需重新登录一次（用 App 右上角登录按钮或上面的登录页地址）。搜索、城市热门、地图选点不需要登录，只有查看轨迹详情需要。

**首页自动城市热门**：启动后自动用浏览器内高德 IP 定位取所在城市（无需授权），加载“城市+徒步”的真实结果并按下载量排序；点击“XX热门”按钮可手动切换到任意城市（例如“深圳”）。定位失败时回退武汉。对应接口 `/api/city`。
**登录入口**：首页右上角按钮显示当前登录状态；Web 预览点击后在 Edge 打开两步路登录页，登录回来点“刷新状态”；Android 端点击后在应用内打开可交互登录页，登录成功自动返回。

### B. Android 真机包

1. 安装 APK：`dist/找轨迹-arm64-release.apk`（arm64；构建产物另存于 `build/app/outputs/flutter-apk/app-release.apk`）
2. 直接输入关键词就能搜（搜索不要求登录）。
3. 第一次点开轨迹会提示“需要先登录两步路”，点**去登录并查看**，在应用内打开的两步路官网页面里登录；登录成功后会自动返回并加载该轨迹。之后无需重复登录，直到 Cookie 过期。
4. 登录只在你的手机本机进行，账号密码只提交给两步路官网。

> **登录是硬性要求**：实测未登录状态下 `/track/get_track_positions_list.htm` 返回加密空壳（解密后为空），接口层强制登录，无法绕过。搜索与地图选点免登录。

## 目录结构

```
lib/
  main.dart                     应用入口 + 离屏 WebView 宿主
  theme.dart                    主题与色板
  models/track_models.dart      搜索结果、轨迹点、标注点、统计模型（含紧凑 JSON 缓存序列化）
  services/
    bulu_data_source.dart       数据源抽象
    bulu_engine_webview.dart    真机：WebView 数据引擎（安全检测 / 登录态 / 自适应轮询 / 快速失败）
    engine_js.dart              注入两步路页面执行的真实取数脚本
    bulu_engine_demo.dart       演示数据源（留档备用，默认已不启用）
    bulu_engine_bridge.dart     Web 真实预览：通过本机桥接服务读取两步路实时数据
    cached_bulu_engine.dart     缓存装饰器：内存 + 持久化缓存、并发请求合并、登录态/城市缓存
    search_cache.dart           搜索分页与城市缓存（内存 24 页 LRU + 持久化 3 天、45 秒新鲜期）
    detail_cache.dart           轨迹详情缓存（内存 + 持久化 12 条、7 天过期）
    weather_service.dart        天气查询（6 小时缓存）
    error_sanitizer.dart        错误信息清洗（加密空壳/HTML/乱码/堆栈 → 可读中文）
    location_service.dart       GPS 定位封装（一次性定位 + 持续跟踪，含权限处理）
    engine_factory*.dart        按平台选择数据源（条件导入）
  pages/
    home_page.dart              搜索首页（缓存优先秒开、请求序号防过期、加载更多重试）
    nearby_map_page.dart        地图选点与附近轨迹列表
    track_detail_page.dart      轨迹详情（地图 / 统计 / 海拔 / 标注点，几何只算一次）
    login_page.dart             应用内两步路登录页
  widgets/
    track_card.dart             搜索结果卡片
    elevation_chart.dart        海拔剖面图（CustomPainter，采样/统计按 points 身份缓存）
  utils/
    formatters.dart             格式化工具
    geo.dart                    WGS84→GCJ02 转换、累计距离 Expando 缓存、局部平面投影、二分查找
bridge/
  server.mjs                    本机桥接服务：静态资源 gzip/ETag + 常驻 CDP 工作页 + 内存缓存 + 单飞
  extract_scripts.mjs           从 engine_js.dart 抽取脚本生成 .bridge_scripts.json
test/
  cache_test.dart               缓存装饰器、序列化、错误清洗单元测试
  models_test.dart              模型与统计逻辑单元测试
  geo_test.dart                 坐标转换与轨迹投影单元测试
  weather_test.dart             天气码映射与展示单元测试
```

## 开发

```bash
flutter pub get
flutter analyze
flutter test

# Android 真机包（本机 JAVA_HOME 需指向 JDK 17+；只打 arm64 可避免下载其它 ABI 的 Flutter 引擎）
flutter build apk --release --target-platform android-arm64
# 产物：build/app/outputs/flutter-apk/app-release.apk（已另存一份到 dist/找轨迹-arm64-release.apk）

# Web 真实预览：构建产物由 bridge/server.mjs 托管（不要用普通静态服务器，否则 /api 不可用）
flutter build web --release && node bridge/server.mjs   # 打开 http://127.0.0.1:8097/
```
