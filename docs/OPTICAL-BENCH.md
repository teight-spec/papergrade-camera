# 成像工作台 / optical bench
没有在用户设备拍摄或选取私人照片。下面是四组**离线显影**验证，不是手机实拍、设备色度校准或宣传样张。

经 Apple Core Graphics 转到 sRGB 后，Swift 原生渲染器显影同一曝光的 4×4 张小样（横向：银盐、雾面、硬调、纤维；纵向：全色、黄镜、红镜、绿镜），肉眼核对细节并计算裁切与亮度。可以在有 Swift 和 Apple Command Line Tools 的 Mac 复跑：

    python3 scripts/proof-negative.py /tmp/negative.png
    scripts/proof-negative.sh /tmp/negative.png /tmp/test-strip.png
    # 或使用你有权限用于测试的普通图像
    scripts/proof-negative.sh path/to/authorized-input.jpg /tmp/test-strip.png

**原始色卡。** 可重复渲染的 256×160 输入包含灰阶、八种参考颜料、斜边和近黑/近白阶块。每格 40,960 像素。中性相纸两端不截断；硬调有意锚在纯黑和纸白。在灰阶轴换镜不会引入色偏，黄镜和红镜对蓝色参考块的响应下降。单独的无颗粒/Fine/Coarse 基准也验证同种子稳定、均值漂移小于半级灰。
 
**真实纹理对读。** 使用 Rachel Michetti 的 CC0 咖啡静物（[scikit-image 数据说明](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.coffee)，[固定原件](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/coffee.png)，SHA-256 `cc02f8ca188b167c775a7101b5d767d1e71792cf762c33d6fa15a4599b5a8de7`），未将照片或变体内置或分发。每格 43,776 像素。真实物体里红杯碟的明暗顺序向红镜明显改变：银盐下，换全色→黄镜→红镜，8 位均值 107→124→147；绿镜为 101。全色/硬调有 18 个像素到达白端，其他三种相纸无白端裁切。目视：雾面保住托盘暗部的纹理，硬调把金属匙边沿从桌面拉开，红镜让杯碟与咖啡的重量变化明显，而不是给整张图染色。光源、肤色、光学边缘与速度仍须走真机门槛。


**人像与材质。** 以 NASA 官方人物照的[研究数据版本](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.astronaut)校验脸部明暗、橙色织物和黑色镜面，未用作展示或背书。[固定曝光](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/astronaut.png) SHA-256 为 `88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5`。每格 65,536 像素。红镜把橙色衣料明显提亮，但衣料缝线与脸部仍能区分；雾面更能读出头盔上的宽反光。硬调/全色有约 12.0% 像素落在零级，与深黑背景和头盔大面积重合；银盐/全色不截黑或白，因此没有把更招眼的硬调设成默认。一种肤色和一道布光不能证明对所有人像均适合。

**暮色与建筑线。** SpaceX 的[公开资料](https://scikit-image.org/docs/stable/api/skimage.data.html#skimage.data.rocket)，[研究输入](https://github.com/scikit-image/scikit-image/blob/v0.25.2/skimage/data/rocket.jpg) SHA-256 为 `c2dd0de7c538df8d111e479619b129464d0269d0ae5fd18ca91d33a7fdfea95c`。全色、同一曝光的 43,520 像素中，银盐/雾面/硬调/纤维的均值依次为 53/62/40/52；硬调只截白 7 像素。红镜下暮色天空比黄镜暗，白色主体分离更强；硬调会牺牲塔架最暗处的细线。取舍是真实可见的，不是给同一张画加四个名字。测试输入和成片均没有随仓库或 app 分发。