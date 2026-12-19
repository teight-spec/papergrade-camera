# 纸阶 · Android

原生 Java / CameraX，相机、接触印样、印放台三个界面。Android 10 (API 29) 起，编译及目标 API 均为 36（Android 16）。没有账号、网络权限、定位权限、麦克风权限、存储读取权限或分析服务。只有打开取景器才需要相机权限。底片和配方始终保存在应用的私有、不参与备份的文件夹内；保存成片不会备份它们。**卸载或清除应用数据会移除底片；系统相册里已经保存的成片不受影响。**

## 构建

打开此 `android/` 目录（不是仓库根目录）。使用 JDK 17、Android SDK Platform 36 和 Build Tools 35.0.0。Gradle Wrapper 8.13 已包含小型启动器；第一次构建需要联网下载工具和 Maven 依赖，拍摄和印放不需要互联网。没有发布签名密钥或市场配置。开发 APK 用构建机的普通 debug 签名，与正式发布签名不同。

```sh
./gradlew --no-daemon :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest
# 有 Android 10+ 测试设备、USB 调试授权、adb 时：
./gradlew :app:connectedDebugAndroidTest
# 在 Android Studio 点 Run；或只对已授权的测试机安装：
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

Windows 使用 `gradlew.bat`。测试包括：无实时时间等待的取景期满、恢复和换绑验证，8 种 EXIF 排列及旋转后的分区读取、PNG 解码与 CRC、真实 Android JPEG/PNG/EXIF 编解码、发布与取消、删除本地底片不动成片，以及从实际启动界面进出印样。仪器测试只制作合成测试图（含测试 GPS 的私有 JPEG 用来验证清理），短暂写入属于测试的系统相册行，再自行清除；不代替实拍。

固定版本来源：[CameraX 1.7.0](https://developer.android.com/jetpack/androidx/releases/camera#1.7.0)、[Activity 1.12.4](https://developer.android.com/jetpack/androidx/releases/activity#1.12.4)、[Core 1.17.0](https://developer.android.com/jetpack/androidx/releases/core#1.17.0)、[AGP 8.13.2 与 JDK / Gradle 兼容表](https://developer.android.com/build/releases/agp-8-13-0-release-notes)。POSIX / Windows 脚本及 Wrapper JAR 来自 [Gradle v8.13.0](https://github.com/gradle/gradle/tree/v8.13.0)，[许可证及上游告知](gradle/wrapper/legal/LICENSE.gradle.txt)。依 [Gradle 官方校验和](https://gradle.org/release-checksums/)，已核对 JAR SHA-256：`81a82aaea5abcc8ff68b3dfcb58b3c3c429378efd98e7433460610fecd7ae45f`；`gradle-8.13-bin.zip` SHA-256：`20f1b1176237254a6fc204d8434196fa11a4cfb387567519c61556e8710aed78`。

## 拍摄与印放

- 首拍默认为银盐 / 全色 / 无颗粒。圆形快门直接拍摄 CameraX 的质量优先 JPEG，不拿预览凑数。取景器以等位深 RGBA8888 背景呈现真实计算后的黑白帧，防止系统默认 RGB565 给灰阶带入偏色；尚未准备好、设备不允许或黑白分析中断时不会退回彩色。默认后镜头；没有后镜头时才用前镜头，在取景器标明「前置 · 非镜像」。iOS 版目前只使用后镜头。
- 可直接切换四种相纸；「配方」切换色滤或颗粒。点按取景画面会将坐标透过实际的裁切、旋转和留边映射到对焦与测光点；是否支持由镜头报告。可用镜头另有真正的硬件 EV 加减，每步与器材一致，范围同时受设备与 ±1 EV 限制。相机确认补偿成功并给出新黑白画面以后才允许拍摄。重新打开镜头后以相机的当前曝光值为准。
- 每张耐久入册后留在相机，快门始终居中。左侧「回看」只显示最近一张已提交底片的本机黑白缩图与短编号；缩图读取失败仍可凭编号打开，未入册则不会假装有图。标题栏「印样」独立进入接触印样，相机权限被拒时也能用。两条入口打开同一个印放台，分别返回相机或接触印样。
- 在「印样」或「回看」打开一张，四张可点击的小试条都来自这张私有初拍。试条位置默认「整张」；菜单可放大同一处方位，整幅预览的细框只作定位。选纸、阶调对照、底片和导出仍是整张。相纸改变明暗，滤镜改变各色物体之间的相对明度，颗粒有稳定的底片种子。印放会记住此片的最后配方，永不改写 JPEG。
- 「阶调」默认折叠；展开才在屏幕校样上以同一位置最多取样 128 × 128 点，显示 32 档同尺度的「底片灰阶」和「当前印相」，读屏每条报一次暗端与亮端。看底片参考就在同一画框切到中性 JPEG 灰度（无相纸、滤镜、颗粒），回当前印相才可保存。这不是 RAW 传感器余量或曝光评级。
- 「保存成片」按底片方向输出**原像素尺寸的单通道 8 位无损 PNG**，到 `Pictures/Papergrade/`，不复制相机元数据或 GPS。系统相册确认发布后才报告成功。PNG 往往比 JPEG 更大；旋转过的大底片可能花数秒或更久。保存时按返回可取消，不会丢掉底片。重复保存会新建成片。
- 同一 CameraX [ViewPort/UseCaseGroup](https://developer.android.com/media/camera/camerax/configuration#crop-rect) 对齐取景和拍摄的传感器区域；画面只等比缩放、留边，不为填满控件裁切。预览低分辨率、厂商拍照处理与显示缩放导致它不是最终像素的逐点预言。只在当前界面使用摄像头。[旋转与 EXIF](https://developer.android.com/media/camera/camerax/orientation-rotation) 分别处理显示方向及按快门时的实际持机方向。

## 内部约束

- 流程使用单线程拍摄文件队列、独立串行取景、印放预览、发布工作线程。CameraX 丢旧帧；每次会话、配方、曝光补偿和显示方向均有新旧检查。已显示帧自收到起有效 1.5 秒；超时盖住旧画面、禁用快门，同一配方的新帧到达即恢复，不用重开。首次打开镜头仍保留 10 秒启动宽限。准备文件后下达拍摄前复核按快门时的原帧，过期不偷拍；底片日期仍取按下快门的时刻。纸面用仓库共用规格生成的 `PapergradeFilm`，不是只取亮度通道。
- 私有负片在同一卷中以目录重命名发布。先写配方、JPEG 和完成标记；重启恢复已完成的底片、清理未拍完的临时项。最近底片每次提交只广播一个 UUID；重开时从恢复后的目录逐项读小元数据，不排序或载入整库，也不新建索引。相机可选缩图在非拍摄写入线程只读，长边最多 288，既不会阻塞快门写入，也不会复建已删目录。没有易丢失的单一图库索引；原片与缩图分开。删除前再次确认。
- 小图按解码采样率封顶；同一小色板计算大预览和四档试条。成片优先使用一个满足保守堆预算的解码缓存，大文件转为区域解码 + 像素分带 + PNG 流。无第二张全尺寸 ARGB 输出。MediaStore 的待发布行不会在写入期间公开，失败或取消会移除；重新启动只清理本应用已记录且仍未发布的行。[Android 共享媒体规范](https://developer.android.com/training/data-storage/shared/media)
- 默认没有示例照片。界面支持系统大字、TalkBack 标签、横屏双栏、滚动控件、安全区域与返回键。无设备时仍可使用已有图库。Android 16 上不选择退出全面屏布局：系统栏和刘海留白取自 WindowInsets，横竖构图按当前窗口宽高决定。相机根页空闲时由系统处理预测性返回；印样和印放通过 AndroidX 处理应用内返回。

## 真机验收（尚不能由静态检查代替）

1. 在后摄及仅前摄 / 模拟器分别验证相机权限允许、拒绝、不再询问、去设置后返回、系统相机总开关、其他程序占用。未获授权时仍能开接触印样。
2. 拍摄非对称图卡与彩色对象，检查横竖、倒置、方向锁、左右、四周构图及对焦点。改变纸 / 色滤 / EV 后立刻连按快门；按钮只在等待完成后可点，无错配/彩色闪现。
3. 连拍、离开、锁屏、回前台、强制停止后冷启；逐张打开真实缩图，改配方再重开，原片不变。试条全部是同一张底片。检查不同镜头下测光、实际清晰度及中低端手机的取景帧率、功耗与发热。
4. 导出最大尺寸竖拍与横拍；读取 PNG 的 IHDR 色型 0、相应旋转后的像素尺寸、无 GPS。中途取消、空间不足、重复导出及移除底片分别检查。设备相册中只有成功完成的公开成片。
5. 用 TalkBack 及 200% 字号走过权限、快门、印样、试条、成片和删除确认。小屏 / 分屏应可滚动到所有按钮。无已验证实体设备记录前不声称发行就绪。

6. API 36 另外用刘海、手势 / 三键导航、平板、分屏与变动宽高验证按钮安全区域及返回动画，确认旋转后布局与取景裁切一致。API 29 至少补测安装、权限和 MediaStore。参见 [Android 16 行为变更](https://developer.android.com/about/versions/16/behavior-changes-16)。

### 发布前另行验收

API 36 符合 [Google Play 新应用目标 API 门槛](https://support.google.com/googleplay/android-developer/answer/11926878)，不表示商店已审核或获准发布。将来发布前还需在真实设备完成以上验收，检查最终签名 AAB / APK 的合并权限、包名与上传签名，验证 [16 KB 页面兼容性](https://developer.android.com/guide/practices/page-sizes)（APK `zipalign -c -P 16 -v 4`、设备 `adb shell getconf PAGE_SIZE` 及真实运行），并完成适用的开发者核验、隐私/数据安全资料、封闭测试与商店审核。CameraX 1.7.0 官方 AAR 中已检查 64 位 JNI 的 ELF 段均至少按 16 KiB 对齐；未据此宣称最终签名包或设备通过。

### 可选：模拟器相机全流程

仅在**临时、已解锁的 Android Emulator**（例如 Pixel 6、Google APIs API 36、Linux x86_64 或 Apple Silicon arm64）运行，确保没有同时连接实体手机。后摄使用软件虚拟场景，前摄禁用；**不要使用宿主机摄像头**。示例：

```sh
emulator @Papergrade_API_36 -no-snapshot -camera-back emulated -camera-front none
# 等系统完全启动、屏幕解锁后，在另一个 shell 的 android/ 目录运行：
./gradlew :app:connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=studio.papergrade.camera.VirtualCameraFlowTest \
  -Pandroid.testInstrumentationRunnerArguments.papergradeVirtualCamera=true
```

测试未显式启用时跳过；启用后遇到非 Android Emulator、无后摄或不能提供黑白详情帧会失败。它只在受控模拟器中授予纸阶自己的相机权限，验证相机控件与系统栏 / 切口留白，并用 PixelCopy 核对已绘制取景表面（不是程序内部图像）的各色通道完全相等且有场景细节，再双拍不停机。逐张核对相机内的真实最近缩图与编号，进入最近底片验证重建及返回相机，然后在重新打开的印样选较早一张私有 JPEG，实际点击试条位置菜单并核对轮廓，展开及折叠阶调、核对同框底片灰阶、选纸及仅一次发布，并验证成片尺寸、单通道、无 GPS、相册路径和底片 SHA-256 未变。它只清理已确认由本次测试新建的那一张底片和成片；测试机用完即弃。该测试不代表真机镜头、相机权限提示或冷启验收。
