# Papergrade · 纸阶

[![License: MIT](https://img.shields.io/badge/License-MIT-2f6f4f?style=flat-square)](LICENSE)
[![Native verification](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml/badge.svg)](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml)

**一台只拍黑白的本地相机**：按下快门留下底片；在同一张底片上打四张相纸试条，再挑一张存进相册。没有账号、订阅、联网显影或彩色滤镜商店。

> **当前仓库是 iOS / Android 双平台开发源码，不是商店安装包。** Swift / Java 成像内核、模拟器与实体镜头分开验收。

![Papergrade 黑白暗房流程示意](docs/assets/architecture.svg)

*示意图：取景 → 私有底片 → 四相纸接触印样 → 阶调 / 局部 → 导出 PNG。不是界面截图；真机实拍样张待补。*

## 30 秒入口

- **看它怎么工作**：上方流程图 + [成像管线](docs/IMAGE-PIPELINE.md) · [阶调校样](docs/NEW-TONAL-PROOF.md) · [产品取舍](docs/DESIGN.md)
- **成像回归**（Python 3 标准库，无付费依赖）：

  ```sh
  python3 scripts/audit-source.py
  python3 scripts/generate-film.py --check
  python3 scripts/check_frontend.py
  python3 -m unittest discover -s tests -v
  ```

- **真机 / 模拟器构建**：见下方「开发者运行」（iOS 需 Xcode 26+；Android 需 JDK 17、SDK 36）
- **许可证**：[MIT](LICENSE) 覆盖原创代码与文档；第三方框架、Gradle wrapper 与相纸曲线研究说明见 [NOTICE.md](NOTICE.md)

---

**当前是双平台开发源码，不是手机安装包。** 本仓库没有 App Store、TestFlight 或 Android 商业签名发行版。独立 Swift/Java 成像内核、原生工程构建、模拟器和实体镜头是分开的验收项；以 [原生验证运行记录](https://github.com/teight-spec/papergrade-camera/actions/workflows/native.yml) 与[发布门槛](docs/RELEASE-GATES.md) 为准。没有把试验输出当作手机实拍，也没有把源码发布当作应用上架。

## 拍、选、留
- **拍。** 打开黑白取景器选择相纸；镜头支持时可点按画面对焦、测光，也可调真实曝光补偿。快门拍的是静态照片，不是截屏。拍完仍在取景，可接着拍；左下「回看」直达最近一张已入册底片，返回仍在相机。标题区「印样」用来看一组。每张 JPEG 和其配方、颗粒种子只留在应用的私有空间。
- **选。** 打开接触印样，点击任一底片。试条默认展示整张底片在银盐、雾面、硬调、纤维四种相纸上的差别；也能选同一局部，专看重要的暗纹或高光。局部只影响小样，不裁剪成片。另可选择全色、黄镜、红镜、绿镜，以及无、细、粗三档颗粒。改印不会改动原始底片。有拍摄配方记录的底片可以一键还原快门时的相纸、滤镜和颗粒；想保留刚才的改法，也能当场撤销还原。想知道细节是原本就弱、还是被当前印法压住时，展开「阶调」，在同一幅画幅比较中性底片与印相，并核对两端的取样比例。
- **留。** 要保存时才写入系统相册，输出为去除源元数据的新 PNG。Android 使用分区存储；iOS 申请“仅添加照片”。底片不参与系统备份，卸载应用会失去未导出的私有底片；已导出的照片不受影响。系统相册自身可能按用户的设备设置同步，与应用无关。
- **有意为之的边界。** 不是 RAW 相机。Android 按捕获源尺寸分条导出；iOS 为内存有界，单张导出最长边 4096 像素且不超过 12,582,912 像素。小样、屏幕取景、厂商 ISP 与最终成片不等同于同一像素采样。

## 开发者运行
- iOS：在完整 Xcode 26 或更高版本中打开 `ios/Papergrade.xcodeproj`，选择 **Papergrade** 和 iOS 16+ 模拟器。实体设备需所有者认可的签名/分发方式；不会自动下载证书。无实体镜头时不要把模拟器当成摄像头。
- Android：JDK 17、Android SDK 36，打开 `android/` 为工程。Android 10+；命令行 `cd android && ./gradlew :app:testDebugUnitTest :app:assembleRelease`。release 构建默认未签名。调试工具只用于开发，不是消费级分发。
- 成像回归（Python 3 标准库，无付费依赖）：

```sh
python3 scripts/audit-source.py
python3 scripts/generate-film.py --check
python3 scripts/check_frontend.py
python3 -m unittest discover -s tests -v
python3 scripts/check-film.py swift     # 安装 Swift 的机器
python3 scripts/check-film.py java      # 安装 JDK 的机器
bash ios/check.sh                       # macOS：工程校验、归档测试与 Catalyst 类型检查
```

[产品取舍](docs/DESIGN.md) · [从取景到选片的旅程评审](docs/JOURNEY-REVIEW.md) · [官方接口、竞品和开源代码研究](docs/RESEARCH.md) · [成像管线](docs/IMAGE-PIPELINE.md) · [阶调校样](docs/NEW-TONAL-PROOF.md) · [试条位置](docs/PROOF-REGION.md) · [光学工作台](docs/OPTICAL-BENCH.md) · [已验证与尚未验证](docs/VERIFICATION.md) · [发布验收](docs/RELEASE-GATES.md) · [来源与第三方说明](NOTICE.md)

## License

Original code and documentation: [MIT](LICENSE) © 2026 teight-spec. Third-party frameworks, the Gradle wrapper, and research notes remain under their own terms; see [NOTICE.md](NOTICE.md).
