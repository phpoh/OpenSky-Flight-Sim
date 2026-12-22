class_name FlightModel
extends RefCounted
## 专业 6-DOF 气动力与推进模型（Airbus A330-300 · Trent 772B）
## 基于 JSBSim 无量纲导数法：
##   - 机体系工程轴：X 前(Xf)、Y 右(Yr)、Z 下(Zd)
##   - 精确风轴 → 机体系力变换（Fx = -D·cosα + L·sinα, Fz = -D·sinα - L·cosα）
##   - 非定常俯仰阻尼 Cm_α̇、Wieselsberger 双效地面效应（增升 + 减诱导阻力）
##   - 扰流板减升增阻、襟翼/起落架俯仰力矩、跨声速波阻、失速不对称滚转倾向
##   - 实时燃油消耗（Trent 772B TSFC）与动态质量/惯量

const S := 362.6           # 机翼面积 m² (A330-300)
const B := 60.30           # 翼展 m (A330-300)
const C := 6.38            # 平均气动弦 MAC m (A330-300)
const MASS_EMPTY := 170000.0  # 零油重 ZFW (kg)
const FUEL_INIT := 48000.0    # 初始燃油 (kg)
const MASS := 218000.0        # 基准起飞质量 (kg)
const IXX := 9.6e6
const IYY := 1.95e7
const IZZ := 2.85e7
const MAX_THRUST_PER_ENG := 316000.0  # Trent 772B 单发 316 kN
const TSFC := 1.56e-5                 # 耗油率 kg/(N·s) ≈ 0.55 lb/(lbf·hr)
const GRAVITY := 9.80665
const RHO0 := 1.225

# ---- 气动系数（A330-300 / 大型宽体客机基准）----
const CD0 := 0.0172
const K_INDUCED := 0.042
const CL_ALPHA := 4.35     # /rad 线性段
const CL0 := 0.22          # 零迎角升力
const CL_MAX := 2.45       # 全襟翼构型上限
const ALPHA_STALL := 0.26  # rad ≈ 14.9°
const CY_BETA := -1.02     # 侧力导数

# 稳定性 / 操纵导数（无量纲）
const CM_ALPHA := -1.12
const CM_Q := -16.5
const CM_ADOT := -5.8      # 尾翼下洗滞后非定常阻尼
const CM_DE := -1.32       # M=0，随 Mach 衰减
const CM0 := 0.02
const CM_FLAP := -0.075    # 放襟翼产生轻微低头力矩
const CM_GEAR := -0.012    # 放起落架产生轻微低头力矩
const CL_BETA := -0.105    # 上反效应（滚转静稳定）
const CL_P := -0.42        # 滚转阻尼
const CL_R := 0.15         # 偏航诱导滚转
const CL_DA := 0.105       # 副翼滚转操纵导数
const CL_DR := 0.012       # 方向舵诱导滚转
const CN_BETA := 0.125     # 航向静稳定（风标效应）
const CN_R := -0.16        # 偏航阻尼
const CN_P := -0.035       # 滚转诱导不利偏航
const CN_DR := -0.105      # 方向舵偏航操纵导数

# CL(α) 查表（光洁构型，含失速后下降段）
const CL_TABLE := [
	[-0.22, -0.74],
	[ 0.00,  0.22],
	[ 0.23,  1.50],
	[ 0.30,  1.60],
	[ 0.45,  0.92],
	[ 0.62,  0.58],
]

# 推力随 (Mach, 密度高度ft) 倍率表（高涵道比涡扇 Trent/CF6 特性）
const THRUST_MACH := [0.0, 0.2, 0.4, 0.6, 0.8, 1.0, 1.2]
const THRUST_ALT_FT := [0.0, 10000.0, 20000.0, 30000.0, 40000.0, 50000.0]
const THRUST_TABLE := [
	[1.26, 1.00, 0.74, 0.534, 0.372, 0.149],
	[1.171,0.934,0.697,0.506, 0.355, 0.143],
	[1.15, 0.921,0.692,0.506, 0.357, 0.145],
	[1.181,0.951,0.721,0.532, 0.378, 0.154],
	[1.258,1.020,0.782,0.582, 0.417, 0.170],
	[1.369,1.120,0.871,0.651, 0.475, 0.195],
	[1.485,1.230,0.975,0.744, 0.545, 0.225],
]

var rho := RHO0
var alpha := 0.0
var beta := 0.0
var alpha_dot := 0.0
var qbar := 0.0
var mach := 0.0
var ias := 0.0             # 指示空速 m/s (IAS = TAS * sqrt(rho / rho0))
var oat_c := 15.0          # 外界大气温度 °C
var stall_factor := 0.0    # 0..1 失速深度
var fuel_kg := FUEL_INIT
var current_mass := MASS
var _prev_alpha := 0.0

func reset_mass() -> void:
	fuel_kg = FUEL_INIT
	current_mass = MASS_EMPTY + fuel_kg
	_prev_alpha = 0.0
	alpha_dot = 0.0
	stall_factor = 0.0

func burn_fuel(total_thrust_n: float, dt: float) -> void:
	if fuel_kg <= 0.0 or dt <= 0.0:
		return
	var burned := absf(total_thrust_n) * TSFC * dt
	fuel_kg = maxf(0.0, fuel_kg - burned)
	current_mass = MASS_EMPTY + fuel_kg

func isa_temperature_k(alt_m: float) -> float:
	var h := maxf(0.0, alt_m)
	return 288.15 - 0.0065 * minf(h, 11000.0) if h <= 11000.0 else 216.65

func isa_density(alt_m: float) -> float:
	var h := maxf(0.0, alt_m)
	var t := isa_temperature_k(h)
	var p := 101325.0 * pow(t / 288.15, 5.25588)
	if h > 11000.0:
		p = 22632.0 * exp(-9.80665 * (h - 11000.0) / (287.05 * 216.65))
	return p / (287.05 * t)

func speed_of_sound(alt_m: float) -> float:
	return sqrt(1.4 * 287.05 * isa_temperature_k(alt_m))

func interp_table(table: Array, x: float) -> float:
	if x <= table[0][0]:
		return table[0][1]
	for i in table.size() - 1:
		var x0: float = table[i][0]
		var x1: float = table[i + 1][0]
		if x <= x1:
			var y0: float = table[i][1]
			var y1: float = table[i + 1][1]
			return lerpf(y0, y1, (x - x0) / maxf(1e-6, x1 - x0))
	return table[table.size() - 1][1]

func cl_from_alpha(a: float) -> float:
	return interp_table(CL_TABLE, a)

## 由所需 CL 反解配平迎角（仅取线性/上升段，避免掉入深失速分支）
func alpha_for_cl(cl: float) -> float:
	var c0: float = CL_TABLE[1][1]
	var c1: float = CL_TABLE[2][1]
	var c2: float = CL_TABLE[3][1]
	if cl <= c0:
		return (cl - c0) * CL_TABLE[2][0] / (c1 - c0)
	if cl <= c1:
		return CL_TABLE[2][0] * (cl - c0) / (c1 - c0)
	if cl <= c2:
		return lerpf(CL_TABLE[2][0], CL_TABLE[3][0], (cl - c1) / (c2 - c1))
	return CL_TABLE[3][0]

func thrust_multiplier(m: float, alt_m: float) -> float:
	var alt_ft := alt_m / 0.3048
	var mi := 0
	for i in THRUST_MACH.size() - 1:
		if m <= THRUST_MACH[i + 1]:
			mi = i
			break
		mi = i + 1
	mi = clampi(mi, 0, THRUST_MACH.size() - 2)
	var ai := 0
	for i in THRUST_ALT_FT.size() - 1:
		if alt_ft <= THRUST_ALT_FT[i + 1]:
			ai = i
			break
		ai = i + 1
	ai = clampi(ai, 0, THRUST_ALT_FT.size() - 2)
	var fm := clampf((m - THRUST_MACH[mi]) / maxf(1e-6, THRUST_MACH[mi + 1] - THRUST_MACH[mi]), 0.0, 1.0)
	var fa := clampf((alt_ft - THRUST_ALT_FT[ai]) / maxf(1.0, THRUST_ALT_FT[ai + 1] - THRUST_ALT_FT[ai]), 0.0, 1.0)
	var t00: float = THRUST_TABLE[mi][ai]
	var t10: float = THRUST_TABLE[mi + 1][ai]
	var t01: float = THRUST_TABLE[mi][ai + 1]
	var t11: float = THRUST_TABLE[mi + 1][ai + 1]
	return lerpf(lerpf(t00, t10, fm), lerpf(t01, t11, fm), fa)

func mach_effectiveness(m: float) -> float:
	return lerpf(1.0, 0.25, smoothstep(0.8, 2.0, m))

func mach_drag(m: float) -> float:
	if m <= 0.79:
		return 0.0
	if m <= 1.1:
		return lerpf(0.0, 0.024, (m - 0.79) / 0.31)
	return lerpf(0.024, 0.015, clampf((m - 1.1) / 0.7, 0.0, 1.0))

## 核心：由机体系状态算气动力与力矩（工程轴 X前/Y右/Z下）
func compute(u: float, v: float, w: float, p: float, q: float, r: float,
		elevator: float, aileron: float, rudder: float,
		flap_norm: float, gear_pos: float, alt_m: float,
		dt: float = 0.0111, agl_m: float = 9999.0, spoiler_norm: float = 0.0) -> Dictionary:
	var vt := Vector3(u, v, w).length()
	rho = isa_density(alt_m)
	oat_c = isa_temperature_k(alt_m) - 273.15
	if vt < 0.05:
		alpha = 0.0
		beta = 0.0
		alpha_dot = 0.0
		qbar = 0.0
		mach = 0.0
		ias = 0.0
		stall_factor = 0.0
		return {"force": Vector3.ZERO, "torque": Vector3.ZERO, "alpha": 0.0, "beta": 0.0, "qbar": 0.0}

	var raw_alpha := atan2(w, u)
	# 低通滤波计算迎角变化率 α̇（6 Hz 平滑截止，消除 120 Hz 高频数值抖动）
	if dt > 0.0005 and vt > 15.0:
		var inst_adot := clampf((raw_alpha - _prev_alpha) / dt, -2.5, 2.5)
		alpha_dot = lerpf(alpha_dot, inst_adot, clampf(dt * 6.0, 0.0, 1.0))
	else:
		alpha_dot = 0.0
	_prev_alpha = raw_alpha
	alpha = raw_alpha
	beta = atan2(v, sqrt(u * u + w * w))

	var a_snd := speed_of_sound(alt_m)
	mach = vt / a_snd
	ias = vt * sqrt(rho / RHO0)
	qbar = 0.5 * rho * vt * vt
	var qS := qbar * S

	# 无量纲角速度与非定常迎角率
	var pb2v := p * B / (2.0 * vt)
	var qc2v := q * C / (2.0 * vt)
	var rb2v := r * B / (2.0 * vt)
	var adot_c2v := alpha_dot * C / (2.0 * vt)

	# 失速深度（襟翼放出会略微提高失速迎角）
	var stall_crit := ALPHA_STALL + 0.035 * flap_norm
	stall_factor = clampf((alpha - stall_crit) / 0.14, 0.0, 1.0) if vt > 20.0 else 0.0

	# Wieselsberger 地面效应：近地（AGL < 1 翼展）同时增加升力并显著降低诱导阻力
	var ge_cl := 1.0
	var ge_k := 1.0
	if agl_m >= 0.0 and agl_m < B and vt > 12.0:
		var h_ratio := agl_m / B
		ge_cl = 1.0 + 0.18 * exp(-2.8 * h_ratio)
		ge_k = 1.0 - 0.42 * exp(-2.6 * h_ratio)

	# 升力系数（基础查表 + 襟翼增升 + 升降舵微调 - 扰流板减升）× 地面效应
	var cl := (cl_from_alpha(alpha) + 0.92 * flap_norm + 0.20 * elevator - 0.42 * spoiler_norm) * ge_cl
	cl = clampf(cl, -1.2, CL_MAX)

	# 阻力系数（零升阻力 + 诱导阻力×地效 + 襟翼 + 起落架 + 扰流板 + 跨声速波阻 + 失速压差阻力）
	var cd := CD0 + (K_INDUCED * ge_k) * cl * cl + 0.055 * flap_norm + 0.015 * gear_pos + 0.075 * spoiler_norm
	cd += mach_drag(mach) + 0.28 * stall_factor * stall_factor
	var cy := CY_BETA * beta + 0.012 * rudder

	# 精确风轴 → 机体系工程轴变换（Xf前, Yr右, Zd下）
	var ca := cos(alpha)
	var sa := sin(alpha)
	var force := Vector3(
		-qS * (cd * ca - cl * sa),
		 qS * cy,
		-qS * (cd * sa + cl * ca)
	)

	# 三轴气动力矩（含非定常 Cm_α̇、构型俯仰力矩、不利偏航 Cn_p 与失速翼尖掉翼倾向）
	var meff := mach_effectiveness(mach)
	var stall_roll_drop := -0.028 * stall_factor * signf(beta + 0.003)
	var l_roll := CL_BETA * beta + CL_P * pb2v + CL_R * rb2v + CL_DA * aileron * meff + CL_DR * rudder + stall_roll_drop
	var m_pitch := CM0 + CM_ALPHA * alpha + CM_Q * qc2v + CM_ADOT * adot_c2v + CM_DE * elevator * meff + CM_FLAP * flap_norm + CM_GEAR * gear_pos
	var n_yaw := CN_BETA * beta + CN_R * rb2v + CN_P * pb2v + CN_DR * rudder * meff
	var torque := Vector3(qS * B * l_roll, qS * C * m_pitch, qS * B * n_yaw)

	return {"force": force, "torque": torque, "alpha": alpha, "beta": beta, "qbar": qbar}
