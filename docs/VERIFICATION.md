# 已验证与尚未验证

| 层面 | 可复查的事实 | 边界 |
|---|---|---|
| 参考算法与两套原生实现 | [首轮公开构建](https://github.com/teight-spec/papergrade-camera/actions/runs/46651845551) 的 Swift 与 Java 像素基准均通过：147,456 个判断，SHA-256 为 `09f31153ce448bada919dc10886f92c20a24a0b4bb93975ef52e2c4b9a137844`。 | 同输入的算法一致；不是两款手机镜头相同的证明。该轮整体并非全绿。 |
| Apple 真实 SDK | [d795f10 的公开运行](https://github.com/teight-spec/papergrade-camera/actions/runs/46656864210/job/142675590514) 用 Xcode 26.6、iOS 26.5 SDK 构建两个原生 release，生成未签名手机 XCArchive；软件 iPhone 安装并启动，宿主化 XCTest 两项全部通过。 | 另有 [Xcode 16.4 兼容性记录](https://github.com/teight-spec/papergrade-camera/actions/runs/46652626657/job/142660961297)。当期 SDK 和模拟器不能证明真机光学或授权分发。 |
| 真实文件 | ArchiveChecks 用带 GPS/EXIF 的定向 JPEG 走了私有底片写入、生成四种相纸印样、重新打开、取消、清理前后、PNG 元数据剥离与精确像素验证；变更前后源 JPEG 一致。 | macOS Image I/O 与模拟器测试不是 iOS 系统 Photos 写入实测。 |
| Android 构建与基础软件 | [Android 36 作业](https://github.com/teight-spec/papergrade-camera/actions/runs/46656864210/job/142675589781) 已通过 JVM、lint、未签名 APK 和 AAB、16 KB 对齐检查。四项 Android 16 测试中第四项屏幕取样拦截偏色。修复后的[重测作业](https://github.com/teight-spec/papergrade-camera/actions/runs/46659379737/job/142684447985)运行四项全部通过；覆盖屏幕精确灰阶、真实 CameraX 虚拟后摄、点快门后重新打开底片和改印，再经 MediaStore 独立读回公开 PNG。 | [修复](https://github.com/teight-spec/papergrade-camera/commit/dc67ee70313149c927ec26ca94c2a9f03d1d590e)显式使用八位 RGBA 表面，避免默认 RGB565 的不对称通道精度。以该 SHA 之后的重测为准；不会用 JVM 结果替代显示表面验收。 |
| 已修的真实边界 | 临时导出 PNG 的生命周期审读和回归发现，系统会把同一路径解析成不同前缀；用应用生成的 UUID 跟踪活跃导出后，清理不再删除待 PhotoKit 提交的成片，失败和重启后仍能清理弃件。 | 不以一次成功保存推断低空间、多厂商、长时间拍摄皆无问题。 |
| 消费级发行 | **未放行**。没有商店 Release、签名制品或个人手机安装声明。 | 两端物理镜头、低光与高动态实拍、续航/发热、VoiceOver/TalkBack、真实相册授权与写入、受控签名和分发均保留。见[清单](RELEASE-GATES.md)。 |

后续提交的构建状态以 [Native acceptance](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml) 对应 SHA 为准。不要用较早提交的通过结果替代当前版本。
