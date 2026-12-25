# RoadBook 项目约定

Flutter Android 徒步轨迹工具「找轨迹」。所有改动围绕单条轨迹的搜索、判断、离线与查看展开，详细交互口径见 `.workbuddy/memory/MEMORY.md`。

## 开发约束

- 只做用户明确要求或已确认清单内的改动，不自创功能、不顺手改交互。
- 界面上每个功能必须直接服务轨迹核心；次要信息不要比轨迹、关键数据、海拔剖面更抢眼。
- 整体保持浅色明亮设计，沿用现有设计令牌与组件；底图使用高德原版，不套全局滤镜。
- 匿名只读模式可用，不新增登录入口或登录引导。
- 轨迹线为无描边细实线，禁止白描边/阴影；操作入口、方向箭头等样式遵循 `MEMORY.md` 中已定口径。
- 界面禁止「距离我多远」：任何页面、面板、地图浮层、卡片都不得展示「距你 xx km」「距离我 xx」等个人距离信息，后续任何改进也不得再加入此功能或换皮出现。
- 字号以可识别性优先，不得为美观或塞进一行牺牲文字大小。全应用最小字号 12sp（仅徽标、角标、地图标注可用），常规辅助/元信息 ≥13sp，正文 ≥14sp；禁止用 `FittedBox` / `Transform` 等缩放把文字压到 12 以下，放不下就换行或删减信息。
- 代码注释只保留必要 JSDoc；不引入与当前任务无关的依赖。
- 提交前必须自验：`flutter test` 全过；`flutter analyze lib test` 不得出现 error/warning（既有 info 不算失败）。**每次发版必须运行完整测试套件（`flutter test` 全量，不得只跑改动相关用例）**。
- 未经用户说「提交」不 commit/tag；「提交」「推送」「发布」各自按授权执行。
- 每次用户纠正的约定写入 `.workbuddy/memory/MEMORY.md`，避免重复试错。

## 本机环境

- 项目目录：`D:\MyApp\RoadBook`
- Flutter：`D:\App\Flutter\bin\flutter.bat`
- Android SDK / adb：`D:\AndroidSdk`、`D:\AndroidSdk\platform-tools\adb.exe`
- 模拟器 AVD：`RoadBook`，启动器 `D:\AndroidSdk\emulator\emulator.exe`
- 构建环境变量（每次构建都必须设置）：

```powershell
$env:FLUTTER_STORAGE_BASE_URL='https://storage.flutter-io.cn'
$env:TMP='D:\rb_tmp'
$env:TEMP='D:\rb_tmp'
$env:GRADLE_USER_HOME='D:\AndroidGradle'
```

- 构建前关闭模拟器，避免与 Gradle 抢内存：

```powershell
& 'D:\AndroidSdk\platform-tools\adb.exe' emu kill
```

- Debug 构建：`flutter build apk --debug`，产物 `build\app\outputs\flutter-apk\app-debug.apk`。
- 不要前台 `flutter run`；用构建 + `adb install -r` + `am start -n com.roadbook.roadbook/.MainActivity` 验证。

## 版本号口径

- 修复/补丁版本（patch）：`1.x.y`，构建号 `+N` 加 1；只含修复与小打磨。
- 小版本（minor）：`1.x.0`。
- 大版本（major）：`2.0.0`。
- 用户说「补丁/修复版本」= patch，「小版本」= minor，「大版本」= major。
- 发版同时更新 `pubspec.yaml` 的 `version` 和 `README.md` 的「当前版本」。

## 发版固定流程

严格按顺序执行，不要临场发挥或省略参数：

1. **提交功能改动**：确认工作区只含本次改动，先提交功能代码。
2. **升版本并单独提交**：修改 `pubspec.yaml`（如 `1.6.1+10` → `1.6.2+11`）和 `README.md`，提交 `chore(release): 发布 X.Y.Z`。
3. **测试与检查**：每次发版必须运行完整测试套件 `flutter test` 全量并通过，不得只跑改动相关用例；`flutter analyze lib test` 无 error/warning。
4. **构建 arm64 release 包**（管理员/完全访问 PowerShell）：

```powershell
Set-Location 'D:\MyApp\RoadBook'
& 'D:\AndroidSdk\platform-tools\adb.exe' emu kill
$env:GRADLE_USER_HOME='D:\AndroidGradle'
& '.\android\gradlew.bat' --stop
$env:FLUTTER_STORAGE_BASE_URL='https://storage.flutter-io.cn'
$env:TMP='D:\rb_tmp'; $env:TEMP='D:\rb_tmp'
& 'D:\App\Flutter\bin\flutter.bat' build apk --release --target-platform android-arm64 --no-pub *> 'D:\rb_tmp\build_release_XYZ.log'
```

- **`--target-platform android-arm64` 必带**：不带会打出三 ABI 约 25MB 的包；正确产物约 9.4–9.8MB。
- **构建前必须关模拟器并执行 `gradlew --stop`**：否则 Gradle 可能被拖到 10–15 分钟；清理后本机实测约 3 分钟（171s）。
- 校验产物：大小约 9.8MB；`lib/arm64-v8a/` 含 `libapp.so` + `libflutter.so`，其余 ABI 只有 jni 小库。
5. **归档安装包**：复制 `build\app\outputs\flutter-apk\app-release.apk` 为 `D:\MyApp\RoadBook\dist\zhaoguiji-android-X.Y.Z.apk`，计算 SHA-256 与字节数。
6. **写发布说明**：`D:\rb_tmp\release_notes_XYZ.md`，参照 `release_notes_161.md`：标题「找轨迹 vX.Y.Z。」+「主要更新」+「安装说明（仅 arm64-v8a、Android 14+）」。
7. **打 tag 并推送**：

```powershell
git tag -a vX.Y.Z -m "vX.Y.Z"
$env:GIT_ASKPASS='D:\rb_tmp\gh_askpass.cmd'
git -c credential.helper= push origin main vX.Y.Z
```

8. **创建 GitHub Release**（`origin` 是 ghproxy 地址，`gh` 必须显式 `-R`）：

```powershell
& 'C:\Program Files\GitHub CLI\gh.exe' -R zzxiang007/RoadBook release create vX.Y.Z `
  'D:\MyApp\RoadBook\dist\zhaoguiji-android-X.Y.Z.apk' `
  --title '找轨迹 vX.Y.Z' --notes-file 'D:\rb_tmp\release_notes_XYZ.md' --latest
```

9. **发布后核对**：`gh -R zzxiang007/RoadBook release view vX.Y.Z --json tagName,isDraft,isPrerelease,url,assets`，确认 tag、APK 名称、大小、SHA-256 与本地产物一致。