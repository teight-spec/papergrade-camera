# 发布门槛（工程验收，不是商店上线声明）
分清四件事：代码存在 / 原生构建成功 / 系统与硬件验收 / 可安装发行。一次通过不能代替下一步。没有实机证据时，不发 Release、不上传商店、不把工程当成可以直接装在手机上的 App。

## 可重复的实验
1. Python 金样、控制点和粒度分布；生成双端代码后 clean diff。
2. Swift 与 Java 核心回放分别作 147456 像素逐字节比对。Apple Image I/O 以可重复生成的原始色卡输出 16 种相纸与滤镜组合。图表不能证明传感器正确。
3. Android JVM tests、原生 release 构建（无上架签名）和 instrumented-test APK 编译。main 推送运行临时模拟器；手动触发也可勾选 instrumented acceptance。虚拟后摄测试实际触摸快门、经 CameraX 采集、重新打开该张 JPEG 并导出相册 PNG，不使用真实摄像头；模拟器只检验软件假设，不证明物理镜头。
4. Apple 编译 iPhone 与 simulator 两个 SDK；独立 Image I/O / 私有仓库测试；没有授权不创建/导入任何商店身份。构建日志必须对应具体 commit。

## 真实使用放行表
至少一台有真摄像头的 iPhone 和两台不同 Android 厂牌、含一台低内存中端机。记录 OS/镜头/曝光尺寸、版本 SHA、通过/失败与恢复步骤；不收集用户私人照片。
- 冷启动，拒绝相机，仍能打开已有底片；在设置里改为允许，回来能拍。系统撤销时不死循环。无相机时不能把静态画面伪装成取景器。
- 真实后置主摄，以及仅有前摄的 Android 设备上的已标注回退模式（没有前后切换按钮；iPhone 仅后摄），横竖、仰拍、低照、背光与高反光物体，人物及高反差几何边界；验证最后看到的构图不是无提示的裁切。手动/自动旋转、打断/回前台，多次快门不会重复或丢失。
- 站在真实场景中由取景连续拍两张，不经冲印导航；回看最新号，返回相机仍保留取景配方，新快门须等新帧。强退与重开、翻转方向、拒绝权限、删除最新版、缩图损坏和空册状态不会指到旧片；在大字号和单手操作时仍能打开印样。
- 拍 20 张，切后台/强退后重开，仍有正确数量和方向。改变相纸与镜片，原 JPEG 内容不变；四张试条是当前曝光，不是通用样片；不同输出开成四种相纸辨识度足够但灰阶没有断带。
- 选择有偏边暗纹、白纹的一张横向和一张纵向底片，验证试条默认整张、选一个部位四张一致，旋转和大字号不把两个控件混成同一手势；换纸后保存仍是未裁取的整幅。
- 用一张有刻意低调暗纹和逆光白布的照片，展开阶调；在中性底片和当前印相间反复对读，切换相纸、滤镜和颗粒后只有当前输出改变。比较时不能误存中性参考，折叠不保留第二张预览。检查精准控制、字体放大及触摸和朗读表达。校样的取样不是 RAW 或原尺寸印相的读数。
- 两个平台只写相册（不要求读取整库、麦克风、定位或账号）。拒绝相册/剩余空间不足，底片仍可重试；公共导出必须真实存在、方向正确且不带 GPS。删应用底片后，已经导出的照片仍在系统相册。
- 实机计时：记录冷启动到首帧、快门到持久化、1200 万像素到导出、预览掉帧与发热，至少 30 次取 p50/p95；目标为首帧 p95 < 2s，快门落盘 p95 < 2s，交互不因处理图片卡住超过 100ms。指标是目标，不是测量结果。
- 语音朗读、增大字体、单手触控、小屏、强光、相册百张滚动与内存压力；无障碍状态不可仅依赖颜色。
- 分发：测试构建不是消费级安装包。Android 商业发布需受控 release 签名与升级演练；iOS 需合法签名与实际 TestFlight/商店或授权开发设备分发。未获所有者授权不代办证书、入驻付款或提审。

## 当期商店构建条件，不等同于签名或获准上架
2026-12-01 核对：[Google Play 新应用 target API](https://support.google.com/googleplay/android-developer/answer/11926878) 目前要求手机应用面向 API 36 或以上；[Apple 上传 SDK 要求](https://developer.apple.com/support/upcoming-requirements/requirement-20260428a) 要求 Xcode 26+ 及 iOS 26+ SDK。**编译环境与最低支持系统不是一回事**：本项目仍支持 Android 10+ 与 iOS 16+。CI 使用标准公开 runner 测试现代 SDK；无证书、不上传商店，也未完成应用审查。正式上传当日需要重新核对政策和数据声明。

Android CI 还按[官方 16 KB 页规范](https://developer.android.com/guide/practices/page-sizes)检查 release APK 的 zip 边界和包内 64 位共享库的 PT_LOAD 对齐值；这是包结构检查，不可代替实际 16 KB 页设备试机。

为避免“能构建”却不能归档，`scripts/stage-android.sh` 生成并检查未签名 [Android App Bundle](https://developer.android.com/guide/app-bundle)；`scripts/stage-ios.sh /absolute/new/Papergrade.xcarchive` 归档未签名 iPhone 应用。标准 CI 只验证这些结构、不会上传商店、不会提供误导性的“安装包”。实际交付签名需独立审批。

Apple 隐私清单对取景帧和快门的应用内经过时间计时声明[用途 35F9.1](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype)。App 不上传这些时钟值。构建后检查归档内的声明；此声明不是收集用户数据的许可。
