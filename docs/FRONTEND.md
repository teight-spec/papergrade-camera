# 原生界面与无障碍约定

Papergrade 的交互界面分别由 Android 原生 View（Java）与 iOS 原生 SwiftUI 实现，不依赖 WebView 或跨平台框架。以下七条约束覆盖日常使用与辅助技术下最容易遗漏的运行时问题。

## 七项约束

1. **焦点可见。** Android 上所有可交互控件（按钮、底片卡片、相纸试条、取景器与快门）在获得键盘或方向键焦点时必须绘制高对比度边框（`state_focused` / `onDrawForeground` / `GridView` selector）；iOS 保持系统焦点与 VoiceOver 焦点框完整可见。
2. **减弱动态效果。** Android 通过 `ValueAnimator.areAnimatorsEnabled()` 尊重系统的动画时长缩放设置，关闭水波纹过渡并缩短对焦提示留存；iOS 通过 `@Environment(\.accessibilityReduceMotion)` 关闭非必要过渡，并对 `CAShapeLayer` 图层更新禁用隐式动画。
3. **异步状态完整且有文字。** 每个异步加载区域（底片列表、缩略图、全尺寸预览、相纸试条、阶调计算、导出保存）都要显式区分加载、空态、失败与部分失败，并用可读文字与无障碍状态说明，不只依赖图标或颜色。
4. **不确定状态直说。** 读取未完成时不显示 `0 张底片`；曝光补偿调整中显示 `EV …` 并朗读「正在调整曝光」；历史底片缺少拍摄配方记录时标明「配方未知」；总采样数为 0 时输出「未知」而非 `0.0%`。
5. **触控目标与可读性。** Android 交互控件不小于 48dp，iOS 不小于 44pt 并显式扩展命中区域（`.contentShape(Rectangle())`），相邻控件保留间距；文字响应系统字号缩放（Dynamic Type / `fontScale`），不硬编码微小字号或过度压缩。
6. **无障碍树干净。** 自定义绘制的 View / SurfaceView / ImageView 必须声明 `setContentDescription` 或 `IMPORTANT_FOR_ACCESSIBILITY_NO`；装饰性分割线、图标和图表在双端均对屏幕阅读器隐藏；状态变更与错误提示通过 Live Region（Android）或 `UIAccessibility.post(.announcement)`（iOS）及时播报。
7. **动作与反馈同名。** 按钮写「保存黑白印相到「照片」」，确认提示即写「黑白印相已保存到「照片」」；按钮写「删除底片」，进行中、成功与失败提示统一使用「删除」，不中途换词。

## 平台对照

| 维度 | Android (`android/app/.../camera/`) | iOS (`ios/Papergrade/`) |
| --- | --- | --- |
| 色彩令牌 | 统一定义于 `StudioUi.java`，由 `tests/test_design_palette.py` 校验对比度 | 统一定义于 `Ink.swift`，由 `tests/test_design_palette.py` 校验对比度 |
| 焦点与语义 | `StudioUi.focusableSurface` / `focusOutline`、`FinderSurface.onDrawForeground`、`getAccessibilityClassName` | `.accessibilityLabel` / `.accessibilityValue` / `.accessibilityHidden(true)` |
| 动效控制 | `StudioUi.reduceMotion()`（`ValueAnimator.areAnimatorsEnabled()`） | `@Environment(\.accessibilityReduceMotion)`、`CATransaction.setDisableActions(true)` |
| 触控与排版 | ≥ 48dp，`sp` 字体与 `fontScale` 自适应列宽 | ≥ 44pt + `.contentShape(Rectangle())`，Dynamic Type 与 `isAccessibilitySize` 切换布局 |

## 静态检查

`scripts/check_frontend.py` 在 Android 与 Apple CI 任务中自动运行，校验：

- Android 自定义 `View` / `SurfaceView` / `ImageView` 子类均显式提供无障碍描述或声明为装饰；
- Android 界面层保留 `state_focused` 焦点样式与 `areAnimatorsEnabled` 减动效检查；
- iOS 界面层声明 `accessibilityReduceMotion` 与装饰性 `.accessibilityHidden(true)`，且不使用已弃用的旧式 `Alert(` 构造器。
