package main

import (
	"image/color"
	"math"
)

// Коды векторных иконок для sysinfo (разделяют поле cell.flag с флагами, начиная с 32).
const (
	iconBase uint8 = 32
	iconHost uint8 = iconBase + iota
	iconIP
	iconOS
	iconKernel
	iconVirt
	iconCPU
	iconRAM
	iconDisk
	iconNet
	iconClock
)

func lookupIcon(r rune) uint8 {
	switch r {
	case 0x1f5a5: // 🖥
		return iconHost
	case 0x1f310: // 🌐
		return iconIP
	case 0x1f427: // 🐧
		return iconOS
	case 0x2699: // ⚙
		return iconKernel
	case 0x1f4e6: // 📦
		return iconVirt
	case 0x1f532: // 🔲 (CPU microchip)
		return iconCPU
	case 0x1f4df: // 📟 (RAM stick)
		return iconRAM
	case 0x1f4be: // 💾 (Disk drive)
		return iconDisk
	case 0x1f4e1: // 📡 (TCP / network pulse)
		return iconNet
	case 0x1f552: // 🕒 (Clock / Date)
		return iconClock
	}
	return flagNone
}

// segDist возвращает расстояние от точки (px, py) до отрезка (ax, ay)-(bx, by).
func segDist(px, py, ax, ay, bx, by float64) float64 {
	vx, vy := bx-ax, by-ay
	wx, wy := px-ax, py-ay
	l2 := vx*vx + vy*vy
	if l2 == 0 {
		return math.Hypot(wx, wy)
	}
	t := (wx*vx + wy*vy) / l2
	if t < 0 {
		t = 0
	} else if t > 1 {
		t = 1
	}
	return math.Hypot(px-(ax+t*vx), py-(ay+t*vy))
}

func boxStrokeSDF(px, py, cx, cy, hw, hh, rad float64) float64 {
	return math.Abs(roundRectSDF(px, py, cx, cy, hw, hh, rad))
}

// iconSDF возвращает расстояние в нормализованных координатах [-1, 1] до контура иконки.
// Отрицательное значение означает точку внутри залитой части штриха.
func iconSDF(code uint8, x, y float64) float64 {
	const sw = 0.085
	switch code {
	case iconHost:
		// Монитор: рамка экрана + ножка + подставка.
		d := boxStrokeSDF(x, y, 0, -0.16, 0.78, 0.50, 0.14) - sw
		d = math.Min(d, segDist(x, y, 0, 0.34, 0, 0.68)-sw)
		d = math.Min(d, segDist(x, y, -0.40, 0.68, 0.40, 0.68)-sw)
		return d

	case iconIP:
		// Глобус: окружность + экватор + меридиан + эллипс.
		r := math.Hypot(x, y)
		d := math.Abs(r-0.74) - sw
		if r <= 0.78 {
			d = math.Min(d, math.Abs(y)-sw*0.85)
			d = math.Min(d, math.Abs(x)-sw*0.85)
			// Внутренний меридиан-эллипс (rx=0.38, ry=0.74).
			ex, ey := x/0.38, y/0.74
			er := math.Hypot(ex, ey)
			if er > 0.01 {
				g := math.Hypot(ex/0.38, ey/0.74)
				d = math.Min(d, math.Abs(er-1)/g*er-sw*0.85)
			}
		}
		return d

	case iconOS:
		// Окно терминала OS: рамка + верхняя полоса + приглашение >_.
		d := boxStrokeSDF(x, y, 0, 0, 0.78, 0.64, 0.16) - sw
		d = math.Min(d, segDist(x, y, -0.76, -0.26, 0.76, -0.26)-sw*0.85)
		d = math.Min(d, segDist(x, y, -0.40, 0.00, -0.14, 0.18)-sw*0.9)
		d = math.Min(d, segDist(x, y, -0.14, 0.18, -0.40, 0.36)-sw*0.9)
		d = math.Min(d, segDist(x, y, 0.02, 0.36, 0.40, 0.36)-sw*0.9)
		return d

	case iconKernel:
		// Шестерёнка ядра: кольцо + центр + 8 ровных зубцов.
		r := math.Hypot(x, y)
		d := math.Abs(r-0.46) - sw*1.1
		d = math.Min(d, math.Abs(r-0.18)-sw*0.8)
		ang := math.Atan2(y, x)
		step := math.Pi / 4.0
		k := math.Round(ang / step)
		a := k * step
		ca, sa := math.Cos(a), math.Sin(a)
		d = math.Min(d, segDist(x, y, 0.50*ca, 0.50*sa, 0.78*ca, 0.78*sa)-sw*1.15)
		return d

	case iconVirt:
		// Изометрический куб (VM / контейнер).
		const h = 0.78
		const w = 0.68
		const m = 0.39
		d := segDist(x, y, 0, -h, w, -m)
		d = math.Min(d, segDist(x, y, w, -m, w, m))
		d = math.Min(d, segDist(x, y, w, m, 0, h))
		d = math.Min(d, segDist(x, y, 0, h, -w, m))
		d = math.Min(d, segDist(x, y, -w, m, -w, -m))
		d = math.Min(d, segDist(x, y, -w, -m, 0, -h))
		// Внутренние рёбра Y.
		d = math.Min(d, segDist(x, y, 0, 0, -w, -m))
		d = math.Min(d, segDist(x, y, 0, 0, w, -m))
		d = math.Min(d, segDist(x, y, 0, 0, 0, h))
		return d - sw

	case iconCPU:
		// Микросхема CPU: корпус + кристалл в центре + по 3 ножки с каждой стороны.
		d := boxStrokeSDF(x, y, 0, 0, 0.48, 0.48, 0.12) - sw
		d = math.Min(d, roundRectSDF(x, y, 0, 0, 0.21, 0.21, 0.05))
		for _, p := range [3]float64{-0.26, 0, 0.26} {
			d = math.Min(d, segDist(x, y, p, -0.52, p, -0.80)-sw*0.85)
			d = math.Min(d, segDist(x, y, p, 0.52, p, 0.80)-sw*0.85)
			d = math.Min(d, segDist(x, y, -0.52, p, -0.80, p)-sw*0.85)
			d = math.Min(d, segDist(x, y, 0.52, p, 0.80, p)-sw*0.85)
		}
		return d

	case iconRAM:
		// Планка памяти RAM: плата + 3 чипа + нижние контакты.
		d := boxStrokeSDF(x, y, 0, -0.08, 0.82, 0.36, 0.10) - sw
		for _, cx := range [3]float64{-0.46, 0, 0.46} {
			d = math.Min(d, roundRectSDF(x, y, cx, -0.08, 0.13, 0.15, 0.03))
		}
		for _, px := range [6]float64{-0.60, -0.36, -0.12, 0.12, 0.36, 0.60} {
			d = math.Min(d, segDist(x, y, px, 0.32, px, 0.58)-sw*0.85)
		}
		return d

	case iconDisk:
		// Накопитель SSD/HDD: корпус + разделитель + слот + индикатор LED.
		d := boxStrokeSDF(x, y, 0, 0, 0.78, 0.56, 0.16) - sw
		d = math.Min(d, segDist(x, y, -0.76, 0.12, 0.76, 0.12)-sw*0.85)
		d = math.Min(d, segDist(x, y, -0.50, 0.34, -0.06, 0.34)-sw*0.95)
		d = math.Min(d, math.Hypot(x-0.44, y-0.34)-0.11)
		return d

	case iconNet:
		// Сетевой пульс TCP CC.
		d := segDist(x, y, -0.82, 0.04, -0.40, 0.04)
		d = math.Min(d, segDist(x, y, -0.40, 0.04, -0.16, -0.58))
		d = math.Min(d, segDist(x, y, -0.16, -0.58, 0.16, 0.58))
		d = math.Min(d, segDist(x, y, 0.16, 0.58, 0.40, 0.04))
		d = math.Min(d, segDist(x, y, 0.40, 0.04, 0.82, 0.04))
		return d - sw*1.05

	case iconClock:
		// Часы: циферблат + стрелки.
		d := math.Abs(math.Hypot(x, y)-0.74) - sw
		d = math.Min(d, segDist(x, y, 0, 0, 0, -0.44)-sw*0.95)
		d = math.Min(d, segDist(x, y, 0, 0, 0.34, 0.20)-sw*0.95)
		return d
	}
	return 1
}

func (r *renderer) drawVectorIcon(buf []byte, y int, x float64, baseline int, code uint8, fg color.RGBA) {
	half := 0.52 * bodyFontSize * r.scale
	cx := x + 0.82*r.advPx
	cy := float64(baseline) - 0.35*bodyFontSize*r.scale
	fy := float64(y) + 0.5
	if fy < cy-half-1.5 || fy > cy+half+1.5 {
		return
	}
	x0 := int(math.Floor(cx - half - 1.5))
	x1 := int(math.Ceil(cx + half + 1.5))
	ny := (fy - cy) / half
	for px := x0; px <= x1; px++ {
		nx := (float64(px) + 0.5 - cx) / half
		// Переводим SDF в пиксели для чёткого сглаживания 1 px.
		cov := 0.5 - iconSDF(code, nx, ny)*half
		if cov <= 0 {
			continue
		}
		if cov > 1 {
			cov = 1
		}
		blendAt(buf, px, fg, uint32(cov*255+0.5))
	}
}
