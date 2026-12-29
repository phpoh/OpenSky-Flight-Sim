<div align="center">

# ✈️ OpenSky Flight 3D (模拟飞行 3D)

### **高写实开源 3D 飞行模拟器 · Boeing 777-300ER · 72 km 粤港澳大湾区（香港 VHHH + 维港 + 深圳 ZGSZ）实景 · 120 Hz 6-DOF 物理**

[![AI Built](https://img.shields.io/badge/100%25_Built_by-AI-ff6b35?style=for-the-badge&logo=sparkles&logoColor=white)](#-重要声明--important-notice)
[![License](https://img.shields.io/badge/Code_License-MIT_(Free_to_Use)-22c55e?style=for-the-badge)](./LICENSE)
[![Godot Engine](https://img.shields.io/badge/Godot-4.3_Forward+-478cbf?style=for-the-badge&logo=godot-engine&logoColor=white)](https://godotengine.org/)
[![Physics](https://img.shields.io/badge/FDM-120Hz_6--DOF-8b5cf6?style=for-the-badge)](#-核心特性)
[![Platform](https://img.shields.io/badge/Platform-macOS_%7C_Windows_%7C_Linux-0ea5e9?style=for-the-badge)](#-快速开始)

**[简体中文](./README.md)** · **[English](./README_EN.md)** · **[更新日志](./CHANGELOG.md)** · **[参与贡献](./CONTRIBUTING.md)** · **[第三方素材许可](./THIRD_PARTY_LICENSES.md)**

<br/>

<img src="docs/screenshots/04_gear_retract.jpg" alt="OpenSky Flight 3D - Boeing 777-300ER Flying Over Hong Kong Victoria Harbour Skyline" width="100%" />

</div>

---

> [!IMPORTANT]
> ## 🤖 100% 由 AI 编写 · 最大自由度开源 · 随便使用！
>
> **本项目由 AI 全程编写、调试并经过多轮实机 GPU 渲染审查优化完成。**
>
> - **完全免费、最大自由度开源**：本项目全部自研代码、着色器（GLSL/GDShader）、6-DOF 飞行动力学模型、实时涡扇音频合成引擎及卫星地景自动构建工具，均采用最宽松的 **MIT 开源协议**发布——**任何人都可以随便下载、游玩、学习、修改、二次开发、集成甚至商业使用，无任何门槛与限制！**
> - **目标**：打造一个**轻量化、核显即可流畅运行（Intel Iris Plus 核显 45–60 FPS）、源码极其干净易读、且具备真实卫星地景与专业气动物理**的开源 3D 飞行模拟标杆项目。
> - *(注：项目中引用的 FlightGear 开源 777 3D 机模/座舱与 Poly Haven CC0 PBR 贴图均完整保留原作者署名与许可说明，详见 [THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)。)*

---

## 📸 实机渲染画廊 (Real-Time GPU Screenshots)

> 以下全部截图均在 **Intel Core i5 + Intel Iris Plus (1536 MB 核显)** 上由 Godot 4.3 Vulkan Forward+ 实机实时渲染截取，无任何后期 P 图。

<table>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/06_aerial_panorama.jpg" alt="Hong Kong VHHH 3-Runway Island & 3D Fleet Aerial Panorama" />
      <p align="center"><b>香港赤鱲角机场 VHHH 全景</b>：全部 3 条真实 3D 跑道（07R/07C/07L）、诺曼·福斯特弧形银顶 T1/中场廊、61 架多航司 3D 停场客机与右下角 GTA 实景小地图</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/07_cockpit_interactive.jpg" alt="Interactive 3D Boeing 777 Cockpit" />
      <p align="center"><b>可交互 3D 波音 777 驾驶舱（60 FPS）</b>：实时 PFD / 大湾区 ND 导航雷达 / EICAS、16 处可点击发光开关/手柄与窗外多航司 3D 停场机队</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/09_shenzhen_skyline.jpg" alt="Shenzhen Bay Bridge, Spring Bamboo & Ping An 599m Skyline" />
      <p align="center"><b>飞越深港分界 · 深圳湾与福田天际线</b>：深圳湾大桥、华润春笋 (392m)、平安金融中心 (599m)；越过深港分界线后右下角小地图自动切换琥珀色「深圳」片区徽章</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/10_szx_airport_approach.jpg" alt="Shenzhen Bao'an Airport ZGSZ Final Approach" />
      <p align="center"><b>深圳宝安国际机场 (ZGSZ) 进近</b>：3 条可起降真实跑道（15/33、16L/34R、16R/34L）、标志性“大飞鱼”T3 航站楼、X 形卫星厅与 CAT IIIB 自动降落</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/05_departure_bridge.jpg" alt="Hong Kong Tsing Ma Bridge & Kowloon Skyline" />
      <p align="center"><b>青马大桥 & 汲水门大桥低空飞越</b>：双塔悬索/斜拉世界级跨海大桥、葵涌货柜码头、远处西九龙 ICC 与香港岛山脊</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/08_golden_sunset.jpg" alt="Golden Hour Sunset Over Victoria Harbour" />
      <p align="center"><b>维多利亚港黄金日落（按 N 切换）</b>：低角度落日金光掠过 25,871 栋真实 OSM 香港建筑群、玻璃幕墙菲涅尔反光与维港航行货轮尾迹</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/03_plane_front.jpg" alt="Cathay Pacific Boeing 777-300ER on VHHH Runway 07R" />
      <p align="center"><b>国泰航空 Boeing 777-300ER 跑道特写</b>：2K PBR 航空清漆蒙皮与铆钉法线、HAECO 维修机库群、真实 3D 停场客机与实景小地图</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/02_wing_detail.jpg" alt="Wing Flaps and 6-Wheel Bogie Detail" />
      <p align="center"><b>机翼舵面与 6 轮主起落架特写</b>：内/外侧双缝襟翼 + 襟副翼（Flaperon）同步下垂联动、6 轮小车式主起落架与金属 GE90 短舱</p>
    </td>
  </tr>
</table>

---

## ✨ 核心特性

### 🌍 1. 72×72 km 粤港澳大湾区实景地景 + 25,871 栋真实 OSM 建筑 + 双国际枢纽机场
- **双精度分层卫星地景**：72×72 km 4K Esri 卫星正射影像 + 原生 1025² 16-bit DEM 真实高程 + 5 块 2K 超清靶向区域（香港赤鱲角机场、香港维多利亚港、深圳湾/南山、深圳福田 CBD、深圳宝安机场）。
- **彻底告别“贴纸飞机”**：自动清除卫星图上的平面 2D 停场贴纸飞机，在 VHHH 与 ZGSZ 部署 **61 架多航司 3D 宽体机队（国泰/港航/南航/深航/新航/DHL/UPS 等）+ 42 座 3D 廊桥 + 软接触阴影**，全 6 条跑道（VHHH 3 条 + ZGSZ 3 条）均配备 3D 航空沥青与完整可降落碰撞。
- **GTA 风格右下角实景卫星小地图（`minimap.gd`）**：实时旋转航向朝上（`Shift+Tab` / 右键切正北朝上、`Tab` / 左键切换缩放与自动缩放），越过深港分界线自动切换 **「香港 / 深圳」双色徽章与实时片区名**，叠加实时航迹、跑道矢量、ILS 进近航线与边缘吸附机场方向标。
- **自定义 PBR 渲染管线（`shaders/`）**：`terrain.gdshader`（含零额外采样近景微起伏法线）、`building.gdshader`（瑞利+米氏大气透视、街道底部 AO、玻璃菲涅尔天空反射与暮色暖光亮窗）、`water.gdshader`、`runway.gdshader`、`apron.gdshader`、`verge.gdshader`、`cloud.gdshader`。

### ✈️ 2. 37 部件全铰接波音 777-300ER 与可交互 3D 座舱
- **真实 3D 机械联动**：
  - **三段式波音 777 起落架收放**：腹门打开 → 6 轮小车式主起落架离地前翘 13.5° 并向机腹内收折叠、前起落架前收（地面支持方向舵前轮转弯与油气支柱减震压缩）→ 舱门严丝合缝闭合；7 组独立轮胎按地面线速度真实滚动、收轮后制动停转。
  - **全气动舵面真实偏转**：内/外侧襟翼、襟副翼（Flaperon 随襟翼同步下垂+副翼差动）、前缘缝翼前伸、内/外侧减速板/扰流板、左右升降舵、方向舵、GE90 发动机反推整流罩向后滑开。
  - **柔性真实烟雾特效**：双侧主轮真实接地瞬间触发柔边烟丝薄雾（绝无低空/起飞假白球）；仅在 6,200 m 以上高空低温巡航生成柔和冷凝尾迹。
- **16 处可点击座舱开关/手柄**：直接左键点击 MCP 自动飞行面板（`A/P` / `HDG HOLD` / `ALT HOLD` / `TO/GA` / `A/T` / `SPD ±`）、起落架手柄、刹车、襟翼、减速板、反推及顶板着陆大灯/频闪灯开关，附带发光 LED 指示与真实机械按压音效。

### 📐 3. 120 Hz 6-DOF 专业气动物理（基于 JSBSim 方法论）
- **精确风轴 → 机体系变换**：\(F_x = -D\cos\alpha + L\sin\alpha\)，\(F_z = -D\sin\alpha - L\cos\alpha\)，消除大迎角爬升与拉平能量误差。
- **完整气动导数与效应**：非定常尾翼下洗阻尼（\(C_{m_{\dot{\alpha}}}\)）、Wieselsberger 双效地面效应（近地增升 + 降低 42% 诱导阻力）、襟翼/起落架俯仰力矩、扰流板减升增阻、跨声速波阻、失速不对称掉翼倾向、实时 ISA 大气密度（真实 IAS vs TAS vs Mach）与燃油消耗减重。
- **丝滑零抖动渲染架构**：物理引擎严格运行于 **120 Hz**（与 60 Hz 屏幕严格 2:1 整数同步）+ 独立视觉根节点子帧位姿插值，彻底告别步进卡顿感。
- **油气支柱非线性悬挂 & 着陆评分**：压缩/回弹非对称阻尼杜绝弹跳，落地自动播报下沉率与评级（如 `TOUCHDOWN -85 FPM · BUTTER 丝滑接地`）。

### 🔊 4. GE90-115B 频谱重合成 + 实时涡扇 DSP 音频引擎（[audio.gd](./audio.gd)）& 自动黑匣子日志（[flight_logger.gd](./flight_logger.gd)）
- **GE90-115B 宽体涡扇声场**：参考真实 Boeing 777-300ER CC0 实录声学包络经 FFT 随机相位循环重合成 4 层无颗粒抖动宽频底噪，叠加实时扫频涵道共振、Chebyshev 12 阶超音速风扇锯齿啸叫（Buzzsaw）与视角/推力动态低通滤波，加速至 TOGA 推力浑厚震撼。
- **CAT IIIB 精准自动降落（`L` 键）**：自动识别最近机场跑道（VHHH 07R/25L 或 ZGSZ 15/33），48° 航向道截获 + 临界阻尼二阶航向道闭环 + 3.0° 下滑道 + 25 m RA 指数拉平与主动去蟹角，实测停稳偏心 < 0.5 m。
- **自动飞行黑匣子日志**：每次飞行自动保存 5 Hz 遥测 CSV 与关键事件日志到 `飞行日志/` 目录，便于复盘着陆精度、姿态与性能。

---

## 🏗️ 系统架构

```mermaid
flowchart LR
    subgraph Scenery["真实世界地景管线 (Python + GPU Shaders)"]
        DEM["AWS Terrarium 16-bit DEM"] --> Baker["fetch_real_scenery.py / upgrade_scenery_hd.py"]
        SAT["Esri 4K + Zoom-16 卫星影像"] --> Baker
        Baker --> Terrain["world.gd (8×8 分块剔除 + terrain/water/runway/cloud shaders)"]
    end

    subgraph Flight["120 Hz 6-DOF 物理与视效 (GDScript)"]
        FDM["flight_model.gd (无量纲气动导数 / ISA / 燃油)"] --> Plane["plane.gd (RigidBody3D + 子帧插值 VisualRoot)"]
        Plane --> Gear["37 部件铰接 777-300ER & 三段式起落架"]
        Plane --> Cockpit["可交互 3D 777 座舱 (16 开关 + PFD/ND/EICAS)"]
        Plane --> Audio["audio.gd (24 kHz 实时宽体涡扇 DSP 合成)"]
    end

    Terrain <--> Plane
```

---

## 🎮 键位与操控说明

| 按键 / 操作 | 功能说明 |
| :--- | :--- |
| **`T`** | 一键自动起飞 / 巡航保持（滑跑 → VR 抬轮 → 自动收轮收襟翼 → 1500 ft 改平定速，再按取消） |
| **`↑` / `↓`** | 推杆 / 拉杆（松杆后平滑自动配平保持当前姿态） |
| **`←` / `→`** | 左右副翼滚转 |
| **`Q` / `E`** | 方向舵偏航 / 地面前轮转向 |
| **`W` / `S`** | 点按 ±9% 油门，长按连续增减（`Shift` 快速推满 / `Ctrl` 连续收油） |
| **`F`** | 循环切换襟翼档位（`0° / 5° / 15° / 25° / 30°`，前缘缝翼联动） |
| **`G`** | 收放起落架（完整三段式舱门开合 + 6 轮小车折叠动画） |
| **`Z`** | 展开 / 收回减速板（扰流板） |
| **`X`** | 地面启用 / 关闭发动机反推（反推整流罩同步滑开） |
| **`空格` / `B`** | 机轮刹车（接地高速刹车自动展开地面扰流板） |
| **鼠标移动 / 滚轮** | 实时自由环视 / 缩放视角 |
| **`C` / 右键 / `0` / `1-6`** | 切换视角（追尾、**3D 驾驶舱**、翼下特写、六向外部机位） |
| **左键点击（座舱内）** | **直接点击 16 处 3D 座舱开关/手柄**（按 `V` 或 `ESC` 可自由移动鼠标光标） |
| **`N`** | 实时切换光照时段（**午后晴空 / 黄金日落 / 暮色微光**，太阳/云顶/海面反光/大气散射全同步） |
| **`H` / `R` / `P` / `M`** | 隐藏操作提示 / 重置飞行 / 暂停 / 静音 |

---

## 🚀 快速开始

### 方式一：直接用 Godot 4.3 运行源码（支持 macOS / Windows / Linux）
1. 下载并安装 **[Godot Engine 4.3 (Standard)](https://godotengine.org/download/)**。
2. 克隆本仓库：
   ```bash
   git clone https://github.com/phpoh/OpenSky-Flight-Sim.git
   cd OpenSky-Flight-Sim
   ```
3. 在 Godot 4.3 中导入项目目录下的 `project.godot`，按 `F5` 即可运行！
   或直接命令行运行：
   ```bash
   godot --path .
   ```

### 方式二：无头物理验证与多角度 GPU 截图测试
```bash
# 运行 120 Hz 自动起飞物理单元测试
godot --headless --path . --script res://shot.gd -- --takeoff

# 运行实机 Vulkan/Metal 7 视角截图与帧率采样
godot --path . --script res://tools/capture_views.gd -- --tag=test
```

### 方式三：将地景一键切换为全球任意真实机场
只需修改 `tools/fetch_real_scenery.py` 中的 `CENTER_LAT`、`CENTER_LON`、`RUNWAY_HEADING_DEG`，运行：
```bash
pip install pillow numpy
python3 tools/fetch_real_scenery.py
python3 tools/upgrade_scenery_hd.py
```
即可自动下载对应区域的 4K + Zoom-16 卫星正射影像与真实 16-bit DEM 高程并烘焙全部法线与掩膜！

---

## ⚡ 实机性能表现

在低功耗核显笔记本上实测（原生 1600×900，无模糊降采样）：

| 测试平台 | 外部/巡航视角 | 3D 座舱视角 | 显存占用 |
| :--- | :---: | :---: | :---: |
| **MacBook Pro 13" (Intel i5-1038NG7 + Iris Plus 1.5GB)** | **45 – 60 FPS** | **40 – 55 FPS** | ~420 MB |
| **Apple Silicon (M1/M2/M3/M4) / 独立显卡** | **60 FPS (满帧 VSync)** | **60 FPS (满帧 VSync)** | ~420 MB |

---

## 📜 开源协议与致谢

- **自研代码与着色器**：采用 **[MIT License](./LICENSE)**，由 AI 编写，**最大自由度、完全免费、随便使用**。
- **第三方开源素材致谢**：详见 **[THIRD_PARTY_LICENSES.md](./THIRD_PARTY_LICENSES.md)**（感谢 FlightGear 777 开源社区、Poly Haven CC0 素材库、Mapzen/AWS 开源高程数据及 Godot Engine 团队）。

<div align="center">
<br/>
<b>如果觉得这个由 AI 打造的开源飞行模拟器很酷，欢迎点一个 ⭐ Star，也可以随便 Fork 改造成你想要的任何飞机和机场！</b>
</div>
