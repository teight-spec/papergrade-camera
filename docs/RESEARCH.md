# 为什么是“相纸试条”，而不是第 101 套滤镜
研究日期：2026-12-01。以下分清产品方公开设计、实际读过的开源实现，以及我们自己做的取舍；没有把商店介绍当作真机横评。

| 一手材料 | 实际看到了什么 | 纸阶取与舍 |
|---|---|---|
| [Hypocam，开发者商店页](https://apps.apple.com/us/app/hypocam/id1077991979) 与 [BlackCam，开发者商店页](https://apps.apple.com/us/app/blackcam-black-white-camera/id943901190) | 黑白产品不是拍完才去色：实时看黑白是构图手段，有色滤镜和颗粒则各有用途。 | 取景器首先是黑白，快门不藏在菜单里；不做资讯流、滤镜商店和跨应用社交。 |
| [Halide 自述](https://halide.cam/) | 触摸控件、自然的默认状态以及能向专业选项下钻，是比堆一个摄影参数面板更好的参照。其 RAW 与 Process Zero 是另一个计算摄影路径。 | 默认构图即可拍。深度放在打印选择里。我们处理相机系统输出，不把它说成绕过了 ISP 或化学还原。 |
| [FILCamera 的配方源文件](https://github.com/c52e/filcamera/blob/ef4448795e8fd5127b2c9ba8f2c427706a08da77/app/src/main/java/io/github/c52e/filcamera/FilmRecipe.kt)、[方向逻辑](https://github.com/c52e/filcamera/blob/ef4448795e8fd5127b2c9ba8f2c427706a08da77/app/src/main/java/io/github/c52e/filcamera/CaptureOrientation.kt)、[预览后退机制](https://github.com/c52e/filcamera/blob/ef4448795e8fd5127b2c9ba8f2c427706a08da77/camera/src/main/kotlin/io/github/c52e/filcamera/camera/PreviewFallbacks.kt) | 静态审读：配方用离散值保存，方向锁与传感器朝向是两回事；失败的输出组合不应等于“这只镜头永不能用”。这三类问题和胶片特效本身无关，却决定用户会不会丢一张照片。 | 记录拍摄当时的配方和颗粒种子；纸面变化不动原片；1 到 8 的 EXIF 都列入验收；组合失败显式处理，不把冻结的画面装成实时预览。不移植它的 GPL 代码、LUT 或品牌胶卷。 |
| [darktable 单色工作流](https://docs.darktable.org/usermanual/3.6/en/guides-tutorials/monochrome/) | 曝光时用黑白观察，与把原始颜色信息不可逆地丢掉，是两个不同的决定。 | 本地保留底片，明暗、滤镜、颗粒随时可重印；公共相册只收到用户选择的黑白成片。 |
| [ILFORD：彩色滤镜在黑白摄影中的用途](https://www.ilfordphoto.com/colour-filters/) | 真实的黄镜/红镜并不是给黑白图加黄色/红色色调，而是改变不同波段最终的相对亮度。 | 混色在线性光域进行；灰阶轴不应被换镜改变。用原型算法自定谱权重，不能据此声称复现某真实胶片的光谱响应。 |

## 胜过一个“黑白相机 Demo”的具体条件
一次快门产生可恢复的本地作品，不是一次性图片。把同一个场景的几种相纸并排打小样，摄影者可以看出雾面是否把暗部打开、硬调是否压掉轮廓，再决定哪一张值得保存。几乎所有体验都围绕这一个决定：没有账号、云端等待、弹出的“社区发现”或只换名字的预设。构图、选纸、输出，每一步都须有可恢复的失败路径。测试用合成色块说明实现逻辑；能否拍出一张值得留下的照片必须靠真实场景盲测，不靠这份文档决定。

## 为什么两套原生壳
- [Apple AVCam](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app) 区分采集会话、拍照、相册保存；[添加照片的授权](https://developer.apple.com/documentation/avfoundation/requesting-authorization-to-capture-and-save-media) 可以与读相册分开。选 AVFoundation + Image I/O + PhotoKit，支持离线、只添加、不读取相册全部照片。
- Android 的 [CameraX 取图](https://developer.android.com/media/camera/camerax/take-photo)、[ImageAnalysis](https://developer.android.com/media/camera/camerax/analyze)、[预览与输出变换](https://developer.android.com/media/camera/camerax/transform-output)、[MediaStore](https://developer.android.com/training/data-storage/shared/media) 分别解决真静态曝光、可关闭的预览帧、方向搭配、用户拥有的公共成片。用平台相机，不把取景器截图冒充静态照片。
- Web/PWA 安装成本低，但拍摄、存储、屏幕旋转、后台恢复来自不同环境；没有理由为一台本地相机引入浏览器壳。Flutter/React Native 可以共用布局，但本案最难复用的是硬件与照片库，最终还需要两个原生层。我们反过来共用真正必须相同的东西：色彩与曲线规范、像素基准和验收。不引入渲染引擎、全尺寸第三方图像库或登录依赖。
- 不标榜 RAW、胶片品牌、跨机型完全一致的测光、专业色度测量或 AI 超分。光学、防抖与厂商 ISP 不同，打印同一 sRGB 输入才应相同。若真机未过门槛，不能把代码或模拟器构建说成已可发售。
