package main

import (
	"image/color"
	"math"
)

// Встроенные прямоугольные векторные флаги 3:2 (занимают 2 ячейки в строке).
const (
	flagNone uint8 = iota
	flagSpacer
	flagCF
	flagPL
	flagDE
	flagNL
	flagFI
	flagSE
	flagGB
	flagRU
	flagUS
	flagSG
	flagJP
)

func lookupFlag(a, b rune) uint8 {
	if a < 0x1f1e6 || a > 0x1f1ff || b < 0x1f1e6 || b > 0x1f1ff {
		return flagNone
	}
	c1 := byte('A' + (a - 0x1f1e6))
	c2 := byte('A' + (b - 0x1f1e6))
	switch [2]byte{c1, c2} {
	case [2]byte{'P', 'L'}:
		return flagPL
	case [2]byte{'D', 'E'}:
		return flagDE
	case [2]byte{'N', 'L'}:
		return flagNL
	case [2]byte{'F', 'I'}:
		return flagFI
	case [2]byte{'S', 'E'}:
		return flagSE
	case [2]byte{'G', 'B'}:
		return flagGB
	case [2]byte{'R', 'U'}:
		return flagRU
	case [2]byte{'U', 'S'}:
		return flagUS
	case [2]byte{'S', 'G'}:
		return flagSG
	case [2]byte{'J', 'P'}:
		return flagJP
	}
	return flagNone
}

// roundRectSDF возвращает знаковое расстояние до скруглённого прямоугольника (<0 внутри).
func roundRectSDF(px, py, cx, cy, hw, hh, rad float64) float64 {
	qx := math.Abs(px-cx) - (hw - rad)
	qy := math.Abs(py-cy) - (hh - rad)
	ox := math.Max(qx, 0)
	oy := math.Max(qy, 0)
	return math.Hypot(ox, oy) + math.Min(math.Max(qx, qy), 0) - rad
}

func flagSample(code uint8, u, v, fw, fh float64) color.RGBA {
	white := rgb(0xf4f4f6)
	switch code {
	case flagPL:
		if v < 0.5 {
			return white
		}
		return rgb(0xdc143c)
	case flagDE:
		if v < 1.0/3.0 {
			return rgb(0x18181b)
		}
		if v < 2.0/3.0 {
			return rgb(0xdd0000)
		}
		return rgb(0xffce00)
	case flagNL:
		if v < 1.0/3.0 {
			return rgb(0xae1c28)
		}
		if v < 2.0/3.0 {
			return white
		}
		return rgb(0x21468b)
	case flagRU:
		if v < 1.0/3.0 {
			return white
		}
		if v < 2.0/3.0 {
			return rgb(0x0039a6)
		}
		return rgb(0xd52b1e)
	case flagFI:
		if math.Abs(v-0.5) < 0.135 || math.Abs(u-0.34) < 0.09 {
			return rgb(0x003580)
		}
		return white
	case flagSE:
		if math.Abs(v-0.5) < 0.11 || math.Abs(u-0.34) < 0.075 {
			return rgb(0xfecc00)
		}
		return rgb(0x006aa7)
	case flagJP:
		d := math.Hypot((u-0.5)*fw, (v-0.5)*fh)
		rad := 0.30 * fh
		if d <= rad-0.5 {
			return rgb(0xbc002d)
		}
		if d < rad+0.5 {
			return mix(rgb(0xbc002d), white, d-(rad-0.5))
		}
		return white
	case flagGB:
		navy := rgb(0x012169)
		red := rgb(0xc8102e)
		if math.Abs(u-0.5) < 0.068 || math.Abs(v-0.5) < 0.10 {
			return red
		}
		if math.Abs(u-0.5) < 0.115 || math.Abs(v-0.5) < 0.17 {
			return white
		}
		d1 := math.Abs(v - u)
		d2 := math.Abs(v - (1 - u))
		if d1 < 0.048 || d2 < 0.048 {
			return red
		}
		if d1 < 0.125 || d2 < 0.125 {
			return white
		}
		return navy
	case flagUS:
		if u < 0.44 && v < 7.0/13.0 {
			navy := rgb(0x2e3b6e)
			gx := (u / 0.44) * 4.0
			gy := (v / (7.0 / 13.0)) * 3.0
			fx := math.Abs(gx - math.Floor(gx) - 0.5)
			fy := math.Abs(gy - math.Floor(gy) - 0.5)
			if math.Hypot(fx, fy) < 0.24 {
				return white
			}
			return navy
		}
		if int(v*13)%2 == 0 {
			return rgb(0xb22234)
		}
		return white
	case flagSG:
		if v >= 0.5 {
			return white
		}
		red := rgb(0xef3340)
		dOuter := math.Hypot((u-0.20)*fw, (v-0.25)*fh)
		dInner := math.Hypot((u-0.255)*fw, (v-0.25)*fh)
		if dOuter <= 0.17*fh && dInner >= 0.145*fh {
			return white
		}
		stars := [5][2]float64{{0.33, 0.14}, {0.39, 0.21}, {0.37, 0.34}, {0.29, 0.34}, {0.27, 0.21}}
		for _, st := range stars {
			if math.Hypot((u-st[0])*fw, (v-st[1])*fh) <= 0.042*fh {
				return white
			}
		}
		return red
	case flagCF:
		bg := mix(rgb(0xf38020), rgb(0xfaad3f), 0.45*u+0.55*v)
		c1 := math.Hypot((u-0.46)*fw, (v-0.46)*fh) <= 0.22*fh
		c2 := math.Hypot((u-0.63)*fw, (v-0.55)*fh) <= 0.16*fh
		c3 := math.Hypot((u-0.31)*fw, (v-0.58)*fh) <= 0.14*fh
		base := u >= 0.28 && u <= 0.68 && v >= 0.55 && v <= 0.72
		if c1 || c2 || c3 || base {
			return white
		}
		return bg
	}
	return white
}

func (r *renderer) drawRectFlag(buf []byte, y int, x float64, baseline int, code uint8) {
	fw := 1.58 * r.advPx
	fh := fw * 2.0 / 3.0
	xL := x + 1.0*r.scale
	xR := xL + fw
	capMid := float64(baseline) - 0.34*bodyFontSize*r.scale
	yT := capMid - fh/2
	yB := capMid + fh/2
	fy := float64(y) + 0.5
	if fy < yT-1.5 || fy > yB+1.5 {
		return
	}
	cx := (xL + xR) / 2
	cy := (yT + yB) / 2
	hw := fw / 2
	hh := fh / 2
	rad := 2.0 * r.scale
	borderC := rgb(0xffffff)
	borderA := 0.26
	if r.t.window.R > 128 {
		borderC = rgb(0x000000)
		borderA = 0.20
	}
	x0 := int(math.Floor(xL - 1))
	x1 := int(math.Ceil(xR + 1))
	for px := x0; px <= x1; px++ {
		sdf := roundRectSDF(float64(px)+0.5, fy, cx, cy, hw, hh, rad)
		cov := 0.5 - sdf
		if cov <= 0 {
			continue
		}
		if cov > 1 {
			cov = 1
		}
		u := (float64(px) + 0.5 - xL) / fw
		v := (fy - yT) / fh
		if u < 0 {
			u = 0
		} else if u > 1 {
			u = 1
		}
		if v < 0 {
			v = 0
		} else if v > 1 {
			v = 1
		}
		col := flagSample(code, u, v, fw, fh)
		// Тонкая внутренняя рамка 1 px для контраста белых и чёрных полос на любом фоне.
		if sdf > -1.0*r.scale {
			col = mix(col, borderC, borderA)
		}
		blendAt(buf, px, col, uint32(cov*255+0.5))
	}
}
