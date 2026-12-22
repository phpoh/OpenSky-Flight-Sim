<div align="center">

# ✈️ OpenSky Flight 3D (模拟飞行 3D)

### **高写实开源 3D 飞行模拟器 · Boeing 777-300ER · 香港赤鱲角 (VHHH) 真实卫星地景 · 120 Hz 6-DOF 物理**

[![AI Built](https://img.shields.io/badge/100%25_Built_by-AI-ff6b35?style=for-the-badge&logo=sparkles&logoColor=white)](#-重要声明--important-notice)
[![License](https://img.shields.io/badge/Code_License-MIT_(Free_to_Use)-22c55e?style=for-the-badge)](./LICENSE)
[![Godot Engine](https://img.shields.io/badge/Godot-4.3_Forward+-478cbf?style=for-the-badge&logo=godot-engine&logoColor=white)](https://godotengine.org/)
[![Physics](https://img.shields.io/badge/FDM-120Hz_6--DOF-8b5cf6?style=for-the-badge)](#-核心特性)
[![Platform](https://img.shields.io/badge/Platform-macOS_%7C_Windows_%7C_Linux-0ea5e9?style=for-the-badge)](#-快速开始)

**[简体中文](./README.md)** · **[English](./README_EN.md)** · **[更新日志](./CHANGELOG.md)** · **[参与贡献](./CONTRIBUTING.md)** · **[第三方素材许可](./THIRD_PARTY_LICENSES.md)**

<br/>

<img src="docs/screenshots/04_gear_retract.jpg" alt="OpenSky Flight 3D - Boeing 777-300ER Landing Gear Retraction over Hong Kong VHHH" width="100%" />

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
      <img src="docs/screenshots/06_aerial_panorama.jpg" alt="Hong Kong VHHH 3-Runway Island Aerial Panorama" />
      <p align="center"><b>高空巡航全景</b>：香港赤鱲角 (VHHH) 4K + Zoom-16 超清卫星三跑道岛、大屿山 892m 山脉、货轮尾迹与 Mie 阳光大气散射</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/07_cockpit_interactive.jpg" alt="Interactive 3D Boeing 777 Cockpit" />
      <p align="center"><b>可交互 3D 波音 777 驾驶舱</b>：实时 PFD / ND / EICAS 屏幕、16 处可点击发光开关/手柄（MCP、起落架、襟翼、顶板灯光）</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/05_departure_bridge.jpg" alt="Departure Over Hong Kong Cable-Stayed Bridge" />
      <p align="center"><b>起飞爬升俯瞰</b>：赤鱲角东北海峡双塔 H 型跨海斜拉大桥、立体阳光 3D 积云、深蓝动态南海与翡翠浅滩</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/01_runway_hero.jpg" alt="Runway 07R Hero View" />
      <p align="center"><b>07R 跑道起飞对正</b>：航空细沥青橡胶擦痕、ICAO Cat III 嵌入式跑道中线灯、实时动态 PAPI 下滑坡度灯、航站楼与停场机队</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/screenshots/08_golden_sunset.jpg" alt="Golden Hour Sunset Over Hong Kong VHHH" />
      <p align="center"><b>黄金日落模式（按 N 实时切换）</b>：低角度落日金光掠过 777 机身与海面、暖橙积云与港岛山脊暮霭</p>
    </td>
    <td width="50%">
      <img src="docs/screenshots/02_wing_detail.jpg" alt="Wing Flaps and 6-Wheel Bogie Detail" />
      <p align="center"><b>机翼舵面与 6 轮主起落架特写</b>：内/外侧双缝襟翼 + 襟副翼（Flaperon）同步下垂联动、6 轮小车式主起落架零穿模</p>
    </td>
  </tr>
</table>

---

## ✨ 核心特性

### 🌍 1. 真实世界 4K 卫星正射影像 + 16-bit DEM 地景引擎
- **双精度分层卫星地景**：外圈 26×26 km 采用 Esri World Imagery **4096×4096** 卫星正射影像 + AWS Terrarium 16-bit 真实高程与 **2048×2048 世界空间 DEM 法线贴图**；机场核心区 4.8×4.8 km 自动叠加 **Zoom-16（2.2 m/像素）超清卫星层**。
- **自定义 PBR 渲染管线（`shaders/`）**：
  - `terrain.gdshader`：三尺度近/中/远距离微细节与法线融合（低空无拉伸模糊、高空山脊清晰）、陡坡岩壁、Mie 太阳前向散射大气透视。
  - `water.gdshader`：五层解析海浪法线、Schlick 菲涅尔反射、太阳波光路径、海岸浅滩翡翠色与拍岸白浪。
  - `runway.gdshader` & `verge.gdshader`：航空细沥青、接地区自然轮胎橡胶擦痕、边缘羽化机场草带。
  - `cloud.gdshader`：38 组 3D 分层阳光积云（暖白向阳云顶 + 冷蓝云底，近距柔和淡出）。
- **一键切换全球任意真实机场**：内置 Python 地景生成流水线（[fetch_real_scenery.py](./tools/fetch_real_scenery.py) & [upgrade_scenery_hd.py](./tools/upgrade_scenery_hd.py)），修改经纬度与跑道航向即可自动生成全球任意机场与周边 26 km 真实地景！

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

### 🔊 4. 零循环重型宽体涡扇实时 DSP 音频引擎（[audio.gd](./audio.gd)）
- 全程使用 Godot `AudioStreamGenerator` 逐采样实时合成 **GE90 / Trent 900 级重型宽体涡扇声场**：
  - 28–88 Hz 超低频核心轰鸣 + 95–420 Hz 宽带喷流咆哮 + 62–184 Hz 宽体大直径风扇标志性低沉 Buzzsaw 共鸣（双发微失谐自然拍频）+ 地面反推轰鸣 + 气动风噪。
  - 三尺度独立随机游走湍流调制，**数学上永不重复、无任何循环接缝**；配合一次性真实接地轮胎声、襟翼液压声与座舱机械开关声。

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
