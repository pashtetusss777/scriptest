package main

import (
	"errors"
	"image"
	"image/color"
	"math"
)

// Размеры в CSS-пикселях, умножаются на масштаб отрисовки.
const (
	bodyFontSize   = 18.0
	lineHeight     = 1.5
	footerFontSize = 13.0
	flagRadius     = 6.0
	footerGap      = 24.0
	padX           = 24.0
	titleBar       = 30.0
	padTop         = 18.0
	padBottom      = 22.0
	marginX        = 40.0
	marginTop      = 36.0
	footerZone     = 56.0
	minWindowWidth = 300.0
	cornerRadius   = 10.0
	shadowSigma    = 14.0
	shadowOffsetY  = 10.0
	footerBottom   = 20.0
	maxWidth       = 4000
	maxHeight      = 70000
)

type renderer struct {
	t       theme
	rows    [][]cell
	scale   float64
	version string

	w, h int

	winL, winT, winR, winB float64
	radius, border         float64
	textX, textTop, lh     float64
	baseline0, advPx       float64
	body, foot             *glyphs
	footerX, footerBase    float64
	promo                  []promoItem
	promoW                 float64
	shadowCX, shadowCY     float64
	shadowHW, shadowHH     float64
	shadowR                float64
}

type promoKind int

const (
	promoText promoKind = iota
	promoFlagPL
	promoFlagNL
)

type promoItem struct {
	kind  promoKind
	text  string
	color color.RGBA
	bold  bool
	gap   float64 // CSS-пиксели после элемента
}

func buildPromo(t theme) []promoItem {
	sep := mix(t.footer, t.canvas, 0.55)
	return []promoItem{
		{kind: promoFlagPL, gap: 6},
		{text: "Польша", color: t.footer, gap: 9},
		{text: "·", color: sep, gap: 9},
		{kind: promoFlagNL, gap: 6},
		{text: "Нидерланды", color: t.footer, gap: 10},
		{text: "·", color: sep, gap: 10},
		{text: "vyrex.co", color: t.accent, gap: 9},
		{text: "·", color: sep, gap: 9},
		{text: "промокод", color: t.footer, gap: 4},
		{text: "STEST", color: t.accent, bold: true},
	}
}

func measureFoot(g *glyphs, s string) float64 {
	x := 0.0
	for _, ch := range s {
		x += float64(g.glyph(ch).adv) / 64
	}
	return x
}

func newRenderer(t theme, rows [][]cell, cols int, scale int, version string) (*renderer, error) {
	if scale < 1 || scale > 4 {
		return nil, errors.New("масштаб должен быть от 1 до 4")
	}
	s := float64(scale)
	body, err := newGlyphs(bodyFontSize * s)
	if err != nil {
		return nil, err
	}
	foot, err := newGlyphs(footerFontSize * s)
	if err != nil {
		return nil, err
	}
	adv := float64(body.advance()) / 64
	if adv <= 0 {
		return nil, errors.New("шрифт не даёт ширину символа")
	}
	r := &renderer{
		t: t, rows: rows, scale: s, version: version,
		body: body, foot: foot,
		radius: cornerRadius * s,
		border: math.Max(1, s),
		lh:     bodyFontSize * lineHeight * s,
		advPx:  adv,
	}
	r.winL = marginX * s
	r.winT = marginTop * s
	r.promo = buildPromo(t)
	flagW := 2 * (flagRadius + 1) * s
	r.promoW = 0
	for _, it := range r.promo {
		if it.kind == promoText {
			r.promoW += measureFoot(foot, it.text)
		} else {
			r.promoW += flagW
		}
		r.promoW += it.gap * s
	}
	leftW := measureFoot(foot, ">_ scriptest v"+version)
	need := leftW + footerGap*s + r.promoW
	winW := math.Max(minWindowWidth*s, float64(cols)*adv+2*padX*s)
	if need > winW {
		winW = need
	}
	r.winR = r.winL + winW
	r.winB = r.winT + (titleBar+padTop+padBottom)*s + float64(len(rows))*r.lh
	r.textX = r.winL + padX*s
	r.textTop = r.winT + (titleBar+padTop)*s
	r.baseline0 = r.textTop + float64(body.ascent)/64
	r.w = int(math.Round(r.winR + marginX*s))
	r.h = int(math.Round(r.winB + footerZone*s))
	if r.w > maxWidth || r.h > maxHeight {
		return nil, errors.New("лог слишком длинный для одного PNG")
	}
	r.footerX = r.winL
	r.footerBase = float64(r.h) - footerBottom*s
	r.shadowR = r.radius
	r.shadowHW = (r.winR - r.winL) / 2
	r.shadowHH = (r.winB - r.winT) / 2
	r.shadowCX = (r.winL + r.winR) / 2
	r.shadowCY = (r.winT+r.winB)/2 + shadowOffsetY*s
	return r, nil
}

// row рисует одну полосу пикселей высотой 1. Память не зависит от высоты лога.
func (r *renderer) row(y int) []byte {
	buf := make([]byte, r.w*4)
	c := r.t.canvas
	for i := 0; i < len(buf); i += 4 {
		buf[i], buf[i+1], buf[i+2], buf[i+3] = c.R, c.G, c.B, 255
	}
	r.drawShadow(buf, y)
	r.drawWindow(buf, y)
	r.drawText(buf, y)
	r.drawFooter(buf, y)
	return buf
}

func blendAt(buf []byte, x int, c color.RGBA, a uint32) {
	if a == 0 || x < 0 || x*4+3 >= len(buf) {
		return
	}
	if a > 255 {
		a = 255
	}
	inv := 255 - a
	i := x * 4
	buf[i] = uint8((uint32(c.R)*a + uint32(buf[i])*inv + 127) / 255)
	buf[i+1] = uint8((uint32(c.G)*a + uint32(buf[i+1])*inv + 127) / 255)
	buf[i+2] = uint8((uint32(c.B)*a + uint32(buf[i+2])*inv + 127) / 255)
}

func fillSpan(buf []byte, x0, x1 int, c color.RGBA) {
	w := len(buf) / 4
	if x0 < 0 {
		x0 = 0
	}
	if x1 > w {
		x1 = w
	}
	for x := x0; x < x1; x++ {
		i := x * 4
		buf[i], buf[i+1], buf[i+2] = c.R, c.G, c.B
	}
}

func mix(a, b color.RGBA, t float64) color.RGBA {
	m := func(x, y uint8) uint8 { return uint8(float64(x)*(1-t) + float64(y)*t + 0.5) }
	return color.RGBA{m(a.R, b.R), m(a.G, b.G), m(a.B, b.B), 255}
}

// shadowAlpha — мягкая тень по расстоянию до скруглённого окна со сдвигом вниз.
func (r *renderer) shadowAlpha(px, py float64) float64 {
	qx := math.Abs(px-r.shadowCX) - (r.shadowHW - r.shadowR)
	qy := math.Abs(py-r.shadowCY) - (r.shadowHH - r.shadowR)
	d := math.Hypot(math.Max(qx, 0), math.Max(qy, 0)) + math.Min(math.Max(qx, qy), 0) - r.shadowR
	if d <= 0 {
		return 0
	}
	s := shadowSigma * r.scale
	return r.t.shadowAlpha * math.Exp(-(d*d)/(2*s*s))
}

func (r *renderer) drawShadow(buf []byte, y int) {
	fy := float64(y) + 0.5
	reach := 3 * shadowSigma * r.scale
	if fy < r.winT-reach || fy > r.winB+shadowOffsetY*r.scale+reach {
		return
	}
	if fy >= r.winT && fy < r.winB {
		r.shadowSpan(buf, fy, 0, int(r.winL))
		r.shadowSpan(buf, fy, int(r.winR), r.w)
		return
	}
	r.shadowSpan(buf, fy, 0, r.w)
}

func (r *renderer) shadowSpan(buf []byte, fy float64, x0, x1 int) {
	if x0 < 0 {
		x0 = 0
	}
	if x1 > r.w {
		x1 = r.w
	}
	for x := x0; x < x1; x++ {
		a := r.shadowAlpha(float64(x)+0.5, fy)
		if a < 0.004 {
			continue
		}
		blendAt(buf, x, r.t.shadow, uint32(a*255+0.5))
	}
}

// roundSpan возвращает горизонтальный отрезок строки y внутри скруглённого прямоугольника.
func roundSpan(y, top, bot, left, right, radius float64) (int, int, bool) {
	if y < top || y >= bot || right <= left || bot <= top {
		return 0, 0, false
	}
	dy := 0.0
	if y < top+radius {
		dy = top + radius - y
	} else if y > bot-radius {
		dy = y - (bot - radius)
	}
	if dy > radius {
		return 0, 0, false
	}
	dx := radius - math.Sqrt(math.Max(0, radius*radius-dy*dy))
	x0 := int(math.Ceil(left + dx))
	x1 := int(math.Floor(right-dx)) + 1
	if x1 <= x0 {
		return 0, 0, false
	}
	return x0, x1, true
}

func (r *renderer) drawWindow(buf []byte, y int) {
	fy := float64(y) + 0.5
	if x0, x1, ok := roundSpan(fy, r.winT, r.winB, r.winL, r.winR, r.radius); ok {
		fillSpan(buf, x0, x1, r.t.border)
	}
	b := r.border
	if x0, x1, ok := roundSpan(fy, r.winT+b, r.winB-b, r.winL+b, r.winR-b, math.Max(0, r.radius-b)); ok {
		fillSpan(buf, x0, x1, r.t.window)
	}
	dotY := r.winT + 12*r.scale
	dotR := 5.5 * r.scale
	for i, c := range [...]color.RGBA{rgb(0xff5a54), rgb(0xe6bf29), rgb(0x52c12b)} {
		drawDot(buf, r.winL+(14+19*float64(i))*r.scale, dotY, dotR, c, y)
	}
}

func drawDot(buf []byte, cx, cy, radius float64, c color.RGBA, y int) {
	drawCircle(buf, cx, cy, radius, c, y)
}

func drawCircle(buf []byte, cx, cy, radius float64, c color.RGBA, y int) {
	fy := float64(y) + 0.5
	if math.Abs(fy-cy) > radius+1 {
		return
	}
	x0 := int(cx - radius - 1)
	x1 := int(cx + radius + 2)
	for x := x0; x < x1; x++ {
		cov := radius + 0.5 - math.Hypot(float64(x)+0.5-cx, fy-cy)
		if cov <= 0 {
			continue
		}
		if cov > 1 {
			cov = 1
		}
		blendAt(buf, x, c, uint32(cov*255+0.5))
	}
}

var (
	flagPolandBands      = []color.RGBA{rgb(0xf4f4f4), rgb(0xdc143c)}
	flagNetherlandsBands = []color.RGBA{rgb(0xae1c28), rgb(0xf4f4f4), rgb(0x21468b)}
)

func drawFlag(buf []byte, cx, cy, radius, ring float64, border color.RGBA, bands []color.RGBA, y int) {
	drawCircle(buf, cx, cy, radius+ring, border, y)
	fy := float64(y) + 0.5
	if math.Abs(fy-cy) > radius+1 {
		return
	}
	idx := int((fy - (cy - radius)) / (2 * radius) * float64(len(bands)))
	if idx < 0 {
		idx = 0
	} else if idx >= len(bands) {
		idx = len(bands) - 1
	}
	drawCircle(buf, cx, cy, radius, bands[idx], y)
}

func (r *renderer) drawText(buf []byte, y int) {
	if len(r.rows) == 0 {
		return
	}
	fy := float64(y) + 0.5
	first := int(math.Floor((fy-r.textTop)/r.lh)) - 1
	last := int(math.Ceil((fy-r.textTop)/r.lh)) + 1
	if first < 0 {
		first = 0
	}
	if last > len(r.rows) {
		last = len(r.rows)
	}
	for i := first; i < last; i++ {
		rowTop := r.textTop + float64(i)*r.lh
		baseline := int(math.Round(r.baseline0 + float64(i)*r.lh))
		for col, c := range r.rows[i] {
			r.drawCell(buf, y, r.textX+float64(col)*r.advPx, rowTop, baseline, c)
		}
	}
}

func (r *renderer) drawCell(buf []byte, y int, x, rowTop float64, baseline int, c cell) {
	x0 := int(math.Round(x))
	x1 := int(math.Round(x + r.advPx))
	fg, bg := c.fg, c.bg
	if c.reverse {
		if bg.A == 0 {
			bg = r.t.window
		}
		fg, bg = bg, fg
	}
	if bg.A != 0 && float64(y) >= rowTop && float64(y) < rowTop+r.lh {
		fillSpan(buf, x0, x1, bg)
	}
	if c.char != ' ' && c.char != 0 {
		g := r.body.glyph(c.char)
		if g.mask != nil {
			color := fg
			if c.dim {
				back := r.t.window
				if bg.A != 0 {
					back = bg
				}
				color = mix(fg, back, 0.45)
			}
			gx := x0 + g.offX
			gy := baseline + g.offY
			drawMask(buf, g, gx, gy, y, color)
			if c.bold {
				// Второй проход со сдвигом на пиксель заменяет отдельный жирный шрифт.
				drawMask(buf, g, gx+1, gy, y, color)
			}
		}
	}
	if c.underline && y >= baseline+2*int(r.scale) && y < baseline+3*int(r.scale) {
		fillSpan(buf, x0, x1, fg)
	}
	if c.strike && y == baseline-int(0.32*bodyFontSize*r.scale) {
		fillSpan(buf, x0, x1, fg)
	}
}

func drawMask(buf []byte, g glyph, gx, gy, y int, c color.RGBA) {
	mb := g.mask.Bounds()
	if y < gy || y >= gy+mb.Dy() {
		return
	}
	my := y - gy
	w := len(buf) / 4
	for px := gx; px < gx+mb.Dx(); px++ {
		if px < 0 || px >= w {
			continue
		}
		mx := px - gx
		if !image.Pt(mx, my).In(mb) {
			continue
		}
		a := g.mask.AlphaAt(mx, my).A
		if a != 0 {
			blendAt(buf, px, c, uint32(a))
		}
	}
}

func (r *renderer) drawFooter(buf []byte, y int) {
	base := int(math.Round(r.footerBase))
	size := int(footerFontSize * r.scale)
	if y < base-size-4 || y > base+size/2+4 {
		return
	}
	x := r.footerX
	x = r.drawString(buf, y, x, base, ">_", r.t.accent, false)
	r.drawString(buf, y, x, base, " scriptest v"+r.version, r.t.footer, false)

	x = r.winR - r.promoW
	cy := r.footerBase - 0.35*footerFontSize*r.scale
	ring := r.scale
	flagR := flagRadius * r.scale
	flagStep := 2 * (flagR + ring)
	for _, it := range r.promo {
		switch it.kind {
		case promoFlagPL:
			drawFlag(buf, x+flagStep/2, cy, flagR, ring, r.t.border, flagPolandBands, y)
			x += flagStep
		case promoFlagNL:
			drawFlag(buf, x+flagStep/2, cy, flagR, ring, r.t.border, flagNetherlandsBands, y)
			x += flagStep
		default:
			x = r.drawString(buf, y, x, base, it.text, it.color, it.bold)
		}
		x += it.gap * r.scale
	}
}

func (r *renderer) drawString(buf []byte, y int, x float64, baseline int, s string, c color.RGBA, bold bool) float64 {
	for _, ch := range s {
		g := r.foot.glyph(ch)
		if g.mask != nil {
			gx := int(math.Round(x)) + g.offX
			drawMask(buf, g, gx, baseline+g.offY, y, c)
			if bold {
				drawMask(buf, g, gx+1, baseline+g.offY, y, c)
			}
		}
		x += float64(g.adv) / 64
	}
	return x
}
