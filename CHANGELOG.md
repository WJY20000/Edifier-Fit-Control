# 更新记录

## 0.9.0 — 2027-01-01

### 中文更新说明

#### 视觉重构：Liquid Glass 26 光学玻璃体系
- **全新 Liquid Glass 26 着色器**：参考 AuraPlayer（Liquid Glass 26 / Kyant0 Backdrop）光学模型重写 `shaders/glass_pane.frag` 与 `shaders/dock_lens.frag`，引入 `1.5×` 扩展圆角梯度法线、`circleMap` 凹面棱镜折射、四角渐变光学色散、鲜活度提亮（vibrancy）以及 45° 双瓣镜面高光描边，移除廉价全周彩虹霓虹边。
- **明暗双主题通透度与可读性校准**：优化底部胶囊导航栏（`GlassBlur.bar = 8`）、卡片与主视觉头图的磨砂/染色比例及着色器兜底样式，确保滚动到密集控件上方时文字与图标依然清晰易读。
- **修复悬浮胶囊拖拽物理与视觉反馈**：修复向左滑动时透镜被反向压缩的不对称形变问题（改为按速度绝对值对称拉伸），补全 `onHorizontalDragCancel` 手势取消恢复与边界钳位，拖拽时实时高亮透镜下方目标项。

#### 显存与性能深度优化
- **空闲 0% GPU/显存抖动**：移除 `GlassBackdrop` 后台常驻 200ms（5 FPS）无限动画循环，静止时不再持续触发背景与内容区同步截图和整屏玻璃重绘。
- **背景显存占用降低 >95%**：`GlassCapture` 新增 `maxTextureDimension` 分辨率上限（背景离屏纹理封顶 320px，4K 屏幕下从 ~8MB/张降至 ~230KB）；内容区截图像素比封顶 `1.25x`，底部透镜采集缩放改为动态 `1.5x–2.5x` 并合并为单防抖定时器。
- **片元着色器提速 4–8×**：`glass_pane.frag` 从最高 96 次纹理采样/像素精简为 9-tap Vogel 磨砂 + 4-tap 边角色散采样；无折射/磨砂需求的列表项（如扫描页）按需跳过着色器实例分配。
- **消除高频无效重建**：静态缓存 `FitTheme.light` / `FitTheme.dark`，隔离 `FitApp` 监听范围（仅在主题/语言/退出状态变化时重建），并对 BLE 扫描回调增加 150ms 节流。

#### 启动提速与交互体验
- **首帧即显主菜单**：移除阻塞启动页等待框，主界面与导航菜单在首帧直接渲染；`main()` 阶段并行预热两套着色器；主内容区改为按需懒挂载分页，首帧仅构建当前设备页。
- **非阻塞快速自动重连**：自动重连推迟至首帧渲染后执行，新增静默权限/蓝牙预检（`canAutoReconnect`）并将盲等超时从 ~80s 缩短至 ~12s；连接中状态页新增「取消重连」与「去扫描页」快捷操作。

#### 图标居中与排版修复
- **全应用图标严格居中**：修复 `GlassChipSurface` 内部 `Stack` 默认左上角对齐导致全部选项卡片图标偏心的根因；同步校正 `OptionTile`、`SectionCard`、`CollapsibleSection`、`HeadphonesArt`、扫描列表、品牌标识与单实例提示页图标的几何居中。
- **修复多处窄屏布局缺陷**：修复窄屏下实验室页底部「重新读取控制项」操作栏被悬浮导航栏遮挡的问题；修复设置页窄屏文本溢出（66px）及目标 MAC 输入框未同步外部状态变更的问题。

#### 稳定性、BLE 协议与自动化发布
- **连接抢占与并发安全**：引入连接代次（`_connectEpoch`）与手动抢占机制，手动点击连接可立刻中止进行中的自动重连；`Session` 补全 `_disposed` 保护与 `refreshBattery` / `rename` / `powerOff` 串行队列化。
- **协商提速与失败校验**：`EdifierEngine._negotiate()` 优先读取降噪与音效等交互状态，再读取设备标识；修复 `setAmbientLevel` 与 `setLdac` 在完全无响应时误报成功的缺陷。
- **资源安全与自动化 CI**：修复离屏 `ui.Image` 释放竞态与退出流程重入问题；新增真实着色器渲染测试与 UI 回归测试；新增 GitHub Actions 自动发版工作流（`.github/workflows/release.yml`）。

---

### English Release Notes

#### Visual Redesign: Liquid Glass 26 Optical System
- **Rewritten Liquid Glass 26 Shaders**: Rebuilt `shaders/glass_pane.frag` and `shaders/dock_lens.frag` based on the AuraPlayer Liquid Glass 26 / Kyant0 Backdrop optical model — featuring `1.5×` expanded-corner smooth surface normals, `circleMap` concave bevel refraction, corner-modulated chromatic dispersion, vibrancy boost, and crisp 45° twin-lobe specular rims while removing artificial full-perimeter rainbow borders.
- **Balanced Light & Dark Legibility**: Tuned frosted blur (`GlassBlur.bar = 8`), tint opacity, and fallback surfaces across cards, hero header, and floating dock so text and controls remain legible over scrolled content.
- **Fixed Floating Dock Lens Physics**: Fixed asymmetric swipe deformation (now stretches symmetrically using `velocity.abs()`), added `onHorizontalDragCancel` recovery and capsule bounds clamping, and enabled live accent highlighting under the sliding lens.

#### VRAM & GPU/CPU Performance
- **Zero Idle GPU / VRAM Churn**: Eliminated the infinite 200ms (5 FPS) `GlassBackdrop` animation loop that continuously triggered cascading offscreen `toImageSync` captures and glass redraws while idle.
- **>95% Lower Backdrop VRAM**: Added `maxTextureDimension` capping to `GlassCapture` (backdrop texture capped at 320px, cutting 4K memory from ~8 MB to ~230 KB), capped content capture at `1.25x` DPR, and switched dock lens capture to dynamic `1.5x–2.5x` scaling with a single debounced timer.
- **4–8× Faster Fragment Shader**: Reduced `glass_pane.frag` from up to 96 texture fetches/px down to a 9-tap Vogel frost pass + 4-tap corner-modulated optical dispersion; `GlassSurface` now allocates `FragmentShader` lazily only when real glass optics are active.
- **Eliminated Redundant Rebuilds**: Cached `FitTheme.light` / `FitTheme.dark`, scoped `FitApp` rebuilds to theme/locale/quit changes only, and throttled BLE scan discovery bursts to 150ms.

#### Faster Startup & UX
- **Instant Menu on Frame 1**: Removed the blocking `_Boot` loading screen so `HomeShell` and the navigation bar/rail appear immediately on the first frame; prewarmed both fragment shaders concurrently in `main()`; converted `LiquidPageView` to lazy tab mounting.
- **Faster Non-Blocking Auto-Reconnect**: Deferred auto-reconnect to post-first-frame with non-prompting permission/adapter prechecks (`canAutoReconnect`) and reduced worst-case wait from ~80s to ~12s; added **Cancel** and **Go to Scan** actions on the connecting view.

#### Icon Centering & Layout Fixes
- **Pixel-Centered Icons Across the App**: Fixed the root cause in `GlassChipSurface` (`Stack` defaulting to top-start alignment), and centered icons across `OptionTile`, `SectionCard`, `CollapsibleSection`, `HeadphonesArt`, `ScanPage`, brand logo, and `AlreadyRunning`.
- **Narrow-Screen Layout Fixes**: Fixed `LabPage` footer bar being hidden behind `GlassDock` on narrow screens, fixed a 66px row overflow in `SettingsPage`, and synchronized `_TargetMacEditor` with external preference updates.

#### Stability, BLE Protocol & Automated Release CI
- **Connection Preemption & Concurrency Safety**: Added `_connectEpoch` so manual connection attempts immediately cancel in-flight auto-reconnect loops; guarded `Session.notifyListeners` after dispose and serialized `refreshBattery`, `rename`, and `powerOff` operations.
- **Protocol Ordering & Accuracy**: Prioritized interactive controls before identity reads in `EdifierEngine._negotiate()`, and fixed `setAmbientLevel` / `setLdac` falsely returning `true` on complete timeout.
- **Memory Safety & Release Automation**: Added safe deferred `ui.Image` disposal, re-entrancy guard on app quit, real shader runtime + UI regression tests, and an automated GitHub Actions release workflow (`.github/workflows/release.yml`).

## 0.8.22 — 2026-12-14

### 性能优化
- **大幅降低液态玻璃显存占用（Windows & Android）**：
  - 优化 `GlassBackdrop` 背景离屏采样，将纯平滑极光渐变背景的截图像素比调整为 `0.5x`，并在背景重画当帧直接同步抓取（`interval: 1`），显著减少大窗口/高分屏下的显存分配与多余帧调度。
  - 优化移动端底部胶囊的内容采样，通过区域截图（`bottomExtent`）仅截取底部胶囊附近区域，避免每次截取整页全屏纹理。
  - 在 `glass_pane.frag` 着色器中将纹理采样像素比（`uDpr`）与屏幕像素比（`uScreenDpr`）分离，确保降采样背景纹理的同时，玻璃边缘 0.67 dp 轮廓暗线与抗锯齿锐度、整体外观样式保持不变。

### 构建与 CI
- 优化 Android APK 构建流程：新增 Gradle 依赖缓存（排除锁文件与 GC 元数据），并通过 init 脚本将 `mavenCentral()` 原地重定向至 Google 官方镜像，解决 GitHub Actions 偶发 Maven Central `429 Too Many Requests` 限流问题。

## 0.8.20 — 2026-10-19

### 修 CI：一个真正的编译错误（0.8.18 / 0.8.19 都挂在这）

GitHub Actions 从 0.8.18 起全红，注解里写得很清楚：

```
lib/ui/glass_render.dart:268:18: Error:
The method 'localToGlobal' isn't defined for the type 'RenderObject'.
```

`findRenderObject()` 的返回类型是 `RenderObject`，而 `localToGlobal` 定义在
**`RenderBox`** 上。0.8.18 写的是：

```dart
final object = target.currentContext?.findRenderObject();
final origin = object == null ? Offset.zero : object.localToGlobal(...);  // ← 编译不过
```

必须先收窄：

```dart
final object = target.currentContext?.findRenderObject();
final origin = object is RenderBox
    ? object.localToGlobal(Offset.zero) - texture.bounds.topLeft
    : Offset.zero;
```

同文件里另外两处（采集边界、透镜抓图）本来就写了
`if (object is! RenderRepaintBoundary) return;`，所以只有这一处会挂。
这就是「静态解析 0 错误」和「能编译」的差别：tree-sitter 只查语法，不查类型。

### 顺带：测试环境不截图

`flutter test` 里 `toImageSync` 要么抛异常，要么分配一张全屏纹理；纹理一发布，
监听它的画笔就请求下一帧，`pumpAndSettle()` 会一直等下去。
现在检测到 `FLUTTER_TEST=true` 就完全不排采集，玻璃走纯色兜底。
（真机上不受影响。）

### 自查新增一条硬规则（O 项）

`verify.py` 现在会逐处检查 `findRenderObject()` 之后的 8 行内有没有
`is RenderBox` / `is! RenderBox` / `is RenderRepaintBoundary` 收窄；
没有就先报错。反向验证：把收窄删掉，脚本立刻报
`O glass_render.dart:212: findRenderObject() 之后没有收窄成 RenderBox`。

## 0.8.19 — 2026-10-19

### 复查 0.8.18：一个真缺陷（会一直烧电）+ 三处隐患

**1. 采集循环永远不会停（真缺陷）**

0.8.18 的 `GlassCapture` 是「每 `interval` 帧无条件截一张」：

```
截图 → 发布新纹理 → 所有玻璃重画 → 排下一帧 → 又截图 → …
```

界面**完全静止**时这条链也在转，稳稳地跑在 30 fps：每秒 30 次同步光栅化
（内容纹理约 780×1560 px），外加每秒几十 MB 的纹理分配与释放。
手机上就是发热 + 掉电，低端机会掉帧 —— 等于把 0.8.17 那个
「四页常驻绘制」的代价换了个地方。

现在采集**只看子树有没有重画过**：`_CaptureWatcher` 贴在采集子树最外层，
子树 paint 一次就标脏；`_tick` 里 `if (!_dirty) return;`。
post-frame 回调本身**不会产生帧**，所以没有变化时它就静静挂着，一帧都不发。

**2. 背景纹理会停在第 1 帧**

背景那层原来套了一个 `RepaintBoundary`（`_BackdropPainter`），
而 `RepaintBoundary` 会把重绘隔在自己内部 —— 外面的采集边界收不到
「背景变了」的通知。以前靠无条件循环掩盖了，加上门控之后立刻暴露。
这一层已经去掉（采集边界本身就是边界，不需要再套一层）。

**3. dispose 时没有摘掉全局纹理**

`GlassCapture` 销毁时只 `image.dispose()`，但 `GlassTextures` 里还挂着那张图。
只要还有一块玻璃活着（换主题、重建、退出动画），它就会去采样一张
已经释放的 `ui.Image`。现在销毁时先把 store 清掉（`identical` 判断，
只清自己发布的那张）。

**4. 第一张纹理要等 `interval` 帧**

`_frame % interval` 从 0 开始，第一张纹理要等到第 8 帧（背景）才出现，
前面那段时间玻璃是纯色。现在没有纹理时立刻截。

### 顺手的三处优化

- 内容纹理 2 帧 → **3 帧**（60 fps 下 20 Hz），背景 8 帧 → **4 帧**；
- `glass_pane.frag`：磨砂半径为 0 时直接返回，不再做 12 次同点采样；
- `GlassSurface`：`blur` 和 `refraction` 都是 0 时不画玻璃层
  （扫描页列表项就是这种），少一次纹理采样，观感回到 0.8.17。

### 复查过、没有问题的部分

| 检查项 | 结论 |
|---|---|
| `glass_pane.frag` 23 个 float / `dock_lens.frag` 18 个 float | 与 `put()` 一一对应 |
| `setImageSampler(0, ·)` | 两套都有，且每块玻璃独立 `FragmentShader` |
| 纹理坐标系 | `uOrigin` / `uSource` 都是 dp，纹理 px = dp × dpr，一致 |
| 采样越界 | 两侧都 `clamp` 到纹理内 |
| 页面切换 | `IndexedStack`，State 保留、只画当前页 |
| 顶栏 | 采 `backdrop`（body 没延伸到 AppBar 下面） |
| `padding` | 在染色层内部，内边距那一条也被玻璃盖住 |
| 玻璃面板命中测试 | `IgnorePointer` 包住玻璃层，点击落到内容上 |
| 旧代码残留 | `BackdropFilter` / `ImageFilter` / `glass_optics` / `glass_refraction` 均为 0 |

## 0.8.18 — 2026-10-19

### 重写渲染层：不再让引擎替我们截背景

0.8.11–0.8.17 的所有毛病（切页闪屏、顶栏闪、灰带、串页模糊、
「玻璃里没有东西」）都来自同一个决定：用 `BackdropFilter` /
`ImageFilter.shader`，也就是**让引擎给每一块玻璃各自截一次背景**。
什么时候截、截到哪一帧、图层什么时候重建，全都不归我们管。

这一版按 FlClash 的做法重写：

- **我们自己截**：`GlassCapture` 把背景层和页面内容各截成**一张**纹理
  （`RepaintBoundary.toImageSync`，在 post-frame 里做），
  所有玻璃从同一张纹理里按自己的屏幕位置取像素。
  玻璃再多也只截一两次，不再「每块玻璃背后一个滤镜层」；
- **我们自己采样**：新增 `shaders/glass_pane.frag`，由 `Paint.shader` 驱动。
  12 tap 黄金角磨砂、圆角 SDF 法线折射、红/蓝色散、双层镜面、
  边缘暗线、底部内阴影，全部在着色器里做；
- 纹理或着色器还没就绪时走**纯色渐变兜底**，不留白洞、不闪；
- 纹理换了只触发 `CustomPainter` 重画（`ValueNotifier`），**不重建 widget**；
- 面板位置在**绘制时**用 `localToGlobal` 量，滚动 / 切页 / 换肤都不用重建。

全项目 `BackdropFilter` 已归零（`verify.py` 里加了硬性检查，
`ImageFilter` 也一并禁止）。

### 顺手修掉的三处

- **四个页面叠在一起**：0.8.17 为了保住 `BackdropFilter` 的图层，
  把四页全画在同一个 `Stack` 里 —— 页面会互相透出来。
  新架构不需要这样了，改回 `IndexedStack`（保留 State，只画当前页）；
- **顶栏采样错了层**：body 并没有延伸到 `AppBar` 下面，
  顶栏采内容纹理只会钳到第一行像素。现在顶栏采背景纹理；
- **内边距没进玻璃**：`GlassSurface` 的 `padding` 原来加在玻璃层外面，
  内边距那一条是透明的；现在挪到染色层内部。

### 删掉的东西

- `lib/ui/glass_optics.dart`（`ImageFilter.shader` 那套）；
- `shaders/glass_refraction.frag`（给滤镜用的整层坐标版本）；
- `GlassBarVeil` 的 State（没有滤镜要缓存了）。

## 0.8.17 — 2026-10-19

### 闪屏：这次是从「切页把玻璃摘出绘制树」这个根上修

0.8.15 我把 `AnimatedOpacity` 换成了 `Offstage`。`AnimatedOpacity` 那套确实
有问题（透明度会开 `saveLayer`，两页同时存在时玻璃会把另一页也糊进去），
但 `Offstage` 也有它的问题：**它把页面从绘制树里摘掉了**。
再切回来时，这一页上所有 `BackdropFilter` 都是新插进去的，
引擎要在那一帧重新截取背景；截不到，就是一次闪。

现在的做法是「四条都留着，只是不许动」：

- 四个页面**一直参与绘制** —— `BackdropFilter` 永远在树上，不会被拆掉重建；
- 非当前页 `IgnorePointer`（点不到）、`ExcludeSemantics`（读屏读不到）、
  `TickerMode(false)`（骨架屏呼吸、进度动画全停）；
- 切页是瞬时的，没有淡入淡出、没有位移 —— 只要不动绘制树，就不会闪。

代价：背景动画（36 秒一圈）每变一次，四页的玻璃都要重新模糊。
所以背景刷新从 200 ms 放到 **280 ms**（约 3.6 fps，这个速度看不出卡顿）。

### 同时修掉的两处「闪一下」

- **`GlassBarVeil` 每次 build 都新建 `ui.ImageFilter.blur`**：
  `AppBar` 在每次切页 / 每次 session 通知时都会重建，滤镜对象一变，
  `BackdropFilter` 就认为要重新截背景 —— 顶栏闪一下。现在缓存成同一个实例；
- **原点在布局阶段就回填**：以前要等第一次 `paint` 之后才知道位置，
  新页面会「先磨砂一帧、再变成折射」，看起来像跳了一下。现在
  `performLayout` 里就量，第一帧就是对的。

### 底部透镜不再在拖拽中抓图

`toImageSync` 是同步光栅化，拖拽时每帧抓既卡又容易闪。现在改成
**停稳 120 ms 后抓一张**；拖动途中一直用上一张纹理（图标本身没动，
只有 `uSource` 在变，画面依然正确），停下来再补一张最新选中态。

功能、协议、配置、文案都没有变。

## 0.8.16 — 2026-10-19

### 底部胶囊：透镜换成真的折射

0.8.15 的透镜是「把那一排图标复制一份，`Transform.scale(1.12)` 贴上去」——
看起来像放大，但边缘没有弯折、没有色散，而且底层像素从来没被真正采样过。
这一版换成和 FlClash `_LensContent` 同一套**思路**（代码独立实现）：

1. 胶囊里那排图标（含一层底色）包进 `RepaintBoundary`；
2. 透镜用 `toImageSync` 把这一层抓成小纹理（约 760×124 px，只有胶囊那么大）；
3. 新增 `shaders/dock_lens.frag`，**当 `Paint.shader` 用**（不是 `ImageFilter`）：
   - 围绕透镜中心按 `1.14×` 收缩采样 → 真放大；
   - 边缘按 `smoothstep(0.25, 1.0, r)` 向外弯折最多 10 dp → 球面弧度；
   - 红 / 蓝通道沿法线错开 2.4 dp → 边缘一点彩虹；
   - 边缘镜面 + 底部暗边 + 一点底色染色；
4. 抓图有节流（33 ms，且只在透镜移动时抓），停下就不再抓，不额外占用帧。

着色器拿不到、或截图失败（测试环境 / 软件渲染）时，自动退回 0.8.15 的
「复制放大」画法，不会白屏。

### 顺带

- `pubspec.yaml` 注册第二个着色器 `shaders/dock_lens.frag`；
- 新增文件 `lib/ui/dock_lens.dart`（装编译产物 + 采样 + 绘制）；
- 透镜的抓图是「上一帧的内容」，所以拖动时放大画面比手指慢一帧 ——
  静止时完全一致。

功能、协议、配置、文案都没有变。

## 0.8.15 — 2026-10-19

### 修复：折射画错了地方（灰边、彩边、边缘发脏的根因）

0.8.11 起玻璃用的折射着色器**一直把坐标当成「这块玻璃自己」的**，
但 `ImageFilter.shader` 拿到的是一整层的背景纹理：

```cpp
// impeller/entity/contents/filters/runtime_effect_filter_contents.cc
Size size = Size(input_snapshot->texture->GetSize());   // 整层
memcpy(uniforms_->data(), &size, sizeof(Size));
FillRectGeometry geom(Rect::MakeSize(input_snapshot->texture->GetSize()));
```

所以 `FlutterFragCoord()` 是**整层**的像素坐标。着色器却写成
`vec2 p = px / dpr`，等于认为「玻璃永远在屏幕左上角」：
越靠下的卡片，圆角、法线、边缘高光的位置偏得越多，边缘就会采到卡片
**外面的阴影**——也就是截图里卡片上沿那条灰带 + 黄粉色边。

修法：新增 `uOrigin`（玻璃左上角在纹理里的位置），着色器里先
`p = (px - uOrigin * dpr) / dpr` 再算 SDF；GLES 后端先把 y 翻成向下。
原点由 `_RenderGlassMetrics` 在**绘制时**回填（滚动不会触发布局，
但玻璃在层里的位置变了），取整到 dp，避免每帧重建滤镜。

同时把色散从 `min(短边 * 0.035, 1.8)` 降到 `min(短边 * 0.012, 0.8)`：
浅色背景上 1.8 dp 的 R/B 分离会在边缘拉出一条显眼的彩边。

### 观感：更像 FlClash 的液态玻璃

- **更透**：卡片底色 深 0.56→0.46、浅 0.66→0.52；底部胶囊 0.44 / 0.38。
  之前那个透明度其实等于一块实心卡，背后有没有东西都看不出来；
- **几层反射**：描边从一道变两道（外圈 1.2 px + 内圈 0.8 px），
  着色器里的镜面也分成「宽而暗的外层 + 窄而亮的内层」；
- **阴影收软**：`blur 22 / spread -10 / α .09` → `blur 34 / spread -12 / α .07`，
  浅色主题下不再在卡片上沿压出一条能看清边界的灰带。

### 底部导航条重做

| 之前 | 现在 |
|---|---|
| 选中块宽度 `min(格子*0.78, 96)`，和格子对不齐 | 透镜宽度 = 格子宽 - 8，**严格居中**在格子上 |
| 图标外有一圈大蓝圈 | 那是 `InkWell` 的水波：半径跟着 Material 祖先走，比格子还大。改成 `GestureDetector` + 自定义按压反馈，没有水波 |
| 选中图标 `AnimatedScale`，基线会跳 | 透镜里放的是同一排内容的 **1.16 倍放大版**（真·放大镜），图标本身不动 |
| 只能用点 | **可以左右拖着走**：透镜跟手、按速度横向拉伸纵向压扁（jelly）、松手按甩出的速度吸附到最近的格子 |
| 一层渐变 | 外发光 + 玻璃底 + 顶部反光 + 外沿亮边 + 内圈细亮线 + 底部暗边 |

### 切换标签页的闪屏

`LiquidPageView` 之前用 `AnimatedOpacity` 交叉淡入。透明度会给整页开一个
`saveLayer`，两页同时存在时，每块玻璃的 `BackdropFilter` 会把**另一页**也
一起模糊进去，切换瞬间整屏发白。现在只让当前页参与绘制（其余 `Offstage` +
`TickerMode` 停掉），切换是瞬时的，但不会再闪。

功能、协议、配置、文案都没有变。

## 0.8.14 — 2026-10-19

### 修复：0.8.13 在 CI 上编译不过

0.8.13 的性能优化本身没问题，但那次提交里有两处**只有真编译器才看得见**的错误
（我本地的检查是基于语法树的，查不出 API 签名）：

- `lib/ui/glass_optics.dart`：`ui.ImageFilter.shader(shader, filterQuality: …)`
  里的 `filterQuality` 在这个 Flutter 版本上不存在，直接编译失败 → 去掉，用默认采样质量；
- `lib/ui/device_page.dart`：0.8.13 把 `../protocol/frame.dart` 当成「未使用」删掉了，
  但 `engine.framing.label` 用的是那个文件里的 `FramingLabel` 扩展 getter，
  类型名本身并不出现 → 恢复导入。

另外把自查脚本改严了两处：目标文件里**扩展的成员**也算「被使用」（宁可漏报，不再误删），
并新增一条 `ImageFilter.shader` 参数黑名单，防止再写出这个 SDK 里不存在的具名参数。

功能与 0.8.13 相同（三项性能优化 + 自查修掉的 4 个问题），协议、配置、文案都没变。

## 0.8.13 — 2026-10-19

### 性能：玻璃多的地方不再拖慢滑动

0.8.12 把所有按钮都做成了玻璃，观感上去了，但有几处开销是白给的。
这一版只做优化：布局、配色、动效都不动，唯一看得见的差别是扫描页列表项
因为不再模糊，底色补得实了一点（深色 0.62 / 浅色 0.74，原来是 0.56 / 0.66）。

- **扫描页列表项**（`scan_page.dart`）：每一项原来都是一个 `BackdropFilter`（σ14）
  加一次折射采样。一屏十来项同时滚动时最吃性能。现在改成本地染色 + 描边 + 阴影，
  不做背景模糊与折射 —— 开销少一个数量级；
- **背景刷新从 8 fps 降到 5 fps**（200 ms）：36 秒一圈的漂移，200 ms 的位移只有
  零点几像素；但背景每变一次，压在它上面的**每一块玻璃**都要重新模糊，
  所以这一项省的是整屏的重复计算；
- **背景从 4 个全屏图层合并成 1 个 `CustomPaint`**：三团色光 + 扫光 + 暗角一次画完，
  少 3 层合成；
- **`GlassSurface` 缓存滤镜**：卡片在 session 每次通知（电量、降噪切换……）时都会重建，
  以前每次都写 18 个 uniform 再 new 一个 `ImageFilter`。现在按
  （尺寸 / dpr / 圆角 / 模糊 / 折射 / 明暗）缓存，参数不变直接复用；
- **纯染色的玻璃不再建着色器**：`blur == 0` 且 `refraction == 0` 时（扫描页列表项）
  连 `FragmentShader` 和尺寸回填一起跳过，一屏十几项就少十几次分配；
- 清掉 `SectionCard` 的 `CardTone.soft` 死分支（没有任何调用者）。

### 顺带修掉（自查时发现的）

- `_BackdropPainter.shouldRepaint` 里拿两个 `List` 直接比 —— Dart 的 `List.==`
  比的是引用，而每次 build 都新建列表，等于永远返回 true。改成逐项比较，
  背景真正不动时不再重画；
- `refraction: 0` 的玻璃根本没有着色器镜面，描边却被按「有着色器」压到 0.45，
  看起来像没有边。现在只有真会用着色器时才压；
- `device_page.dart`、`lab_page.dart` 各有一个没用到的 import
  （`flutter analyze` 会报 `unused_import`）；
- `GlassSurface` 的参数从「纯染色」变成「要模糊」时不会补建着色器，现在会。

没有新增功能，也没有改协议、配置或文案。

## 0.8.12 — 2026-10-19

### 把玻璃铺到「所有按钮」和背景上

0.8.11 只做了面板和底部胶囊。这一版把同一套玻璃语言推到所有可点的东西：

- **降噪 / 环境声 / 场景 / 音效 / LDAC 的选项块**：从「一块渐变矩形」换成
  `GlassChipSurface` —— 半透明斜向渐变 + 顶部高光带 + 1 px 镜面圈，
  选中时品牌色被「折」进玻璃并带一圈品牌色辉光；
- **按下有反馈**：所有选项块按下轻微缩小（0.97，130 ms），比水波更像实体；
- **实验室快捷指令**：`ActionChip` 换成同样的玻璃片（胶囊形）；
- **分段控件**（设置的主题、扫描来源）：底色改成半透明玻璃，选中段是品牌色玻璃；
- **主按钮 / 描边按钮**：主按钮加亮边 + 品牌色外发光，描边按钮加半透明玻璃底；
- **背景**：在三团色光之上加了一道 36 秒扫过一次的斜向高光，以及一层很淡的暗角 ——
  背景本身也像一块倾斜的玻璃，而不是纯色渐变。

**为什么选项块不做背景模糊**：它们本来就在玻璃卡片上，再模糊一层只会糊成一团；
一屏几十个 `BackdropFilter` 在手机上也很贵。所以小玻璃片用「渐变 + 高光 + 镜面圈」
近似，真正的折射只留给卡片、顶栏和底部胶囊。

没有新增功能，协议与配置不变。

## 0.8.11 — 2026-10-19

### 修复：玻璃只有「磨砂」，没有 FlClash 那种反射和动态

0.8.10 的玻璃是 `BackdropFilter` 模糊 + 手画的一圈渐变描边。模糊能把背景糊掉，
但**不会弯折**它，所以看起来是「磨砂塑料板」，而不是玻璃；描边是静态的，
不管手指在哪、卡片多大，高光都长一个样。

这一版加了真正的光学层：

- **折射**（`shaders/glass_refraction.frag`）：用 `ui.ImageFilter.shader` 让
  引擎把玻璃背后的画面作为纹理交给着色器。按圆角矩形的有符号距离算法线，
  沿法线做「圆角剖面」偏移采样 —— 边缘最强、向内衰减，玻璃边缘会把背后的
  内容**挤歪、镜像**，这是模糊给不出来的；
- **色散**：红 / 蓝通道沿法线错开采样，边缘出现很淡的彩边；
- **随形状变化的镜面**：高光按法线强弱计算（上下缘亮、左右收窄），
  不再是写死的渐变；底层仍有磨砂（先模糊再折射），所以文字不会太抢；
- **触摸光**：手指按在底部胶囊上，玻璃从指尖亮起并漫开，松手 0.5 s 内收回；
  拖过胶囊时亮斑跟着走；
- **弹簧动效**：选中块从固定 360 ms 曲线改成 `SpringSimulation`
  （质量 1 / 刚度 165 / 阻尼比 0.82），连续点按会顺着当前速度走；
  滑动时按速度横向拉伸、刹车时压扁（jelly），和 FlClash 一个思路；
- **高光扫过**：滑动途中选中块上有一道跟着走的光带，停下就淡掉。

**回退**：`ImageFilter.shader` 只有 Impeller 后端支持。Windows（Skia）、
以及着色器加载失败时，自动退回 0.8.10 的磨砂玻璃，不会白屏、不会抛异常；
`flutter test` 里也完全跳过着色器。

> 公式和设计语言参考 FlClash（GPL-3.0），着色器与 Dart 代码为本项目独立实现。

## 0.8.10 — 2026-10-19

### 1. 新视觉：液态玻璃（Liquid Glass）

参考 [FlClash](https://github.com/chen08209/FlClash) 的「极致液态玻璃」重做了整套界面：

- **玻璃面板**：背景模糊 + 斜向染色 + 1.2 px 镜面圈 + 顶部反光 + 底部内阴影。
  卡片、设备主卡、实验室、设置项都换成了同一套 `GlassSurface`；
- **背景色光**：深色底上三团很慢（36 秒一圈）漂移的品牌蓝 / 浅蓝 / 香槟金，
  玻璃背后有东西可「折」，不再是四块灰色矩形叠在一起；
- **底部胶囊**：换掉 Material `NavigationBar`。选中块切换时会沿胶囊滑动、
  途中横向轻微拉伸、到站弹回（`sin` 半周期 + `easeOutCubic`，360 ms）；
- **宽屏侧栏**：同样的玻璃语言，选中项带玻璃色块和描边；
- **页面转场**：四个分页一直挂在树上（滚动位置、输入内容不丢），
  切换时旧页向离开方向淡出、新页从来向滑入（300 ms）；
- **滑动手感**：Android 滚到边界改成 `StretchingOverscrollIndicator`
  （和 FlClash 一致），桌面端保持原来的滚轮行为；
- 系统开启「移除动画 / 减弱动态效果」时，背景停住、转场变为瞬时；
  测试环境（`FLUTTER_TEST`）下也自动停住背景动画，避免无限动画卡住
  `pumpAndSettle()`。

> 这里没有搬运 FlClash 的折射着色器（需要额外的 `.frag` 资源和真机验证），
> 用的是同样的三层结构近似；观感接近，兼容性和耗电更稳。

### 2. 修复：Android 上设备名首字母 / 卡片边缘像被裁掉

设备主卡原来是 `Container(padding: 22) → ClipRRect(圆角 26) → Row`。
两个问题叠在一起：

- 裁剪矩形比卡片小一圈（它在 padding **里面**），却用了和卡片一样的圆角，
  四角对不上，色光会被切成一条生硬的边；
- 文字的左边缘正好落在裁剪线上，标题又带 `letterSpacing: -0.5`，
  字形左沿只要探出半个像素，就会被削掉 —— 看起来就是「E 被切了一半」。

修复：裁剪交给卡片最外层（`GlassSurface` 的 `ClipRRect` 与描边同一个圆角），
标题字距归零，窄屏（可用宽 < 280 dp）字号和电量环一起收一档。
页面本身仍然在 `SafeArea` 里，左右各留 16 dp。

### 3. 修复：扫描页显示广播短名

BLE 广播里只有 `EDIFIER BLE`（AD `0x08` 短名 / `0x09` 完整名），
和经典侧的 `EDIFIER Fit900NB Turbo` 不是一个名字。既然只支持这一只耳机，
认出来（`device.mine`）就直接显示真名，不再让用户对着短名猜。

### 4. 修复：解码器没有静默超时

`FrameDecoder` 只按长度等残帧，一旦缓冲区里留下半个帧，下一批数据接上去
校验必然失败，然后从帧头逐字节丢弃 —— 表现是「偶发丢一帧、日志里看不出原因」。
现在链路静默超过 5 秒就丢弃残帧（计入 `droppedBytes`），
和 edifier-macos 的处理一致。时钟可注入，单测不用真等 5 秒。

### 5. 改进：失败自动重读不再一刀切 12 秒

原来的固定 12 秒冷却改成渐进退避 **2 / 4 / 6 / 10 / 15 秒**，
成功一次立即清零。链路只抖一下时几乎马上就能重试，
连续失败时才拉开间隔，避免反复重谈。

## 0.8.9 — 2026-10-19

### 1. 修复：点窗口右上角 × 关不掉（重要）

**现象**：点 × 之后窗口消失，但 `EdifierFitControl.exe` 还在后台，耳机也一直连着；
再双击图标，新开的窗口显示「已断开」并不停重连 —— 其实链路还握在旧进程手里，
于是报错、连不上。

**原因**（Flutter Windows 的关窗流程）：Flutter 的引擎在收到 `WM_CLOSE` 时，
如果 Dart 侧注册了「退出前回调」（本项目为了先断开耳机注册了 `onExitRequested`），
引擎会把消息**吃掉**，窗口先不销毁，转而问 Dart：「可以退出吗？」
只有 Dart 明确回答 `exit`，引擎才真正关窗结束进程。

旧代码在回调里 `await _session.shutdown()` 之后才回答。而 `shutdown()` 里
「停扫描」是**没有任何超时的裸 await**，断开连接虽然有 5 秒超时、后面几步也不是
全都有上限。只要蓝牙插件在那一下不回话（拔掉耳机、驱动卡住、系统蓝牙服务重启，
都遇到过），这个 `await` 就永远不返回：

- Dart 永远不回 `exit`；
- 引擎永远不关窗、不退出；
- 进程和 GATT 连接一起留在后台；
- 再开一个实例去抢同一只耳机 —— 就是「假断开 + 不停重连」。

设置里的「退出应用」按钮不受影响，因为它走的是另一条路（清理 → 350 ms → `exit(0)`），
所以症状只在点 × 时出现。

**修复**：

- 关窗和退出按钮改成**同一条路径** `quitApp()`，不再有两套行为；
- `quitApp()` 有**兜底定时器**：最多等 8 秒，清理没做完也强制 `exit(0)`，
  进程一定死、连接一定放；
- `shutdown()` 每一步都加了超时（停扫描 2 s、断开 5 s、收尾 2 s），
  并且**幂等** —— 关窗和按钮同时触发也只跑一次；
- 退出时盖一层「正在断开耳机并退出…」的遮罩，避免看起来像卡死。

### 2. 新增：单实例保护

两个进程会抢同一只耳机的 BLE 连接，表现就是「显示已断开、一直重连、怎么都连不上」。
0.8.9 起用系统临时目录里的文件锁做互斥（进程结束/被强杀时锁自动释放，不会留下
「永远起不来」的死锁）。重复启动时第二个窗口会明确提示「程序已经在运行」，
而不是进主界面去抢连接。

> **升级提示**：如果升级前已经有点 × 留下的旧进程，先在任务管理器里结束一次
> `EdifierFitControl.exe` 再启动 0.8.9。旧版本不认这个锁。

### 3. 测试与文档

- 新增用例：重复启动页能渲染、`shutdown()` 可重复调用；
- `README.md`、`docs/TROUBLESHOOTING.md` 补充「× 关不掉 / 重复启动」的排查说明；
- 版本号统一到 0.8.9。

## 0.8.8 — 2026-10-19

### 1. 修复 0.8.7 的编译错误（重要）

0.8.7 删「未验证型号」横幅时，把设备页里 `notice` 这个局部变量的**定义**一起删了，
但下面两处还在引用它。Dart 会直接报 `Undefined name 'notice'` ——
也就是说 **0.8.7 的源码包根本编译不过**，`flutter test` / `flutter build` 第一步就会停。
（之前的静态检查用 tree-sitter 只看语法，查不出「变量没定义」这种语义错误，所以漏了。）

0.8.8 把它补成一个真正有用的提示条：**连上了但耳机没回包**时出现，
说明「多半是 GATT 通道没选对，或系统还占着这条连接」，并带一个「重新读取」按钮。
只在**这一轮读取确认失败**后显示 —— 刚连上、还在读的那一两秒不会闪一下。

### 2. 排障日志的帧数改成「本轮」

`电池查询无应答（本轮共收到 N 帧通知…）`。以前用的是累计值：第二次点「重新读取」
时即使这一轮一帧都没收到，也会打印上一轮的数字，把「是不是通道选错了」的判断带偏。

### 3. 文档对齐

- `docs/CAPTURE.md` 还写着 `Profiles.fit900nbTurbo.verified`（该文件已删除）；
- `docs/TROUBLESHOOTING.md` 引用的日志文案还是旧的；
- `docs/PROTOCOL.md`、`README.md` 里的版本号统一到 0.8.8。

## 0.8.7 — 2026-10-19

> **注意：这一版有编译错误（设备页 `notice` 未定义），没有可用的构建产物，请直接用 0.8.8。**

### 只支持 Fit900NB Turbo 这一个型号

这一版把「猜设备」的代码全部删掉了。之前为了兼容同门型号，引擎里保留了一套
运行时的型号识别与协议协商：先试帧格式，再按型号挑降噪槽位，读不到就隐藏控件。
现在这些都去掉了 —— **连上什么设备都当 Fit900NB Turbo 处理**。

具体删了什么：

- `lib/protocol/profiles.dart` 整个文件（型号档案、`ModelProfile`、`normalizeDeviceName`）。
- 帧格式协商：不再在 v1 / v2 / 异或之间试探，固定 `Framing.v2` 明文；收到回包也不会再解 `0xA5`。
- 降噪槽位协商：固定 `0x2F`，不再依次试 `0x1B` / `0x10` / `0x17`。
- 型号指纹识别和名称匹配：不发 `MAC Get`，不按设备名猜型号。
- 设置页的「协议未在真机验证」横幅与「连接时深度探测」开关、设备页的「隐藏的降噪控件」占位、实验室页的「深度探测」按钮。

行为变化（都是预期内的）：

1. **降噪控件常显**：以前读不到回包就整块隐藏，现在档位显示「还没读到当前档位，点一下就能切换」。
   这台耳机一定有降噪，没必要因为一次丢包就把它藏起来。
2. **连接后自动读取全部控制项**：不用再点「立即探测控制项」。设备页与实验室页的按钮统一叫「重新读取」。
3. **接别的耳机会不可用**：因为命令全是 Fit900NB Turbo 的，别的设备可能无响应甚至掉线。

## 0.8.6 — 2026-10-19

### 1. 电量圆环不再被裁掉一块

以前用 `CircularProgressIndicator` 画圆环：它的描边是**骑在方框边线上**的
（`strokeAlignCenter`），外侧半个描边会被父级 `Stack` 默认的硬裁剪切掉。
108 px 的环、6.5 px 的描边，四边各被切掉 3 px 多，顶部看起来是平的。

现在自己用 `CustomPainter` 画：`drawArc` 的矩形按描边宽度内缩半个描边，
描边外沿刚好落在方框内，圆环在任何尺寸下都是完整的一圈；
进度弧仍然是 12 点方向顺时针、圆头端点，轨道和进度的颜色保持不变。

### 2. Android CI：Gradle 分发包改为「多源 + 兜底」，不再被 504 卡死

2026-11-08 这一次，`downloads.gradle.org` / `services.gradle.org` 全部 504
（它们都会跳到 GitHub Releases，而 GitHub 的 release 资源当时也在 504）：

```
原始地址 HTTP 504
候选 https://downloads.gradle.org/... -> HTTP 504
候选 https://services.gradle.org/... -> HTTP 504
Exception ... 504 for URL: https://github.com/gradle/gradle-distributions/releases/download/v9.3.1/...
```

现在的做法：

- 按顺序试 **7 个源**：模板原地址、`downloads.gradle.org`、`services.gradle.org`、
  华为云镜像、南京大学镜像、腾讯云镜像、`downloads.gradle-dn.com`；
  每个源都要通过 `unzip -t` 完整性校验才算成功；
- 把 wrapper 缓存目录（`~/.gradle/wrapper/dists`）也缓存到 Actions Cache，
  成功过一次之后，即使所有源都挂了也能直接命中；
- 全部源都失败时，用 **runner 自带的 Gradle**（ubuntu 镜像预装）兜底，
  并且打上标记，镜像恢复后会自动换回官方包；
- 准备完立刻跑一次 `./gradlew --version` 验证缓存真的被 wrapper 认出来了，
  不通过就当场报错，而不是等 6 分钟后才超时。

## 0.8.5 — 2026-10-19

Windows 上的三连问题（选项时好时坏、探测后反而失败、重进卡 20 秒），以及 CI 的两处红灯。

### 1. 重复探测不再互相打断

`negotiate()` 以前可以被并发调用：连点两下「深度探测」会同时跑两轮，
两边的 `framing` / `anc` / `caps` 互相覆盖，收尾时还可能出现
「探测完之后所有选项都失败」。现在：

- 正在协商时，第二次调用直接复用同一次的结果；
- 重新探测失败时**回滚**到上一次可用的协商结果（帧格式、方言、能力表、电量），
  控件不会因为一次超时就整块消失。

### 2. 点选项失败会自动重谈一次，并且不再误报「操作失败」

真机上出现过「刚连上时点选项没反应，点一次深度探测之后就好了」——
那次协商结果不可用。现在 `setNoise / setAmbientLevel / setScene / setLdac /
setSoundEffect` 失败时会自动重新协商一次再执行一遍（12 秒内只补一次，避免连点刷屏）。

- 控制命令改为**排队执行**：连点两个选项时不会互相抢通道、读回也不会串到上一条命令。
- 写命令**有回包**就说明设备已经执行了，读回只是确认。以前读回丢一帧就报「操作失败」
  且界面停在旧档位，现在按已生效处理。
- 成功之后清掉上一次的错误提示。以前「操作失败」会一直挂在页面上，
  即使后面点成功了也还在，看起来像没生效。
- 从明文切到异或编码后，会再读一次设备名做验证；不像文字就退回明文，
  避免一次误判让整场命令全部失效。

### 3. 重进应用不再卡「TimeoutException after 0:00:20」

- 退出时**先**发系统层面的断开（最多等 5 秒），再做 Dart 侧清理，之后才真正退出；
  桌面端在 `exit(0)` 前多等 350 ms 让断开落地。
  以前是先清理再断开、总共只给 2 秒，经常断到一半进程就没了，
  Windows 留着半开连接，下次启动就会卡到超时。
- 连接前先查一次系统里的连接状态，有残留就先断开；
- 连接超时/失败会自动重试（最多 3 次，每次 12 秒，中间清理并等待），
  不再一次超时就直接把错误抛给用户。

### 4. CI：Android 的 Gradle 下载改成「先探测再预热」，并让失败原因可见

- 不再写死下载源：先按模板里的 `distributionUrl` 探测，不通再换
  `downloads.gradle.org` / `services.gradle.org`，然后把分发包**解压进 wrapper 缓存**
  （路径按 Gradle 的 `md5(url)` base36 规则算），构建时完全不需要联网。
- 解压后校验「恰好一个目录 + 存在 `gradle-launcher-*.jar`」，不对就明确报错。
- 构建失败时，把日志里的 `FAILURE: / What went wrong / Caused by: / error:` 等
  关键行以 `::error::` 注解发出来 —— 这样即使完整日志抓不到，
  也能在 GitHub 的 annotations 里直接看到真正的失败原因。

### 5. 测试

- 新增「重复点深度探测」用例：并发只跑一轮、协商后控制项仍可用。
- `test/gatt_pick_test.dart` 修正一处错误的期望（只有电池服务时没有可写特征，
  候选应为空）。

## 0.8.4 — 2026-10-19

你的真机日志把问题钉死了：**写对了、等回包等错了口**。

```
INFO 通道 service=48097303-…  write=48090002-…  notify=0000ff18-…
INFO 电池查询无应答，协商失败（本次共收到 0 帧通知）
```

### 通道：按特征值配对，而不是「每个服务取第一个可通知的」

- `48097303` 这个服务里除了 `48090002`（写）和 `48090001`（通知），
  还有一个同样可通知的 `0000ff18-…`。Windows 插件把特征存在
  `unordered_map` 里，遍历顺序是哈希序；旧代码抓到第一个可通知的就是
  `0000ff18`，于是命令写在 `48090002`、回包却在 `0000ff18` 上等，一帧都收不到。
- 之前把 `48097303` 当成「OTA 口、永远排最后」是错的 —— 它配对成功之后
  才可枚举，里面放的就是控制口。这个服务级黑名单已删除。
- 现在按「写 × 通知」逐个配对打分：`48090002` + `48090001` 最高，
  标准 GATT 特征降权；`EdifierGatt` 允许写服务与通知服务不同。
- 订阅/退订分别使用各自的服务 UUID。
- 实验室日志会打出整张 GATT 服务表；通知口不是 `48090001` 时额外警告。

### CI：Gradle 504 的真凶是 services.gradle.org 的 307 跳转

CI 注解里的失败 URL 是
`https://github.com/gradle/gradle-distributions/releases/download/v9.3.1/gradle-9.3.1-bin.zip`
—— 说明配置里写的 `services.gradle.org` 被 **307 重定向到了 GitHub Releases**，
而 GitHub 那个发布资源正在 504。重试只是重复走同一条坏链路。

- `distributionUrl` 改用 `downloads.gradle.org`（Gradle 自己的 CDN，直接给文件，
  不经过 GitHub）。`tool/bootstrap.dart` 与 workflow 两处都改。
- 预热步骤优先从 `downloads.gradle.org` 拉，失败再退回 `services.gradle.org`
  （curl `-L` 会跟随跳转），只要预热成功，构建时根本不联网下载。
- wrapper 配置里的 `retries=5` / `retryBackOffMs=3000` 保留。

### 测试

- 设置页从 `ListView` 改成 `SingleChildScrollView + Column`：所有卡片都会构建，
  不再依赖「滚动去碰」懒加载的列表项；`ui_smoke_test` 的滚动断言随之删掉。
- 新增 `test/gatt_pick_test.dart`：用真机那三条特征复现「选了 0000ff18」，
  断言第一候选必须是 `48090002` + `48090001`，以及跨服务配对、空服务表等边界。

## 0.8.3 — 2026-10-19

「不止降噪，上次啥都没读出来」—— 找到了一个更底层的 bug：**所有通知都被丢掉了**。

### 根因：Android 回包里的地址是大写

`UniversalBle.onValueChange` 在 Android 上给的是
`BluetoothDevice.address`，形如 `6C:16:29:E7:B5:41`（**大写**）；
而内置常量、偏好里存的是小写 `6c:16:29:e7:b5:41`。
`Session` 里用的是裸 `==`：

```dart
if (value.deviceId != current.deviceId) return;   // 永远不相等
```

于是每一帧回包都在这里被扔掉了：电池、降噪、音效、LDAC 全部「无应答」。
Windows 侧插件（`mac_address_to_str`）恰好是小写，所以只有 Android 中招。
自动重连用的又是内置的小写常量，因此每次都会踩到。

### 修复

- 新增 `BleController.sameAddress()` / `sameUuid()`：
  地址按 `normalizeAddress` 归一（大小写、短横线、纯十六进制、空格都兼容），
  UUID 忽略大小写、花括号与空白。
- `Session.onValueChange` 与断线监听改用这两个函数；
  `connectTo` 的「已连接就不重连」、`_learnAddress` 的比较也一并归一。
- 设备页在「没有回包」时给出可操作的提示，并显示实际使用的 GATT 通道。
- 协商失败时日志会打出「本次共收到 N 帧通知」：N = 0 说明通知根本没进来
  （订阅/通道/过滤问题），N > 0 说明耳机确实装了死，排查方向完全不同。
- 上一版的改动都在：通道按可信度排序（`48097303` 永远最后）、逐通道回退、
  订阅后等 250 ms、写入方式自动重试、电量查询重试。

### 测试

- `address_test.dart` 新增 4 个用例：大写 MAC / 短横线 / 纯十六进制都判为同一台，
  不同设备与 null 判否；UUID 忽略大小写与花括号。

## 0.8.2 — 2026-10-19

CI 的 Gradle 504 还在，连接耳机后还多了一个「电池查询无应答，协商失败」。

### 构建：不再依赖 GitHub Releases 下载 Gradle

- 上一版以为 bootstrap 已经改掉了 `distributionUrl`，但 CI 日志里仍然是
  `github.com/gradle/gradle-distributions/...`（只是 `-all` 变成了 `-bin`）。
  这次不再依赖 bootstrap：`android.yml` 在生成 `android/` 之后**无条件重写**
  wrapper 配置并 `cat` 出来，构建前再打印一次；源固定为 `services.gradle.org`
  的 `-bin` 包。
- wrapper 配置加上 Gradle 8.9+ 支持的 `retries=5` / `retryBackOffMs=3000`，
  504 由 wrapper 自己退避重试。
- 新增「预热」步骤：按 Gradle 的缓存规则
  （`dists/gradle-<版本>-bin/<md5(url) 的 base36>`）先把分发包下载并解压好，
  构建时根本不需要再联网；失败不影响构建（只是退化成在线下载）。

### 连接：选错 GATT 通道导致「电池查询无应答」

- 根因：耳机同时暴露控制服务（`48090001` 通知 / `48090002` 写）和受保护的
  OTA / 工厂口 `48097303-…`。上一版配对成功之后两个服务都能枚举出来，
  `pickGatt` 取「第一个 4809 服务」，有可能拿到 OTA 口：写进去的命令
  永远没有回包，于是协商在第一次电量查询就失败。
- `BleController.gattCandidates()` 改成按可信度排序：抓包确认的
  `48090002` + `48090001` 最高，`48090000` 次之，`48097303` 永远排最后。
- `Session.connectTo()` 依次尝试候选通道：一个不回包就退订、换下一个，
  直到有一个能完成协商；最后一个保留给「实验室」手动排障。
- 订阅通知后等 250 ms 再发第一条命令（Android 上 CCCD 写完到真正开始推送
  有几十毫秒空窗，第一条命令偶尔会被丢掉）。
- 写入失败时自动换 `write` / `writeWithoutResponse` 再试一次。
- 电量查询没回包时再问一次；两次都没有才算这个帧格式不对。
- 协商日志第一行会打印 service / write / notify 三个 UUID，方便对不上时排查。

### 测试

- `ui_smoke_test` 的 `scrollUntilVisible` 显式指定滚动容器：设置页的地址输入框
  自带一个横向 `Scrollable`，不指定会同时匹配到两个而直接报错。

## 0.8.1 — 2026-11-08

CI 上的两个红灯：一次 APK 构建失败（Gradle 504），以及 4 个失败的测试。

### 构建：Gradle 分发包 504

- `tool/bootstrap.dart` 新增 `_patchAndroidGradle`：把模板里的
  `distributionUrl` 从 GitHub Releases 改到 `services.gradle.org`，
  并换成体积约一半的 `-bin` 包（只需要运行时，不需要源码和文档）。
  Gradle 版本号从模板 URL 里解析，不写死。
- `android.yml` 的构建步骤加 3 次重试（20s / 40s 退避）：
  wrapper 自己不会重试，一次网络抖动不该让整次构建失败。

### 测试 1：0x1B 槽位的「舒适」是错的

- `AncDialect.slotEvo` 的选项表里写着 `2 = 舒适`，但又有一条
  「1–3 都是降噪」的解码兜底，两者冲突：`decode([0x1B, 2])` 先命中选项表
  返回 comfort，永远走不到兜底。
- 按 `AncSlot.evo` 的注释（1–3 降噪 / 4 防风 / 5 环境声 / 6 关）统一：
  删掉 value=2 的舒适档，2/3 由兜底归到 deep。

### 测试 2：异或固件协商失败

- `_probeFraming` 只按明文判断电量，异或固件回的 `45 ^ 0xA5 = 0x88 = 136`
  超出 0..100，被当成「没应答」，协商直接失败。
- 现在拿到回包后先按明文看；超范围就把第一个字节异或 0xA5 再看一次，
  命中即判定 `Framing.v2Xor`（不再多发一轮命令）。`_refineFlavor` 仍会用
  设备名做最终确认。

### 测试 3：只认 v1 的老固件没有降噪控件

- `_probeAnc` 在设备不回 0xC1 时直接把 `anc` 留成 none，整块降噪 UI 消失。
- 现在：若型号档案 `verified` 且只有一个候选方言，无应答也采用它
  （档案是真机验证过的，比一次静默更可信）。

### 测试 4：设置页的开发者卡片找不到

- 设置项变多后「开发者」已在一屏之外，`ListView` 只构建可见项。
  测试改为先 `scrollUntilVisible` 再断言。

## 0.8.0 — 2026-11-08

地址对了、能连上了，卡在下一步：枚举服务时被一个受保护的服务拒绝。

```
Failed to get characteristics for service
48097303-1a48-11e9-ab14-d663bd873d93: AccessDenied
```

- universal_ble 的 Windows 实现会**逐个服务**取特征值，任何一个服务回
  `AccessDenied` 就 `break`，把整个连接判为失败 —— 而这只耳机正好暴露了一个
  需要加密链路才能访问的厂商服务（`48097303…`，多半是 OTA/工厂口）。
- 新增**自动配对再重连**：连接失败且错误是 `AccessDenied` /
  `Failed to get characteristics` 时，先 `UniversalBle.pair()`
  让 Windows 做一次 LE bonding，700 ms 后重连一次。
- 设置 →「我的耳机」新增「配对耳机」按钮，可手动触发（自动失败时用）。
- 设备页在 `AccessDenied` 时补一条人话说明：删掉设备重新配对再连。
- 连接前先 `disconnect` 一次旧链路，避免上一次失败留下的半开连接。

## 0.7.1 — 2026-11-08

退出就真的退出，不在后台留着。

- **Windows**：关窗口（右上角 ×、Alt+F4）时先断开耳机、停掉扫描，再结束进程；
  以前只是窗口消失，进程还挂在任务管理器里，蓝牙也被占着。
- **Android**：在设备页按返回键 = 关闭应用（`SystemNavigator.pop()`），
  而不是把 Activity 缩到后台；在其它分页按返回则先回到设备页。
- **设置 → 新增「退出应用」卡片**：一键断开并退出，不弹二次确认。
- `Session.shutdown()`：停扫描、断连接、停定时器，供退出流程和窗口关闭共用。

## 0.7.0 — 2026-11-08

修一个根因：**这只耳机的经典蓝牙地址和 BLE 地址不是同一个**。
0.6.1 里写进去的是经典地址 `…:b5:14`，WinRT 的 BLE 栈不认识它，
于是启动重连必然失败，报 `Failed to get device`。

- 默认地址改为抓包里确认的 **BLE 地址 `6c:16:29:e7:b5:41`**；
  经典地址 `6c:16:29:e7:b5:14` 保留，只用于识别设备。
- **自动学习地址**：扫描时若某台设备的厂商数据（company `0x07E0`）里带着
  这只耳机的经典 MAC，就认定它是我的耳机，把它当前使用的 BLE 地址记下来并固定。
  换固件/换批次导致地址变化也能自己纠正。
- 「设置 → 我的耳机」填了经典地址时，连接失败会**自动换 BLE 地址重试**，成功后保存正确值。
- 旧版本存下的经典地址在启动时**静默迁移**成 BLE 地址。
- 扫描列表给这只耳机加「我的」徽标（依据同上，不靠名字猜）。
- **连不上时自动补一次短扫再重试**：WinRT 的 `FromBluetoothAddressAsync` 只认
  系统「见过」的地址，扫 3–4 秒相当于先让它看见这台设备；启动重连失败时也会走这条路。
- 设备页在错误里出现 `Failed to get device` 时补一句人话解释。
- 设置里字段名从「MAC 地址」改成「BLE 地址」，helper 明确说不要填「唯一标识符」。
- `docs/TROUBLESHOOTING.md` 重写：用抓包证据说明两个地址的关系。

## 0.6.1 — 2026-11-08

把这一只耳机写成默认值：不用扫描，装上就直连。

- **内置地址** `6c:16:29:e7:b5:14`（EDIFIER Fit900NB Turbo），首次启动即视为已固定；
  启动时直接用它重连，名字也用内置的（Windows 的 BLE 侧常常不给名字）。
- 点「取消固定」会记住这个选择（`targetMacCleared`），下次启动**不会**又填回去。
- 扫描页空状态多一个「连接我的耳机 + 地址」按钮：列表空着也能一键连。
- 扫描页空状态加一段 Windows 说明：经典蓝牙绑定 ≠ BLE 绑定。
- 设置 →「我的耳机」在值为内置地址时给出提示（可直接保存并连接）。
- 新增 `docs/TROUBLESHOOTING.md`：怎么从 `Get-PnpDevice` 的 `InstanceId`
  里读 MAC、怎么判断 BLE 有没有绑定（看 `BTHLE\DEV_<mac>`）、失败怎么处理。

## 0.6.0 — 2026-11-08

只为一台耳机服务：扫描不到时的出路。协议层未改动。

### 新增

- **按 MAC 直连**：设置 →「我的耳机」填一次地址，或扫描页右上角「MAC 直连」当场填。
  不经过广播，直接用 `connect(address)` 建 GATT —— 耳机被 Windows 占着、不再广播时，
  这是唯一可靠的路。
- **连接成功即自动固定地址**，下次启动优先用它重连，不再依赖上一次扫描是否成功。
- **扫描页加「系统设备」来源**：`UniversalBle.getSystemDevices()`（WinRT 里
  ConnectionStatus=Connected 的集合），列出系统当前握着的设备，不受广播影响。
- 列表里每台设备**永远显示地址**，名字为空也认得出来；已固定的那台有 📌 标记。
- 设备页空状态：固定过地址后多一个「连接我的耳机」按钮。

### 修复

- **扫描结果被提前筛掉**：以前在 `onScanResult` 里就按「名字/服务像不像漫步者」过滤，
  而 Windows 的广播里经常没有名字（名字在另一条 GAP 记录里），
  于是耳机明明在广播、列表却是空的。现在全量收下，过滤交给「只看漫步者」开关（默认关）。
- 扫描页副标题改成「发现 N 台 · 未过滤 M 台」，空列表时能区分「一条广播都没收到」
  和「收到了但不是耳机」。
- `startScan` 默认参数改为收全量（`all: true`），与界面上的过滤解耦。

### 地址归一

- `BleController.normalizeAddress` 接受 `AA:BB:CC:DD:EE:FF`、`AA-BB-…`、`aabbccddeeff`、
  带空格换行的粘贴文本，以及 iOS/macOS 的平台 UUID；统一成平台要的小写冒号形式。
  新增 `test/address_test.dart` 覆盖这些写法。

## 0.5.0 — 2026-11-08

品牌色跟着新版漫步者图标换成蓝色，另修一轮健壮性问题。

### 配色

- 主色 `#E0243A` → **`#0088C9`**（直接从新版品牌图标上取的色），深一档 `#005A85`，
  深色主题前景用 `#45B6EE`（`#0088C9` 在深底上只有 4.6:1，小字偏暗）。
- 红色只留给「危险 / 错误」（关机、断开、蓝牙报错），不再参与选中态与主操作。
- 深色底也带了一点蓝倾向（`#0C0F13` / `#151920`），截图里不再有暖灰和蓝色的撞色。
- 应用图标（Windows `.ico`、Android launcher、1024/512/256 PNG）按新品牌色重绘，
  `tool/make_icons.py` 里的调色板同步更新，跑一次脚本即可复现。

### 修复

- 偏好里存着旧版本/损坏的值时，`SegmentedButton` 的 `selected` 不在 `segments` 里会
  直接断言崩在设置页。现在读取时校验语言与主题，非法值回落默认。
- `setThemeMode` 也加了白名单校验，外部传错值不会写进偏好。
- 启动页的品牌方块改用与侧边栏相同的渐变（之前是纯色方块）。

## 0.4.0 — 2026-11-08

设置页 + 一轮 bug 修复。命令字与 payload 字节没有变化，改动集中在界面、会话生命周期与文本截断。

### 新增

- **设置 → 开发者**：头像 + 署名 `infinite`。头像打包为 `assets/branding/avatar.jpg`
  （解码时限制在 224px，不把原图整张读进内存），加载失败时回退到品牌渐变 + 人形图标。
- 版本号收拢到 `lib/app_info.dart` 的 `kAppVersion`，「关于」不再硬编码 `0.3.0`。

### 修复

- **实验室**：未连接时快捷指令按钮是灰的，点了不再「静默什么都不发生」。
- **实验室**：移除 `0xC8`（MAC）快捷指令 —— 对已验证的 Fit900 不发这条命令，
  需要时仍可在命令框手动输入。
- **设置**：「连接时深度探测」卡片里开关标题与卡片标题同名，改成「启用深度探测」。
- **设备页**：音效卡的锁定条件改为「读不到音效 **且** 场景不是音乐」。
  之前只要没读到就锁死，还提示「切回音乐」，在音乐场景下方向是反的。
- **扫描**：扫描 20 秒后自动停止，不再让射频一直开着、界面永远停在「扫描中」。
- **扫描**：底层 `startScan` 抛错时复位 `_scanning`，否则按钮会卡在「停止」。
- **连接**：主动断开后，迟到的链路事件不再弹出误报的「已断开」。
- **重命名**：按 UTF-8 边界截断到 30 字节，不会再把一个汉字切成两半发给耳机。

## 0.3.0 — 2026-11-08

界面重做（协议层未改动）。

### 设备页

- 顶部只留**设备名 + 电量**：去掉「协议已在真机验证」提示卡、去掉 `FW 1.0.3 · MAC`
  一行、去掉 `v2` / `ANC 0x2F` 两个技术徽章。
- 换成耳机自带的**三个金标**：Hi-Res Audio、Hi-Res Audio Wireless、HWA。
- 降噪变成首屏主卡：当前模式图标 + 文案 + 五档图标化选项；环境声等级**就地展开**，
  不再单独弹一张卡（切换模式时下方内容不再跳动）。
- 音效 6 档改成 3×2 图标网格；被场景接管时置灰并显示锁。
- 场景 3 档带图标；LDAC、设备信息、管理收进默认折叠的「高级」。
- 连接中显示骨架屏；断开时是插画空状态。

### 全局

- 新的颜色与排版体系：品牌色只用于选中/主操作，香槟金用于认证标；删掉原来的
  紫色徽章；数字统一等宽字形（电量变化不再抖动）。
- 卡片圆角 20 / Hero 26，间距统一到 4·8·12·16·20·28 栅格。
- 动效：电量环补间、模式名淡入上移、选项块颜色过渡、折叠区展开、页面转场。
- 宽屏（≥980）设备页改两栏：左降噪 + 场景，右音效 + 高级；窗口可拉宽到 1180。
- 扫描页与设置页跟着换新：设备行、过滤开关、空状态插画、分段控件。
- 新增界面烟囱测试 `test/ui_smoke_test.dart`（宽/窄屏、折叠区、空状态、其余三页）。

## 0.2.0 — 2026-11-08

**协议从「推断」变成「真机确认」。** 依据：Fit900NB Turbo 固件 1.0.3 的 Android HCI 抓包
（`BT_HCI_2026_1108_142340.cfa.curf`，14:29:35–14:33:08），把官方 App 的每个档位操作与字节逐一对照。

### 修正（旧版本按同代型号猜的，全是错的）

- 降噪槽位：`0x1B / 0x10 / 0x17` → **`0x2F`**
  - 1 深度 / 2 舒适 / 3 防风 / 4 环境声 / 5 关闭
  - 环境声等级直接是 1–3（突出人声 / 平衡 / 突出背景声），**不是** `6+level`
  - `0xCC` 读（空 payload）只回 `[2F, 模式]`；要读等级得发 `0xC1 [2F 04]`，回 `[2F 04 等级]`
- `0x08 / 0x09` 不是「游戏模式开关」，而是**场景**：0 音乐 / 1 游戏 / 2 空间音效
  - 非音乐场景下 `0xD5` 回 `0xFF`、`0xC4` 无效 —— 音效被场景接管，界面置灰
- LDAC 不走 `0x48 / 0x49`，而是通用设置通道 **`0x91 / 0x92` 的 `0x11` 子项**
  - 0 关 / 1 44.1&48 kHz / 2 96 kHz；写回包是 `[0x0C, 档位]`
- 音效数值与名称顺序不对应：0 纯正 / 1 动感 / 2 人声 / 3 低音增强 / 4 高音增强 / 5 发烧友
  - 官方 App 的排列顺序：人声 → 低音增强 → 动感 → 纯正 → 高音增强 → 发烧友

### 新增

- `Profiles.fit900nbTurbo`：`framingOrder: [v2]`、`ancCandidates: [slotFit900]`、`verified: true`，
  并带 `autoProbe: true` —— 连接后直接读控制项，不用手点「立即探测」。
- 设备页顶部的「协议已验证」说明；场景与 LDAC 改成三选一，音效被场景锁定时显示锁图标。
- `AmbientLevel` / `Scene` / `LdacMode` 常量与中英文案。
- 单元测试：用抓包里的**真实字节**做断言（`AA EC C1 00 02 2F 02 8A` 等 5 条），
  假耳机按真机行为回包（含 `0xCC` 只回 2 字节、`C1 [2F 04]` 回等级、非音乐场景 `D5 → FF`）。
- `docs/PROTOCOL.md` 重写为确认版；`docs/CAPTURE.md` 换成「已确认命令 + 换型号怎么抓」；
  `tool/decode_btsnoop.py` 重写（按方向拼流 + 用校验和切帧，明文/异或都能吃）。
- 对已验证型号不再发未确认的 `0xC8`（读 MAC），MAC 栏回退到系统 BLE 地址。

### 兼容

- 其他漫步者型号仍走运行时协商（先定帧格式、再逐个试降噪槽位），行为不变；
  `deepProbe` 默认关闭，避免把陌生固件发重启。

## 0.1.1 — 2026-11-08

- 新增 `docs/CAPTURE.md`（nRF Connect 手动探测 + Android HCI 抓包两条路）。
- 新增 `tool/decode_btsnoop.py`：把 btsnoop 抓包解成漫步者的收发记录。

## 0.1.0 — 2026-11-08

- 首个版本：Flutter 双端（Windows / Android arm64-v8a），电量、降噪、音效、重命名、关机、
  实验室页；三支 GitHub Actions 工作流直接出 APK / EXE。
