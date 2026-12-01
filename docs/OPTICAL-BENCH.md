# 成像工作台 / optical bench
没有在用户设备拍摄或选取私人照片。下面是两组**离线显影**验证，不是手机实拍、设备色度校准或宣传样张。

经 Apple Core Graphics 转到 sRGB 后，Swift 原生渲染器显影同一曝光的 4×4 张小样（横向：银盐、雾面、硬调、纤维；纵向：全色、黄镜、红镜、绿镜），肉眼核对细节并计算裁切与亮度。可以在有 Swift 和 Apple Command Line Tools 的 Mac 复跑：

    python3 scripts/proof-negative.py /tmp/negative.png
    scripts/proof-negative.sh /tmp/negative.png /tmp/test-strip.png
    # 或使用你有权限用于测试的普通图像
    scripts/proof-negative.sh path/to/authorized-input.jpg /tmp/test-strip.png

**原始色卡。** 可重复渲染的 256×160 输入包含灰阶、八种参考颜料、斜边和近黑/近白阶块。每格 40,960 像素。中性相纸两端不截断；硬调有意锚在纯黑和纸白。在灰阶轴换镜不会引入色偏，黄镜和红镜对蓝色参考块的响应下降。单独的无颗粒/Fine/Coarse 基准也验证同种子稳定、均值漂移小于半级灰。
 
**真实纹理对读。** 使用 Rachel Michetti 的 CC0 咖啡静物（[scikit-image 数据说明](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.coffee)，[固定原件](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/coffee.png)，SHA-256 `cc02f8ca188b167c775a7101b5d767d1e71792cf762c33d6fa15a4599b5a8de7`），未将照片或变体内置或分发。每格 43,776 像素。真实物体里红杯碟的明暗顺序向红镜明显改变：银盐下，换全色→黄镜→红镜，8 位均值 107→124→147；绿镜为 101。全色/硬调有 18 个像素到达白端，其他三种相纸无白端裁切。目视：雾面保住托盘暗部的纹理，硬调把金属匙边沿从桌面拉开，红镜让杯碟与咖啡的重量变化明显，而不是给整张图染色。光源、肤色、光学边缘与速度仍须走真机门槛。
