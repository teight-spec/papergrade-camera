# 纸阶 / Papergrade · iPhone 工程

iOS 16 起；SwiftUI + AVFoundation + Core Image / Core Graphics + Image I/O + PhotoKit。后置 1× 广角，无账号、网络客户端、麦克风、定位、相册读取或第三方依赖。原件是相机已经处理过的彩色 JPEG，不是 RAW。

## 打开与运行

完整 Xcode 打开 **Papergrade.xcodeproj**，选择共享的 **Papergrade** scheme。模拟器可检查无相机/空册状态及软件测试，不代替镜头。连接真机调试时需要所有者自行配置团队和唯一的 Bundle ID。工程未写入团队、证书、描述文件或发布签名。

```sh
cd ios
python3 make_project.py --check
./check.sh
# 以下两步需要完整 Xcode 和 iOS SDK：
xcodebuild -project Papergrade.xcodeproj -scheme Papergrade -configuration Release \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Papergrade.xcodeproj -scheme Papergrade -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build

# 有已安装的 iPhone 模拟器时：
xcrun simctl list devices available
xcodebuild -project Papergrade.xcodeproj -scheme Papergrade -configuration Debug \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' -parallel-testing-enabled NO test
```

普通 XCTest 不写系统相册。只有 GitHub 托管 CI 新建一次性模拟器、显式传入与运行设备相同的 UUID，并以 `photos-add`（非整库读写）预授权后，`testCommitsOneGeneratedPrintWithAddOnlyPhotos` 才会实际提交一张自动生成的黑白 PNG。实机测试一律跳过这个写入。测试会确认宿主未获得读取权；PhotoKit 提交成功和独立回读分别记录。回读仅检查该一次性模拟器的 DCIM 中新增的 PNG 与测试写入的 SHA-256 是否一致；若系统版本未暴露这个文件，只记录 PhotoKit 确认，不改权限、不读取用户照片或系统照片库数据库。

已提交 Xcode 工程和 scheme，不需安装生成器。添加/删除 Swift 文件后运行 `python3 make_project.py` 更新。成像表改自仓库根目录的 `shared/spec/film.json`，勿手改 `PapergradeFilm.swift`。

## 真实数据路径

- **拍摄。** 第一次进入照相机只申请相机权限。实时取景来自 `AVCaptureVideoDataOutput`；快门通过独立的 `AVCapturePhotoOutput` 取 JPEG，不是截取预览。照片连接遵循窗口界面方向。视频连接保持后置传感器的自然方向，取景按窗口方向旋转并禁用镜像；这样过渡时缓冲区不会被错当成另一角度。两路在支持时关闭视频防抖。取景完整适配屏幕；超过 1.5 秒没有新画面时会清空取景和禁用快门，有新帧会自动恢复。若实际视频与相机报告的静态照片比例不同，会显示提示。不支持的设备不显示模拟照片。离开照相机或应用进入非活动状态会停掉会话。
- **再拍与回看。** 快门后持续取景，不自动打开冲印台。真实 JPEG 和私有缩印原子入册后，底部左侧「回看」才替换为这张已提交的底片编号与缩图；从不把取景截图当作底片。缩图仅尝试读取现成的小图，缺失或损坏也能凭编号打开；这不会重新冲扫或阻塞拍摄。右上「印样」是整个底片册入口，不依赖相机授权。「回看」打开原有冲印台后回相机，「印样」打开则回册；冲印不改取景配方，不向系统相册写入。
- **曝光。** EV 菜单只有在相机支持时才出现；±1 档范围内的候选值按设备上下限收窄。通过 `lockForConfiguration` 和 `setExposureTargetBias` 设置真实自动曝光；等待回调时不能按快门。显示相机报告的值，进出印样不主动改写设备原值，新会话以系统初始曝光为准。仅相纸、滤镜、颗粒三个选项另以原子小文件记住；重启恢复有效值，损坏选项回到银盐、全色、无颗粒。此文件不含 EV、颗粒种子或照片。在支持的后置广角实时画面内轻点，会向硬件请求该处对焦、测光或两者；黑边、过时或换向的画面、不受支持的设备和不能校验的坐标均不响应。环形提示仅代表相机收到请求，不是锁定/合焦确认。调配菜单及实时画面的旁白动作保留“以中央为准”。不支持手动快门或 ISO。
- **触摸坐标。** 以实际显示的等比内框为准，逆转渲染方向，映回该帧的真实干净孔径（视频有效像素范围）；再通过 Apple 的 [视频输出像素→未旋转元数据坐标](https://developer.apple.com/documentation/avfoundation/avcaptureoutput/metadataoutputrectconverted(fromoutputrect:)) 以及[反向转换](https://developer.apple.com/documentation/avfoundation/avcaptureoutput/outputrectconverted(frommetadataoutputrect:)) 检查像素往返，方可送入[对焦](https://developer.apple.com/documentation/avfoundation/avcapturedevice/focuspointofinterest)和[曝光](https://developer.apple.com/documentation/avfoundation/avcapturedevice/exposurepointofinterest)。该映射以当前视频输出而非照片尺寸或完整屏幕计算。四种方向的软件映射已测试，实际传感器对准仍须按实机门槛验证。
- **显影。** 取景由 Core Image 依照像素缓冲的色彩附件转入 sRGB；图片经 Image I/O 按 EXIF 方向解码，经 Core Graphics 绘入 sRGB 位图，再以同一份 Swift 内核计算灰度。成片为重新编码的无损 PNG，三个 sRGB 通道逐像素相等，不复制原 EXIF、GPS、IPTC、MakerNote、缩略预览或原方向标记。系统编码器可以添加色彩空间、像素尺寸等新的技术属性。
- **尺寸。** 取景最长边 576、目标上限 12 fps，只持有一个待交付新帧；接触印样最长边 352，四张相纸试条的输出最长边 220（默认整图等比显示；局部从最长边 608 的定向解码按原像素边界投影），冲印预览最长边 1080。各种预览和成片使用同一相纸、滤镜、颗粒种子；各自采样网格及相机 ISP 不同，不承诺放大取景截图能和全尺寸静态照片逐像素相同。导出保留方向与比例，最长边 4096、至多 12,582,912 像素；Image I/O 先缩解，RGB 位图原地改写，同一时刻至多一份大型静态显影作业。
- **试条位置。** 每次打开底片默认「整张」，四纸按真实比例显示完整边缘。原生菜单可选九个固定方位；范围用 EXIF 校正后原图每轴的 3/8 向上取整计算。四纸分享同一个局部、缩放与颗粒种子，大预览只画黑白双线提示，不遮挡、不改变阶调或裁切导出。一次仅处理一个限宽试条任务，过期、切换与退出结果不替换现有全图。
- **阶调校样。** 默认合拢，不增加取景或一般预览工作。打开后，单次解码与同一 sRGB 输入生成当前印相和等尺寸的「底片灰阶」参考，沿横纵各最多 128 个格心对两张真实输出采样，分别统计 32 档。虚线和实线共享同一垂直刻度，暗端 0–7、亮端 248–255 有文本比例；这不是传感器裁切判断。切换配方时继续保留所选参考模式，等待新结果时不显示旧图／旧图表。看参考暂停保存；回到当前印相可保存。合拢即释放参考与两组统计，保留已显影的当前印相。
- **保管。** 私有应用支持目录按曝光 UUID 分开存 JPEG、配方/种子记录和小样。建底片先写隐藏临时目录，完成后原子改名入册；改配方先生成新缩略图，再原子替换记录。绝不重写底片。应用不把此目录纳入系统备份；删除应用会丢失未另行保存的底片。未知/损坏记录不被静默销毁；只清理自己可辨认的废弃临时文件。处于 PhotoKit 提交中的输出有独立持有记录，在回调前不会被清理。
- **输出。** 用户点击保存才申请 `.addOnly` 访问。点击“收好”或成功准备输出时保留配方；退出前未收好的选择不是已保存的编辑。相册拒绝、输出失败会明确提示；写入前可取消，开始 PhotoKit 提交后等待确认再提示成功。保存到「照片」的是印相，不是底片或配方的备份。删除本机底片有二次确认，不触碰系统相册。系统相册自身可能按用户选择同步。
- **界面。** 系统字体和动态字号，正常竖屏由取景器伸缩，快门及控制常驻；大字号或极矮视口保留滚动。较大字号换行/改列，常用操作提供 VoiceOver 名称和选中状态。实际 VoiceOver、真实触控、强光可见性和最大字号的可用性仍是实机放行项。

## 运行过的本地验收

本机 macOS 26.2、Apple Swift 6.3.3、Command Line Tools，`./check.sh` 退出 0（模块缓存默认随测试临时目录清理）：

- 属性清单/隐私清单、工程、共享 scheme 与 app/test target、源和资源引用、图标文件均检查通过。
- 用 Apple 原生 Image I/O 生成带真实 GPS 字典和私有 EXIF 注释的横向 JPEG，保存方向 6。实际归档、取图、冲印后验证四个不对称象限均正确旋转，印相 64×96、无原 GPS/EXIF 注释。
- 重复冲印、更改相纸/滤镜/颗粒后，6,144 个导出像素的三个通道与共享内核逐一相等；相同种子给出同样的颗粒，四张试条彼此不同，彩色 JPEG 字节始终不变。
- 重新打开独立的归档实例，配方与种子仍在，三个取景偏好单独恢复并拒绝无效索引；损坏卡片保留并报告。覆盖了取消后无孤立输出、运行中的写相册文件不被误清理、冷启动可回收遗留临时文件、删除只影响指定底片。
- 通过真实生产路由与私有档案提交两张独立生成的测试 JPEG，确认两次保留取景、一个真实「回看」编号、入口回路、冷启动、缺失/损坏的小图回退及删除和旧读取竞态，未创建任何导出。实际相机标题、回看、配方标签与快门行用 SwiftUI 内存渲染查验 320×570/390×742 的中心与正常下沿距离。此测试不使用物理镜头。
- 真实有损试条 JPEG（EXIF 1/6）在两个方向核对四纸每个局部像素及 2×2、奇宽高边缘。实际 SwiftUI 缩图和双线投影以内存渲染检查；快速切换拒收旧片，最终 PNG 全帧未裁，原底片不变。
- 阶调新增测试通过共享 137×83 双配方的精确桶散列、窄图／1×1、端点与全灰阶；带 EXIF 方向的实际 JPEG 重新读回两张校样所有像素、粒度与各桶，切纸后只变当前印相。覆盖默认合拢、乱序完成、参考状态贯穿新配方、回到单独冲印、取消、原底不变，并以内存渲染真正的阶调卡片（含无障碍尺寸分支）。一次性模拟器的真实 PhotoKit 用例现在先比对再回印相，最后只提交一张。
- 5000×1600 输入经过真实 PNG 写入，长边为 4096；额外遍历长宽比例验证向上取整仍不超过像素预算。
- 使用 Apple UIKit、SwiftUI、AVFoundation、Photos 的 **Mac Catalyst 16** API 兼容层，对全部 app Swift 源（包括 DEBUG 测试宿主）做静态类型检查。这个结果**不是**用 iPhoneOS SDK 编译或安装运行的证据。

`Tests/ArchiveChecks.swift` 同时是上述 macOS 工具的实际断言和 iOS `PapergradeTests` 的 XCTest 入口；测试彩色图是内存生成的测试资源，不打包进应用。本机尝试真实 `xcodebuild` 时因仅安装 Command Line Tools 而停止，未下载 Xcode、未操作证书。iOS SDK 构建或模拟器结果以仓库 CI 对应提交的日志为准。

**实体 iPhone 尚待测：** 相机权限拒绝/恢复、在场景切换/来电中断时释放恢复、画幅及横竖旋转、EV 对静物实拍的亮度影响、四方向同一非中央目标准确对焦/测光与中央回退、相册仅添加权限与真实提交/失败、20 张连续拍摄/强退恢复、内存/功耗/温度、VoiceOver 和放大字体。参见总[发布门槛](../docs/RELEASE-GATES.md)。无实机验收和所有者批准的签名，本工程不能宣称为可直接安装的发行版。
