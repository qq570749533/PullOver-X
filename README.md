# PullOver X

PullOver X：基于 PullOver Pro 的悬浮窗口多任务工具，适配横屏并优化 UI（thin arm64e）

## 基本信息

- 包名：`com.mlgm.pulloverx`
- 当前版本：`2.0.4`
- 架构：`iphoneos-arm64e`
- 依赖：`firmware (>= 15.0), mobilesubstrate, preferenceloader (>= 2.2.3), com.opa334.altlist`
- 构建：GitHub Actions，Intel 免 brew（macos-15-intel）

## 详细说明

基于上游 [PullOver Pro](https://github.com/c1d3rDev/PullOverPro) 的悬浮多任务窗口定制移植版。在 iOS 15+ 上把应用以悬浮卡片形式拉起、切换、停靠，保留上游成熟的把手 / 卡片布局与弹簧动画，并在其上做了双把手、搜索面板、横屏比例等定制。

## 兼容与打包口径

- 系统：iOS 15.0+；机型：iPhone / iPad；方案：Rootless & RootHide。
- Package：`com.mlgm.pulloverx`；Name：PullOver X；架构：`iphoneos-arm64e` 单切片；压缩：xz。
- 依赖：`firmware (>= 15.0)`、`mobilesubstrate`、`preferenceloader (>= 2.2.3)`、`com.opa334.altlist`；与上游 `com.c1d3r.pulloverpro` 冲突 / 替换。

## 定制功能

- **双把手**：上把手调卡片顶部偏移，下把手调面板尺寸百分比；长按激活 + 拖动并行识别，松手回弹。
- **双击把手唤起搜索面板**：支持输入 / 点选；点背景关闭，面板不会卡住。
- **横屏浮窗比例三档**：原始 / 9:16 / 3:4，在 Behavior 分组内切换。
- **收藏 + 最近同时显示**：收藏在前、最近在后，中间一条分隔线；应用列表去翻页，单页平铺全量应用。
- **精简**：去除上游开发者信息 / 致谢 / 头像，移除英文语言包；上游的 Previous/Next 翻页枚举、过渡动画、dwell 悬停导航计时器、页索引 / 代际 / 出页图标成员均已移除，不再带回分页机制。

## 上游同步记录

- **2.0.2**：对齐上游 `mlgm66/PullOver-X` 提交 `bb6b1ad`（2.0.1 之后的一次更新）。内容为外部 URL / 通知横幅拉起的健壮性修复：新增统一的前台来源判定 `POExternalForegroundSource`（含锁屏未解锁时直接放弃路由）、`isHomeScreenActive` 收进 `POApplicationHelper`、`__LaunchOrigin` 为 `BulletinDestinationBanner` 的请求不再拦截、`__DocumentOpen4LS` / `sharingd` 分享文件路径单独放行、路由超时统一为 `POExternalRouteTimeout`（3s）并在完成回调里二次校验代际 / 超时 / 解锁状态；`pinAppWithBundleId` 与 `beginExternalHostedApplication` 增加 `deferOpen:` 参数，外部打开走立即展开、QuickSwitch 与搜索面板选中仍保持 0.3s 延迟展开。双把手、双击搜索面板、横屏三档比例、收藏 + 最近同显、去翻页等定制逻辑均保留。

## 设置项（与首选项面板一致）

| 分组 | 设置项 |
| --- | --- |
| 总开关 | Enable（启用） |
| QuickSwitch | 收藏应用选择、重置使用计数 |
| Appearance | 截图时隐藏把手、隐藏 QuickSwitch 标签、固定把手（禁止上下拖动）、把手大小、把手隐藏比例、应用图标大小、把手不透明度、卡片尺寸预设、卡片圆角、顶部内边距、面板尺寸百分比、显示调整按钮、按钮上下偏移、背景压暗 |
| Behavior | 横屏行为、竖屏窗口比例、触感反馈、声音反馈、键盘避让、横屏键盘放大、URL 路由、URL 路由白名单 |
| Handle | 把手激活守卫、闲置自动收成把手、停留时间 |
| Reset | 重置全部设置 |

## 工程结构

```
Overlay/            # 悬浮卡片视图：POHandle 双把手、PullOverViewController、POXWindow
QuickSwitch/        # 应用切换：QuickSwitchTableView（收藏/最近分组）、横屏横条视图、拖拽协调器
Preferences/        # 首选项面板：控制器、收藏选择器、搜索面板、白名单控制器、步进单元格
Shared/             # 偏好读取、收藏/最近缓存、应用信息
SceneHosting/       # 场景托管
Activation/ Camera/ SpringBoard/ PrivateInterfaces/  # 激活 / 相机 / SpringBoard 挂钩 / 私有接口
control             # 包元数据
Makefile            # theos 工程
ci-build.sh         # CI 打包脚本
```

## 本地编译（需 macOS / Xcode 或完整 theos 工具链）

```bash
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide THEOS_PLATFORM_DEB_COMPRESSION_TYPE=xz
```

## License

基于上游 GNU General Public License v3.0，见 [LICENSE](LICENSE)。
