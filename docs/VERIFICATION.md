# 已验证与尚未验证

| 层面 | 可复查的事实 | 边界 |
|---|---|---|
| 参考算法与两套原生实现 | [首轮公开构建](https://github.com/teight-spec/papergrade-camera/actions/runs/46651845551) 的 Swift 与 Java 像素基准均通过：147,456 个判断，SHA-256 为 `09f31153ce448bada919dc10886f92c20a24a0b4bb93975ef52e2c4b9a137844`。 | 同输入的算法一致；不是两款手机镜头相同的证明。该轮整体并非全绿。 |
| Apple 真实 SDK | [d795f10 的公开运行](https://github.com/teight-spec/papergrade-camera/actions/runs/46656864210/job/142675590514) 用 Xcode 26.6、iOS 26.5 SDK 构建两个原生 release，生成未签名手机 XCArchive；软件 iPhone 安装并启动，宿主化 XCTest 两项全部通过。 | 另有 [Xcode 16.4 兼容性记录](https://github.com/teight-spec/papergrade-camera/actions/runs/46652626657/job/142660961297)。当期 SDK 和模拟器不能证明真机光学或授权分发。 |
| 真实文件 | ArchiveChecks 用带 GPS/EXIF 的定向 JPEG 走了私有底片写入、生成四种相纸印样、重新打开、取消、清理前后、PNG 元数据剥离与精确像素验证；变更前后源 JPEG 一致。 | [只添加 Photos 的独立验收](https://github.com/teight-spec/papergrade-camera/actions/runs/46661144570/job/142690704124)：临时 iPhone 模拟器未授予读相册权限，PhotoKit 确认写入后，测试宿主从该模拟器的系统 DCIM 中独立读回了唯一新增、字节完全一致的 PNG。没有读取个人相册；真实手机授权弹窗、iCloud 同步和低空间仍须验证。 |
| Android 构建与基础软件 | [Android 36 作业](https://github.com/teight-spec/papergrade-camera/actions/runs/46656864210/job/142675589781) 已通过 JVM、lint、未签名 APK 和 AAB、16 KB 对齐检查。四项 Android 16 测试中第四项屏幕取样拦截偏色。修复后的[重测作业](https://github.com/teight-spec/papergrade-camera/actions/runs/46659379737/job/142684447985)运行四项全部通过；覆盖屏幕精确灰阶、真实 CameraX 虚拟后摄、点快门后重新打开底片和改印，再经 MediaStore 独立读回公开 PNG。[后续记录](https://github.com/teight-spec/papergrade-camera/actions/runs/46661144570/job/142690703484)逐项解析报告，验证均不是 skip。 | [修复](https://github.com/teight-spec/papergrade-camera/commit/dc67ee70313149c927ec26ca94c2a9f03d1d590e)显式使用八位 RGBA 表面，避免默认 RGB565 的不对称通道精度。以该 SHA 之后的重测为准；不会用 JVM 结果替代显示表面验收。 |
| 已修的真实边界 | 临时导出 PNG 的生命周期审读和回归发现，系统会把同一路径解析成不同前缀；用应用生成的 UUID 跟踪活跃导出后，清理不再删除待 PhotoKit 提交的成片，失败和重启后仍能清理弃件。 | 不以一次成功保存推断低空间、多厂商、长时间拍摄皆无问题。 |
| 普通字号的竖屏快门 | 私下用原生 SwiftUI 控件和既定 390×742、320×570 视口做静态校样（非手机屏幕截图）。有曝光补偿行时，早期版本会截断快门；按控件固有高度布置后，76 点快门、印样册和调配标签都在首屏，底边留 12 点。固定尺寸、弱化字体或把整台相机改成滚动页都不是解法。 | 该校样只回答布局，不表示已在真机测过安全区、屏幕亮度或 VoiceOver；没有分发校样图。 |
| 同景阶调校样 | 两种配方的 137×83 彩色校样各配对取样 10,624 点；独立 Python、Swift、Java 对两组 32＋32 桶的固定摘要比对。另检查真实定向 JPEG 的校样像素、原件/单次保存边界和快速切换不接受过时回调。原来的 147,456 成像字节黄金值不更改，新增 6,144 个中性参考字节。 | 取样来自屏幕校样，不是 RAW、传感器余量或原尺寸导出统计。屏幕测量、设备性能和真实无障碍仍需实体设备。详见[阶调验收](NEW-TONAL-PROOF.md)与主线 CI。 |
| 连续拍摄与最近底片 | [旅程评审](JOURNEY-REVIEW.md)固定了两张连续拍、持久编号直达、暗房回原处、冷重开/删除与异步回调防串号的验收。私下用真正的 SwiftUI 布局/控件与程序生成的档案缩印，核对 320×570、390×742 的完整快门及空态与实图的布局稳定。 | iPhone 原生宿主使用生成的 JPEG，不称为真实拍摄；Android AVD 的拍照路径是虚拟后摄。两端光学、弱视朗读和人体工学仍待实机。 |
| 同一区域四张相纸 | [试条方案](PROOF-REGION.md)复现旧 iOS 中心裁掉边纹与 Android 整幅微缩。原始 EXIF #1/#6 选择同一部位做四个真实相纸样，试条位置与小样纸面按钮独立，主画幅与成片原尺寸不受样片局部影响。 | 合成 JPEG、原生像素与虚拟回归仅说明画幅、操作和存储边界；小字体、弱视、真实画面难辨区域仍要真机与摄影任务验收。 |
| 消费级发行 | **未放行**。没有商店 Release、签名制品或个人手机安装声明。 | 两端物理镜头、低光与高动态实拍、续航/发热、VoiceOver/TalkBack、真实相册授权与写入、受控签名和分发均保留。见[清单](RELEASE-GATES.md)。 |

后续提交的构建状态以 [Native acceptance](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml) 对应 SHA 为准。不要用较早提交的通过结果替代当前版本。
