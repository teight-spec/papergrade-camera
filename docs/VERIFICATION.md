# 已验证与尚未验证

| 层面 | 可复查的事实 | 边界 |
|---|---|---|
| 参考算法与两套原生实现 | [首轮公开构建](https://github.com/teight-spec/papergrade-camera/actions/runs/46651845551) 的 Swift 与 Java 像素基准均通过：147,456 个判断，SHA-256 为 `09f31153ce448bada919dc10886f92c20a24a0b4bb93975ef52e2c4b9a137844`。 | 同输入的算法一致；不是两款手机镜头相同的证明。该轮整体并非全绿。 |
| Apple 真实 SDK | 在 [16b7db3 的公开运行](https://github.com/teight-spec/papergrade-camera/actions/runs/46652626657/job/142660961297) 中构建了 iphoneos 与 iphonesimulator release，启动模拟器 app，再执行宿主化 XCTest。 | 该轮使用 Xcode 16.4，是兼容性证据，不是当期商店 SDK 或真机摄影凭证。 |
| 真实文件 | ArchiveChecks 用带 GPS/EXIF 的定向 JPEG 走了私有底片写入、生成四种相纸印样、重新打开、取消、清理前后、PNG 元数据剥离与精确像素验证；变更前后源 JPEG 一致。 | macOS Image I/O 与模拟器测试不是 iOS 系统 Photos 写入实测。 |
| Android 构建与基础软件 | 同一轮 [Android 作业](https://github.com/teight-spec/papergrade-camera/actions/runs/46652626657/job/142660961923) 的 JVM 单元测试、无发行签名的 release 构建、仪器测试编译与 lint 均已通过。 | 构建、虚拟设备上的 JPEG/PNG、真实光学和发布签名分别计。 |
| 已修的真实边界 | 临时导出 PNG 的生命周期审读和回归发现，系统会把同一路径解析成不同前缀；用应用生成的 UUID 跟踪活跃导出后，清理不再删除待 PhotoKit 提交的成片，失败和重启后仍能清理弃件。 | 不以一次成功保存推断低空间、多厂商、长时间拍摄皆无问题。 |
| 消费级发行 | **未放行**。没有商店 Release、签名制品或个人手机安装声明。 | 两端物理镜头、低光与高动态实拍、续航/发热、VoiceOver/TalkBack、真实相册授权与写入、受控签名和分发均保留。见[清单](RELEASE-GATES.md)。 |

后续提交的构建状态以 [Native acceptance](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml) 对应 SHA 为准。不要用较早提交的通过结果替代当前版本。
