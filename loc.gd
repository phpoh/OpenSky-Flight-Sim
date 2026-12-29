class_name Loc
extends RefCounted
## 中英双语字典：主菜单选择语言并持久化到 user://settings.cfg。
## 用法：Loc.t("key") 查当前语言文案；缺失时回退中文。

static var lang := "zh"

static var _d := {
	"zh": {
		"view_0": "追尾", "view_1": "座舱", "view_2": "翼下", "view_3": "外部·前",
		"view_4": "外部·后", "view_5": "外部·左", "view_6": "外部·右", "view_7": "外部·上", "view_8": "外部·下",
		"cam_prefix": "视角：",
		"hdr_spd": "空速 IAS", "hdr_alt": "高度 ALT", "hdr_vs": "升降率 VS", "hdr_hdg": "航向 HDG",
		"thr_init": "油门 0%   N1 30%",
		"thr_fmt": "油门 %d%%   N1 %d%%",
		"thr_rev_fmt": "反推 REV   N1 %d%%",
		"status_init": "襟翼 15°  ·  起落架 DOWN",
		"status_fmt": "襟翼 %d°  ·  起落架 %s  ·  迎角 %.1f°%s%s%s",
		"warn_init": "STALL 失速",
		"stall_fmt": "STALL 失速 · AoA %.1f°",
		"stall_short": "STALL 失速",
		"fp_title": "FLIGHT DATA · 飞行数据",
		"help_panel": "鼠标移动实时环视(自由光标按左键拖拽) · 滚轮缩放 · 中键回正 · 右键/C 视角 · ESC 释放鼠标\n↑↓ 拉杆/推杆(松手自动配平保持平飞/爬升) · ←→ 滚转 · Q/E 方向舵\nW 加油门 / S 减油门(点按 ±9%，长按连续) · Shift 快推 · 空格/B 刹车\nT 一键起飞 / L 自动降落(再按取消) · F 襟翼 · G 起落架 · Z 减速板 · X 反推(地面)\nTab/点击小地图 缩放(Shift+Tab 切正北) · K 隐藏地图 · N 日落/暮色 · R 重置 · P 回放 · M 静音 · H 提示",
		"chint": "座舱交互：瞄准或按 V 释放光标，左键点击 MCP / 起落架 / 襟翼 / 顶板灯光开关",
		"click_prefix": "左键点击  ·  ",
		"menu_title": "模拟飞行 3D",
		"menu_sub": "Boeing 777-300ER · 国泰航空 Cathay Pacific · 香港(VHHH/维港) — 深圳(福田/深圳湾/宝安机场 ZGSZ) 72km 实景",
		"menu_help": "鼠标移动：实时环视 / 绕飞机转视角    滚轮缩放    右键 / C 切换机位(含座舱)\n↑ / ↓  拉杆 / 推杆（松手后缓慢自动配平，保持平飞/爬升；非直接设定迎角）    ← / →  滚转    Q / E  方向舵\nW 点按加油门 / 长按连续加    S 点按减油门 / Ctrl 连续减    Shift 快速推满    空格 / B 刹车\nT 一键起飞辅助 / L 自动导航降落（再按取消）    F 襟翼    G 起落架\n0 追尾 · 1-6 外部机位 · V 释放/捕获鼠标 · ESC 释放鼠标 · 单击画面重新捕获 · R 重置 · P 回放(暂停+拖进度条) · M 静音 · H 隐藏提示",
		"menu_tip": "起飞：按 T 一键辅助；或 襟翼 15° · W 推满油门滑跑 · 约 280 km/h（150 kt）按 ↓ 拉起 · 离地后 G 收轮",
		"btn_start": "开  始  飞  行",
		"btn_land": "自动降落 (L)",
		"sens_label": "鼠标灵敏度",
		"rp_pause": "暂停", "rp_play": "播放", "rp_exit": "退出回放",
		"tip_to_0": "自动起飞：油门推满 · 滑跑加速中（再按 T 取消）",
		"tip_to_1": "自动起飞：达到 VR 约 150 kt · 拉杆拉升中（再按 T 取消）",
		"tip_to_2": "自动起飞：已离地 · 收轮爬升中（再按 T 取消）",
		"tip_to_3": "自动起飞：已到 1500 ft · 改平巡航（高度/速度保持，再按 T 取消）",
		"tip_ld10": "自动降落：捕获进近航迹 · 加入下滑道（再按 L 取消）",
		"tip_ld11": "自动降落：最后进近中（再按 L 取消）",
		"tip_ld12": "自动降落：拉平接地中",
		"tip_ld13": "自动降落：着陆滑跑 · 反推刹车中",
		"tip_vr": "VR ≈ 280 km/h（150 kt）· 按 ↓ 拉杆（松手自动配平保持爬升）",
		"flash_crash": "重着陆 / 结构损毁 · 按 R 重置",
		"ap_takeoff": "  ·  自动起飞",
		"ap_land": "  ·  自动降落",
		"time_0": "午后晴空", "time_1": "黄金日落", "time_2": "暮色微光",
		"ctl_ap": "A/P 自动起飞/巡航",
		"ctl_apoff": "A/P DISENG 断开自动",
		"ctl_hdg": "HDG HOLD 航向保持",
		"ctl_alt": "ALT HOLD 高度保持",
		"ctl_toga": "TO/GA 起飞推力",
		"ctl_at": "A/T 慢车/减推力",
		"ctl_spdplus": "SPD + 增加油门",
		"ctl_spdminus": "SPD - 减小油门",
		"ctl_gear": "GEAR 起落架手柄",
		"ctl_brake": "BRAKE 刹车开关",
		"ctl_flaps": "FLAPS 襟翼手柄",
		"ctl_spd": "SPEEDBRAKE 减速板",
		"ctl_rev": "REV 发动机反推",
		"ctl_ldg": "LDG LTS 着陆大灯",
		"ctl_strobe": "STROBE 航行/频闪灯",
		"ctl_time": "TIME 时段 (晴空/日落/暮色)",
		"ctl_warn": "MASTER WARN 告警复位",
		"st_diseng": "断开",
		"mute_on": "静音", "mute_off": "正常",
		"flash_replay_enter": "回放模式：拖动底部进度条 · 空格播放/暂停 · ←→ 快退快进 · P 退出回放",
		"flash_replay_exit": "已退出回放（飞行暂停中，按 P 继续飞行）",
		"flash_land_done": "自动降落完成，已移交操纵 · 按 P 可回看本次着陆",
		"grade_butter": "BUTTER 丝滑接地",
		"grade_good": "GOOD 正常接地",
		"grade_firm": "FIRM 重着陆",
		"grade_hard": "HARD 硬着陆",
	},
	"en": {
		"view_0": "Chase", "view_1": "Cockpit", "view_2": "Wing", "view_3": "Ext·Front",
		"view_4": "Ext·Rear", "view_5": "Ext·Left", "view_6": "Ext·Right", "view_7": "Ext·Top", "view_8": "Ext·Bottom",
		"cam_prefix": "View: ",
		"hdr_spd": "IAS", "hdr_alt": "ALT", "hdr_vs": "VS", "hdr_hdg": "HDG",
		"thr_init": "THR 0%   N1 30%",
		"thr_fmt": "THR %d%%   N1 %d%%",
		"thr_rev_fmt": "REV   N1 %d%%",
		"status_init": "FLAP 15°  ·  GEAR DOWN",
		"status_fmt": "FLAP %d°  ·  GEAR %s  ·  AoA %.1f°%s%s%s",
		"warn_init": "STALL",
		"stall_fmt": "STALL · AoA %.1f°",
		"stall_short": "STALL",
		"fp_title": "FLIGHT DATA",
		"help_panel": "Mouse: look/orbit (or left-drag when freed) · Wheel: zoom · Mid-click: recenter · Right/C: views\n↑↓ pitch (auto-trim on release) · ←→ roll · Q/E rudder\nW throttle+ / S throttle- (tap ±9%, hold to ramp) · Shift full · Space/B brakes\nT auto takeoff / L auto land (press again to cancel) · F flaps · G gear · Z speedbrake · X reverse\nTab/click map: zoom (Shift+Tab: North-Up) · K map · N dusk · R reset · P replay · M mute · H hints",
		"chint": "Cockpit: aim or press V to free cursor, click MCP / gear / flap / overhead switches",
		"click_prefix": "Click ·  ",
		"menu_title": "Flight Simulator 3D",
		"menu_sub": "Boeing 777-300ER · Cathay Pacific · 72km Hong Kong (VHHH/Victoria Harbour) — Shenzhen (CBD/ZGSZ) Real Scenery",
		"menu_help": "Mouse move: look around / orbit the aircraft    Wheel: zoom    Right-click / C: switch view (incl. cockpit)\n↑ / ↓  pitch (slow auto-trim after release, holds climb/level; not direct AoA)    ← / →  roll    Q / E  rudder\nW tap throttle+ / hold to ramp    S tap throttle- / Ctrl hold to ramp    Shift full throttle    Space / B brakes\nT one-touch takeoff assist / L auto-navigation landing (press again to cancel)    F flaps    G gear\n0 chase · 1-6 external views · V release/capture mouse · ESC release mouse · click view to recapture · R reset · P replay (pause + scrub bar) · M mute · H hide hints",
		"menu_tip": "Takeoff: press T for assist; or flaps 15° · W full throttle · at ~280 km/h (150 kt) press ↓ to rotate · G gear up after liftoff",
		"btn_start": "START FLYING",
		"btn_land": "Auto Land (L)",
		"sens_label": "Mouse Sensitivity",
		"rp_pause": "Pause", "rp_play": "Play", "rp_exit": "Exit Replay",
		"tip_to_0": "Auto takeoff: full thrust, accelerating (T again to cancel)",
		"tip_to_1": "Auto takeoff: passing VR ~150 kt, rotating (T again to cancel)",
		"tip_to_2": "Auto takeoff: airborne, retracting gear and climbing (T again to cancel)",
		"tip_to_3": "Auto takeoff: reached 1500 ft, level-off cruise hold (T again to cancel)",
		"tip_ld10": "Auto land: capturing final course, joining glidepath (L again to cancel)",
		"tip_ld11": "Auto land: final approach (L again to cancel)",
		"tip_ld12": "Auto land: flaring for touchdown",
		"tip_ld13": "Auto land: landing rollout, reverse braking",
		"tip_vr": "VR ≈ 280 km/h (150 kt) · press ↓ to rotate (auto-trim holds climb after release)",
		"flash_crash": "HARD LANDING / AIRFRAME DAMAGE · Press R to reset",
		"ap_takeoff": "  ·  Auto Takeoff",
		"ap_land": "  ·  Auto Land",
		"time_0": "Daytime", "time_1": "Golden Sunset", "time_2": "Blue-Hour Dusk",
		"ctl_ap": "A/P Auto Takeoff/Cruise",
		"ctl_apoff": "A/P DISENGAGE",
		"ctl_hdg": "HDG HOLD",
		"ctl_alt": "ALT HOLD",
		"ctl_toga": "TO/GA Takeoff Thrust",
		"ctl_at": "A/T Idle/Reduce Thrust",
		"ctl_spdplus": "SPD + Throttle Up",
		"ctl_spdminus": "SPD - Throttle Down",
		"ctl_gear": "GEAR Lever",
		"ctl_brake": "BRAKE Switch",
		"ctl_flaps": "FLAPS Lever",
		"ctl_spd": "SPEEDBRAKE",
		"ctl_rev": "REV Engine Reverse",
		"ctl_ldg": "LDG LTS Landing Light",
		"ctl_strobe": "STROBE Nav/Strobe",
		"ctl_time": "TIME Day/Sunset/Dusk",
		"ctl_warn": "MASTER WARN Reset",
		"st_diseng": "DISC",
		"mute_on": "MUTED", "mute_off": "NORMAL",
		"flash_replay_enter": "Replay: drag the bottom progress bar · Space play/pause · ←→ scrub · P exits replay",
		"flash_replay_exit": "Exited replay (paused, press P to resume flight)",
		"flash_land_done": "Auto landing complete, manual control · Press P to replay this landing",
		"grade_butter": "BUTTER",
		"grade_good": "GOOD",
		"grade_firm": "FIRM",
		"grade_hard": "HARD",
	},
}


static func t(key: String) -> String:
	var tab: Dictionary = _d.get(lang, _d["zh"])
	if tab.has(key):
		return String(tab[key])
	return String(_d["zh"].get(key, key))


static func set_lang(l: String) -> void:
	lang = l
	var cfg := ConfigFile.new()
	cfg.set_value("ui", "lang", l)
	cfg.save("user://settings.cfg")


static func load_lang() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		lang = String(cfg.get_value("ui", "lang", "zh"))
