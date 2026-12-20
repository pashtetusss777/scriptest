package main

import (
	"bufio"
	"errors"
	"fmt"
	"image"
	"image/color"
	"io"
	"math"
	"strconv"
	"strings"
)

type summaryTip struct {
	kind string // ok | bad | info
	text string
}

type summaryCat struct {
	label string
	grade int // 0..6 (0 = N/A)
	main  string
	extra string
}

type summaryRKN struct {
	present bool
	ok      int
	blocked int
	partial int
	total   int
}

type summaryData struct {
	done     string
	elapsed  string
	hw       string
	date     string
	overall  int
	avg      float64
	count    int
	title    string
	subtitle string
	tips     []summaryTip
	cats     []summaryCat
	ram      string
	rkn      summaryRKN
	issues   []string
}

type gradePalette struct {
	top    color.RGBA // верх градиента эмблемы
	bot    color.RGBA // низ градиента эмблемы
	ink    color.RGBA // цвет буквы внутри эмблемы
	accent color.RGBA // цвет бейджа, прогресса и акцента на тёмной теме
	light  color.RGBA // цвет бейджа, прогресса и акцента на светлой теме
}

var gradeNames = [7]string{"—", "F", "D", "C", "B", "A", "A+"}

var gradePalettes = [7]gradePalette{
	// 0: N/A
	{top: rgb(0x64748b), bot: rgb(0x475569), ink: rgb(0xffffff), accent: rgb(0x94a3b8), light: rgb(0x475569)},
	// 1: F
	{top: rgb(0xef4444), bot: rgb(0x991b1b), ink: rgb(0xffffff), accent: rgb(0xf87171), light: rgb(0xb91c1c)},
	// 2: D
	{top: rgb(0xf87171), bot: rgb(0xdc2626), ink: rgb(0xffffff), accent: rgb(0xf87171), light: rgb(0xdc2626)},
	// 3: C
	{top: rgb(0xfb923c), bot: rgb(0xea580c), ink: rgb(0xffffff), accent: rgb(0xfb923c), light: rgb(0xc2410c)},
	// 4: B
	{top: rgb(0xfbbf24), bot: rgb(0xd97706), ink: rgb(0x1c1404), accent: rgb(0xfbbf24), light: rgb(0xb45309)},
	// 5: A
	{top: rgb(0x34d399), bot: rgb(0x059669), ink: rgb(0xffffff), accent: rgb(0x34d399), light: rgb(0x047857)},
	// 6: A+
	{top: rgb(0xa78bfa), bot: rgb(0x6366f1), ink: rgb(0xffffff), accent: rgb(0xa78bfa), light: rgb(0x4f46e5)},
}

func clampGrade(g int) int {
	if g < 0 {
		return 0
	}
	if g > 6 {
		return 6
	}
	return g
}

func parseSummary(r io.Reader) (summaryData, error) {
	input := &io.LimitedReader{R: r, N: 1 << 20}
	scanner := bufio.NewScanner(input)
	scanner.Buffer(nil, 256<<10)
	var d summaryData
	lines := 0
	for scanner.Scan() {
		line := strings.TrimSuffix(scanner.Text(), "\r")
		if lines == 0 {
			line = strings.TrimPrefix(line, "\ufeff")
		}
		if line == "" {
			continue
		}
		key, val, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		lines++
		switch key {
		case "done":
			d.done = val
		case "elapsed":
			d.elapsed = val
		case "hw":
			d.hw = val
		case "date":
			d.date = val
		case "overall":
			if n, err := strconv.Atoi(val); err == nil {
				d.overall = clampGrade(n)
			}
		case "avg":
			if f, err := strconv.ParseFloat(val, 64); err == nil && f >= 0 && f <= 6 {
				d.avg = f
			}
		case "count":
			if n, err := strconv.Atoi(val); err == nil && n >= 0 {
				d.count = n
			}
		case "title":
			d.title = val
		case "subtitle":
			d.subtitle = val
		case "tip":
			if len(d.tips) < 4 {
				parts := strings.SplitN(val, "\t", 2)
				if len(parts) == 2 && parts[1] != "" {
					d.tips = append(d.tips, summaryTip{kind: parts[0], text: parts[1]})
				}
			}
		case "cat":
			if len(d.cats) < 4 {
				parts := strings.SplitN(val, "\t", 4)
				if len(parts) >= 2 {
					g, _ := strconv.Atoi(parts[1])
					cat := summaryCat{label: parts[0], grade: clampGrade(g)}
					if len(parts) > 2 {
						cat.main = parts[2]
					}
					if len(parts) > 3 {
						cat.extra = parts[3]
					}
					d.cats = append(d.cats, cat)
				}
			}
		case "ram":
			d.ram = val
		case "rkn":
			parts := strings.Split(val, "\t")
			if len(parts) >= 4 {
				okN, err1 := strconv.Atoi(parts[0])
				blkN, err2 := strconv.Atoi(parts[1])
				parN, err3 := strconv.Atoi(parts[2])
				totN, err4 := strconv.Atoi(parts[3])
				if err1 == nil && err2 == nil && err3 == nil && err4 == nil && totN > 0 {
					d.rkn = summaryRKN{present: true, ok: okN, blocked: blkN, partial: parN, total: totN}
				}
			}
		case "issue":
			if val != "" {
				d.issues = append(d.issues, val)
			}
		}
	}
	if err := scanner.Err(); err != nil {
		return d, err
	}
	if lines == 0 {
		return d, errors.New("пустые данные сводки")
	}
	if d.title == "" {
		d.title = "Оценка сервера"
	}
	if len(d.cats) == 0 {
		d.cats = []summaryCat{
			{label: "CPU"}, {label: "Диск"}, {label: "Сеть"}, {label: "IP"},
		}
	}
	return d, nil
}

func isLightTheme(t theme) bool {
	return int(t.window.R)+int(t.window.G)+int(t.window.B) > 384
}

func gradeColor(g int, light bool) color.RGBA {
	p := gradePalettes[clampGrade(g)]
	if light {
		return p.light
	}
	return p.accent
}

func blendRGBA(img *image.RGBA, x, y int, c color.RGBA, a uint32) {
	if a == 0 || x < 0 || y < 0 || x >= img.Rect.Dx() || y >= img.Rect.Dy() {
		return
	}
	if a > 255 {
		a = 255
	}
	off := y*img.Stride + x*4
	inv := 255 - a
	img.Pix[off] = uint8((uint32(c.R)*a + uint32(img.Pix[off])*inv + 127) / 255)
	img.Pix[off+1] = uint8((uint32(c.G)*a + uint32(img.Pix[off+1])*inv + 127) / 255)
	img.Pix[off+2] = uint8((uint32(c.B)*a + uint32(img.Pix[off+2])*inv + 127) / 255)
	img.Pix[off+3] = 255
}

func roundedBoxSDF(px, py, x, y, w, h, r float64) float64 {
	hw := w / 2
	hh := h / 2
	if r > hw {
		r = hw
	}
	if r > hh {
		r = hh
	}
	qx := math.Abs(px-(x+hw)) - (hw - r)
	qy := math.Abs(py-(y+hh)) - (hh - r)
	return math.Hypot(math.Max(qx, 0), math.Max(qy, 0)) + math.Min(math.Max(qx, qy), 0) - r
}

func fillRoundedRect(img *image.RGBA, x, y, w, h, r float64, colorAt func(u, v float64) color.RGBA) {
	if w <= 0 || h <= 0 {
		return
	}
	x0 := max(0, int(math.Floor(x-1)))
	y0 := max(0, int(math.Floor(y-1)))
	x1 := min(img.Rect.Dx(), int(math.Ceil(x+w+1)))
	y1 := min(img.Rect.Dy(), int(math.Ceil(y+h+1)))
	for py := y0; py < y1; py++ {
		fy := float64(py) + 0.5
		v := (fy - y) / h
		if v < 0 {
			v = 0
		} else if v > 1 {
			v = 1
		}
		for px := x0; px < x1; px++ {
			fx := float64(px) + 0.5
			dist := roundedBoxSDF(fx, fy, x, y, w, h, r)
			if dist >= 0.5 {
				continue
			}
			cov := 1.0
			if dist > -0.5 {
				cov = 0.5 - dist
			}
			u := (fx - x) / w
			if u < 0 {
				u = 0
			} else if u > 1 {
				u = 1
			}
			c := colorAt(u, v)
			a := uint32(cov*float64(c.A) + 0.5)
			blendRGBA(img, px, py, c, a)
		}
	}
}

func fillRoundedSolid(img *image.RGBA, x, y, w, h, r float64, c color.RGBA) {
	fillRoundedRect(img, x, y, w, h, r, func(_, _ float64) color.RGBA { return c })
}

func strokeRoundedRect(img *image.RGBA, x, y, w, h, r, bw float64, c color.RGBA) {
	if w <= 0 || h <= 0 || bw <= 0 {
		return
	}
	x0 := max(0, int(math.Floor(x-1)))
	y0 := max(0, int(math.Floor(y-1)))
	x1 := min(img.Rect.Dx(), int(math.Ceil(x+w+1)))
	y1 := min(img.Rect.Dy(), int(math.Ceil(y+h+1)))
	half := bw / 2
	for py := y0; py < y1; py++ {
		fy := float64(py) + 0.5
		for px := x0; px < x1; px++ {
			fx := float64(px) + 0.5
			dist := roundedBoxSDF(fx, fy, x, y, w, h, r)
			// Внутренняя граница толщиной bw вдоль dist ∈ [-bw, 0].
			d := math.Abs(dist+half) - half
			if d >= 0.5 {
				continue
			}
			cov := 1.0
			if d > -0.5 {
				cov = 0.5 - d
			}
			a := uint32(cov*float64(c.A) + 0.5)
			blendRGBA(img, px, py, c, a)
		}
	}
}

func fillCircleRGBA(img *image.RGBA, cx, cy, r float64, c color.RGBA) {
	y0 := max(0, int(math.Floor(cy-r-1)))
	y1 := min(img.Rect.Dy(), int(math.Ceil(cy+r+1)))
	x0 := max(0, int(math.Floor(cx-r-1)))
	x1 := min(img.Rect.Dx(), int(math.Ceil(cx+r+1)))
	for py := y0; py < y1; py++ {
		fy := float64(py) + 0.5
		for px := x0; px < x1; px++ {
			cov := r + 0.5 - math.Hypot(float64(px)+0.5-cx, fy-cy)
			if cov <= 0 {
				continue
			}
			if cov > 1 {
				cov = 1
			}
			blendRGBA(img, px, py, c, uint32(cov*float64(c.A)+0.5))
		}
	}
}

func drawGlyphsRGBA(img *image.RGBA, g *glyphs, x, baseline float64, s string, c color.RGBA, boldSpan int) float64 {
	base := int(math.Round(baseline))
	for _, ch := range s {
		gl := g.glyph(ch)
		if gl.mask != nil {
			mb := gl.mask.Bounds()
			gx0 := int(math.Round(x)) + gl.offX
			gy := base + gl.offY
			for pass := 0; pass <= boldSpan; pass++ {
				gx := gx0 + pass
				for my := 0; my < mb.Dy(); my++ {
					py := gy + my
					if py < 0 || py >= img.Rect.Dy() {
						continue
					}
					for mx := 0; mx < mb.Dx(); mx++ {
						a := gl.mask.AlphaAt(mx, my).A
						if a != 0 {
							blendRGBA(img, gx+mx, py, c, uint32(a))
						}
					}
				}
			}
		}
		x += float64(gl.adv) / 64
	}
	return x
}

func truncateText(g *glyphs, s string, maxW float64) string {
	if measureFoot(g, s) <= maxW {
		return s
	}
	ellW := measureFoot(g, "…")
	if ellW >= maxW {
		return ""
	}
	runes := []rune(s)
	w := 0.0
	for i, r := range runes {
		rw := float64(g.glyph(r).adv) / 64
		if w+rw+ellW > maxW {
			return strings.TrimRight(string(runes[:i]), " ·,-") + "…"
		}
		w += rw
	}
	return s
}

func drawProgressBar(img *image.RGBA, x, y, w, h, ratio float64, track, startC, endC color.RGBA) {
	r := h / 2
	fillRoundedSolid(img, x, y, w, h, r, track)
	if ratio <= 0 {
		return
	}
	if ratio > 1 {
		ratio = 1
	}
	fw := w * ratio
	if fw < h {
		fw = h
	}
	fillRoundedRect(img, x, y, fw, h, r, func(u, _ float64) color.RGBA {
		return mix(startC, endC, u)
	})
}

func renderSummary(input io.Reader, t theme, version string, scale int) (image.Image, error) {
	if scale < 1 || scale > 4 {
		return nil, errors.New("масштаб должен быть от 1 до 4")
	}
	d, err := parseSummary(input)
	if err != nil {
		return nil, err
	}

	s := float64(scale)
	bold := max(1, scale/2)
	heavyBold := scale

	fTitle, err := newGlyphs(19 * s)
	if err != nil {
		return nil, err
	}
	fHero, err := newGlyphs(21 * s)
	if err != nil {
		return nil, err
	}
	fCardTitle, err := newGlyphs(15.5 * s)
	if err != nil {
		return nil, err
	}
	fMain, err := newGlyphs(14.5 * s)
	if err != nil {
		return nil, err
	}
	fSub, err := newGlyphs(13 * s)
	if err != nil {
		return nil, err
	}
	fSmall, err := newGlyphs(11.5 * s)
	if err != nil {
		return nil, err
	}
	fFoot, err := newGlyphs(footerFontSize * s)
	if err != nil {
		return nil, err
	}
	gradeText := gradeNames[d.overall]
	emblemFontSize := 58.0
	if len(gradeText) > 1 {
		emblemFontSize = 46.0
	}
	fEmblem, err := newGlyphs(emblemFontSize * s)
	if err != nil {
		return nil, err
	}

	light := isLightTheme(t)
	cardBg := rgb(0x1d212a)
	cardBorder := rgb(0x2c3240)
	stripBg := rgb(0x1b1f27)
	trackBg := rgb(0x272d3a)
	if light {
		cardBg = rgb(0xffffff)
		cardBorder = rgb(0xd8dee9)
		stripBg = rgb(0xf1f4f9)
		trackBg = rgb(0xe2e7f0)
	}
	okColor := rgb(0x34d399)
	badColor := rgb(0xf87171)
	warnColor := rgb(0xfbbf24)
	if light {
		okColor = rgb(0x047857)
		badColor = rgb(0xdc2626)
		warnColor = rgb(0xb45309)
	}

	// Ширина окна: фиксированная 940 CSS-px, расширяется если футер шире.
	promo := buildPromo(t)
	flagW := 2 * (flagRadius + 1) * s
	promoW := 0.0
	for _, it := range promo {
		if it.kind == promoText {
			promoW += measureFoot(fFoot, it.text)
		} else {
			promoW += flagW
		}
		promoW += it.gap * s
	}
	leftFooterW := measureFoot(fFoot, ">_ scriptest v"+version)
	needWinW := leftFooterW + footerGap*s + promoW
	winW := math.Max(940*s, needWinW)
	pad := 28 * s
	contentW := winW - 2*pad

	// Расчёт вертикальных координат секций (CSS * scale).
	winL := marginX * s
	winT := marginTop * s
	curY := winT + (titleBar+18)*s

	headerY := curY
	curY += 32 * s

	hwY := 0.0
	hwH := 34 * s
	if d.hw != "" {
		curY += 12 * s
		hwY = curY
		curY += hwH
	}

	curY += 16 * s
	heroY := curY
	emblemSize := 114 * s
	rightHeroH := 56 * s
	if len(d.tips) > 0 {
		rightHeroH = 74*s + float64(len(d.tips)-1)*23*s
	}
	heroInnerH := math.Max(emblemSize, rightHeroH)
	heroH := heroInnerH + 44*s
	curY += heroH

	curY += 16 * s
	gridY := curY
	gridGap := 14 * s
	cardW := (contentW - gridGap) / 2
	cardH := 112 * s
	gridRows := (len(d.cats) + 1) / 2
	curY += float64(gridRows)*cardH + float64(max(0, gridRows-1))*gridGap

	hasSec := d.ram != "" || d.rkn.present
	secY := 0.0
	secH := 46 * s
	if hasSec {
		curY += 14 * s
		secY = curY
		curY += secH
	}

	issueY := 0.0
	issueH := 36 * s
	if len(d.issues) > 0 {
		curY += 12 * s
		issueY = curY
		curY += issueH
	}

	curY += 18 * s
	legendY := curY
	curY += 16 * s

	winB := curY + 18*s
	w := int(math.Round(winL + winW + marginX*s))
	h := int(math.Round(winB + footerZone*s))

	img := image.NewRGBA(image.Rect(0, 0, w, h))
	// Заливаем полотно цветом canvas.
	for y := 0; y < h; y++ {
		off := y * img.Stride
		for x := 0; x < w; x++ {
			img.Pix[off] = t.canvas.R
			img.Pix[off+1] = t.canvas.G
			img.Pix[off+2] = t.canvas.B
			img.Pix[off+3] = 255
			off += 4
		}
	}

	// Внешнее окно и рамка.
	borderW := math.Max(1, s)
	fillRoundedSolid(img, winL, winT, winW, winB-winT, 12*s, t.window)
	strokeRoundedRect(img, winL, winT, winW, winB-winT, 12*s, borderW, t.border)

	// Точки окна macOS в заголовке.
	dotY := winT + 14*s
	dotR := 5.5 * s
	for i, c := range [...]color.RGBA{rgb(0xff5a54), rgb(0xe6bf29), rgb(0x52c12b)} {
		fillCircleRGBA(img, winL+(14+19*float64(i))*s, dotY, dotR, c)
	}
	if d.date != "" {
		dw := measureFoot(fSmall, d.date)
		drawGlyphsRGBA(img, fSmall, winL+winW-pad-dw, winT+18*s, d.date, mix(t.footer, t.window, 0.25), 0)
	}

	// Шапка: SCRIPTEST / Оценка сервера + пилюли статуса и времени.
	cL := winL + pad
	cR := winL + winW - pad
	hBase := headerY + 21*s
	x := drawGlyphsRGBA(img, fTitle, cL, hBase, "SCRIPTEST", t.accent, bold)
	x = drawGlyphsRGBA(img, fTitle, x, hBase, "  /  ", mix(t.footer, t.window, 0.35), 0)
	drawGlyphsRGBA(img, fTitle, x, hBase, "Оценка сервера", t.text, bold)

	pillH := 28 * s
	pillY := headerY + 2*s
	rightX := cR
	if d.elapsed != "" {
		tw := measureFoot(fSub, d.elapsed)
		pw := tw + 24*s
		px := rightX - pw
		fillRoundedSolid(img, px, pillY, pw, pillH, pillH/2, stripBg)
		strokeRoundedRect(img, px, pillY, pw, pillH, pillH/2, borderW, cardBorder)
		drawGlyphsRGBA(img, fSub, px+12*s, pillY+18.5*s, d.elapsed, t.footer, 0)
		rightX = px - 8*s
	}
	if d.done != "" {
		statusText := "Успешно " + d.done
		dotC := okColor
		if len(d.issues) > 0 {
			dotC = warnColor
		}
		tw := measureFoot(fSub, statusText)
		pw := tw + 34*s
		px := rightX - pw
		fillRoundedSolid(img, px, pillY, pw, pillH, pillH/2, mix(stripBg, dotC, 0.12))
		strokeRoundedRect(img, px, pillY, pw, pillH, pillH/2, borderW, mix(cardBorder, dotC, 0.35))
		fillCircleRGBA(img, px+13*s, pillY+pillH/2, 3.5*s, dotC)
		drawGlyphsRGBA(img, fSub, px+22*s, pillY+18.5*s, statusText, t.text, bold)
	}

	// Полоса характеристик сервера.
	if d.hw != "" {
		fillRoundedSolid(img, cL, hwY, contentW, hwH, 8*s, stripBg)
		strokeRoundedRect(img, cL, hwY, contentW, hwH, 8*s, borderW, cardBorder)
		tagW := 42 * s
		tagH := 20 * s
		tagY := hwY + (hwH-tagH)/2
		fillRoundedSolid(img, cL+8*s, tagY, tagW, tagH, 5*s, mix(stripBg, t.accent, 0.18))
		tw := measureFoot(fSmall, "SYS")
		drawGlyphsRGBA(img, fSmall, cL+8*s+(tagW-tw)/2, tagY+14*s, "SYS", t.accent, bold)
		hwText := truncateText(fSub, d.hw, contentW-tagW-28*s)
		drawGlyphsRGBA(img, fSub, cL+tagW+18*s, hwY+21.5*s, hwText, t.footer, 0)
	}

	// Карточка общего итога (Hero).
	gp := gradePalettes[d.overall]
	gAccent := gradeColor(d.overall, light)
	tintMix := 0.08
	if light {
		tintMix = 0.06
	}
	heroFill := mix(cardBg, gAccent, tintMix)
	heroBorder := mix(cardBorder, gAccent, 0.38)
	fillRoundedSolid(img, cL, heroY, contentW, heroH, 12*s, heroFill)
	strokeRoundedRect(img, cL, heroY, contentW, heroH, 12*s, borderW, heroBorder)

	// Крупная градиентная эмблема оценки слева.
	emX := cL + 22*s
	emY := heroY + (heroH-emblemSize)/2
	fillRoundedRect(img, emX, emY, emblemSize, emblemSize, 18*s, func(u, v float64) color.RGBA {
		return mix(gp.top, gp.bot, 0.75*v+0.25*u)
	})
	strokeRoundedRect(img, emX, emY, emblemSize, emblemSize, 18*s, borderW, color.RGBA{255, 255, 255, 55})

	// Центрируем крупный векторный глиф оценки внутри квадрата.
	gw := measureFoot(fEmblem, gradeText)
	emAscent := float64(fEmblem.ascent) / 64
	gx := emX + (emblemSize-gw)/2 - float64(heavyBold)/2
	gy := emY + (emblemSize+emAscent*0.66)/2
	drawGlyphsRGBA(img, fEmblem, gx, gy, gradeText, gp.ink, heavyBold)

	// Правая часть Hero-карточки: заголовок, подзаголовок-тег, шкала балла и тезисы.
	rx := emX + emblemSize + 24*s
	rw := cR - 22*s - rx
	ry := heroY + (heroH-rightHeroH)/2

	titleText := truncateText(fHero, d.title, rw)
	tx := drawGlyphsRGBA(img, fHero, rx, ry+19*s, titleText, t.text, bold)
	if d.subtitle != "" {
		subMax := cR - 22*s - (tx + 14*s)
		if subMax > 80*s {
			subStr := truncateText(fSmall, d.subtitle, subMax-20*s)
			sw := measureFoot(fSmall, subStr) + 18*s
			sh := 23 * s
			sx := tx + 12*s
			sy := ry + 1*s
			fillRoundedSolid(img, sx, sy, sw, sh, sh/2, mix(heroFill, gAccent, 0.16))
			strokeRoundedRect(img, sx, sy, sw, sh, sh/2, borderW, mix(heroBorder, gAccent, 0.30))
			drawGlyphsRGBA(img, fSmall, sx+9*s, sy+15.5*s, subStr, gAccent, bold)
		}
	}

	// Полоса общей оценки + числовой балл справа.
	barY := ry + 34*s
	scoreLabel := "Нет данных"
	if d.count > 0 {
		scoreLabel = fmt.Sprintf("%.2f / 6.00", d.avg)
	}
	scoreW := measureFoot(fMain, scoreLabel)
	barW := rw - scoreW - 14*s
	if barW > 40*s {
		drawProgressBar(img, rx, barY+3*s, barW, 9*s, d.avg/6.0, trackBg, gp.top, gp.bot)
	}
	if d.count > 0 {
		numStr := fmt.Sprintf("%.2f", d.avg)
		nx := drawGlyphsRGBA(img, fMain, rx+barW+14*s, barY+12*s, numStr, gAccent, bold)
		drawGlyphsRGBA(img, fMain, nx, barY+12*s, " / 6.00", t.footer, 0)
	} else {
		drawGlyphsRGBA(img, fSub, rx+barW+14*s, barY+12*s, scoreLabel, t.footer, 0)
	}

	// Тезисы (сильные и слабые стороны).
	tipY := barY + 34*s
	for _, tip := range d.tips {
		dotC := t.accent
		switch tip.kind {
		case "ok":
			dotC = okColor
		case "bad":
			dotC = badColor
		}
		fillCircleRGBA(img, rx+5*s, tipY-4.5*s, 3.6*s, dotC)
		txt := truncateText(fMain, tip.text, rw-18*s)
		drawGlyphsRGBA(img, fMain, rx+16*s, tipY, txt, t.text, 0)
		tipY += 23 * s
	}

	// Сетка 2×2 карточек категорий (CPU, Диск, Сеть, IP).
	for i, cat := range d.cats {
		col := i % 2
		row := i / 2
		cx := cL + float64(col)*(cardW+gridGap)
		cy := gridY + float64(row)*(cardH+gridGap)

		fillRoundedSolid(img, cx, cy, cardW, cardH, 10*s, cardBg)
		strokeRoundedRect(img, cx, cy, cardW, cardH, 10*s, borderW, cardBorder)

		catC := gradeColor(cat.grade, light)
		catP := gradePalettes[cat.grade]

		// Акцентная вертикальная риска слева от названия категории.
		accentCol := catC
		if cat.grade == 0 {
			accentCol = cardBorder
		}
		fillRoundedSolid(img, cx+16*s, cy+16*s, 3.5*s, 16*s, 1.75*s, accentCol)
		drawGlyphsRGBA(img, fCardTitle, cx+27*s, cy+29*s, cat.label, t.text, bold)

		// Пилюля оценки справа вверху карточки.
		badgeTxt := "N/A"
		if cat.grade > 0 {
			badgeTxt = gradeNames[cat.grade]
		}
		bw := math.Max(42*s, measureFoot(fSub, badgeTxt)+18*s)
		bh := 24 * s
		bx := cx + cardW - 16*s - bw
		by := cy + 12*s
		if cat.grade > 0 {
			fillRoundedSolid(img, bx, by, bw, bh, 6*s, mix(cardBg, catC, 0.18))
			strokeRoundedRect(img, bx, by, bw, bh, 6*s, borderW, mix(cardBorder, catC, 0.45))
			tw := measureFoot(fSub, badgeTxt)
			drawGlyphsRGBA(img, fSub, bx+(bw-tw)/2, by+16.5*s, badgeTxt, catC, bold)
		} else {
			fillRoundedSolid(img, bx, by, bw, bh, 6*s, stripBg)
			strokeRoundedRect(img, bx, by, bw, bh, 6*s, borderW, cardBorder)
			tw := measureFoot(fSub, badgeTxt)
			drawGlyphsRGBA(img, fSub, bx+(bw-tw)/2, by+16.5*s, badgeTxt, t.footer, 0)
		}

		// Тонкая полоса прогресса категории.
		drawProgressBar(img, cx+16*s, cy+45*s, cardW-32*s, 5*s, float64(cat.grade)/6.0, trackBg, catP.top, catP.bot)

		// Основная и дополнительная метрики.
		mainStr := cat.main
		mainCol := t.text
		mainBold := bold
		if mainStr == "" {
			mainStr = "Нет измерений"
			mainCol = t.footer
			mainBold = 0
		}
		mainStr = truncateText(fMain, mainStr, cardW-32*s)
		drawGlyphsRGBA(img, fMain, cx+16*s, cy+73*s, mainStr, mainCol, mainBold)

		if cat.extra != "" {
			extraStr := truncateText(fSub, cat.extra, cardW-32*s)
			drawGlyphsRGBA(img, fSub, cx+16*s, cy+95*s, extraStr, t.footer, 0)
		}
	}

	// Дополнительная полоса RAM и/или РКН.
	if hasSec {
		drawChipCard := func(x, w float64, tag string, tagColor color.RGBA, drawContent func(cx, maxW float64)) {
			fillRoundedSolid(img, x, secY, w, secH, 10*s, cardBg)
			strokeRoundedRect(img, x, secY, w, secH, 10*s, borderW, cardBorder)
			tw := math.Max(44*s, measureFoot(fSmall, tag)+16*s)
			th := 22 * s
			ty := secY + (secH-th)/2
			fillRoundedSolid(img, x+14*s, ty, tw, th, 6*s, mix(cardBg, tagColor, 0.16))
			strokeRoundedRect(img, x+14*s, ty, tw, th, 6*s, borderW, mix(cardBorder, tagColor, 0.40))
			ltw := measureFoot(fSmall, tag)
			drawGlyphsRGBA(img, fSmall, x+14*s+(tw-ltw)/2, ty+15*s, tag, tagColor, bold)
			drawContent(x+14*s+tw+12*s, w-tw-38*s)
		}

		drawRKN := func(cx, maxW float64) {
			base := secY + 28*s
			rx := drawGlyphsRGBA(img, fMain, cx, base, fmt.Sprintf("OK %d", d.rkn.ok), okColor, bold)
			rx = drawGlyphsRGBA(img, fMain, rx, base, " · ", t.footer, 0)
			blkC := t.footer
			if d.rkn.blocked > 0 {
				blkC = badColor
			}
			rx = drawGlyphsRGBA(img, fMain, rx, base, fmt.Sprintf("BLOCKED %d", d.rkn.blocked), blkC, bold)
			if d.rkn.partial > 0 {
				rx = drawGlyphsRGBA(img, fMain, rx, base, " · ", t.footer, 0)
				rx = drawGlyphsRGBA(img, fMain, rx, base, fmt.Sprintf("PARTIAL %d", d.rkn.partial), warnColor, bold)
			}
			tot := fmt.Sprintf(" (%d)", d.rkn.total)
			if rx-cx+measureFoot(fSub, tot) <= maxW {
				drawGlyphsRGBA(img, fSub, rx, base, tot, t.footer, 0)
			}
		}

		if d.ram != "" && d.rkn.present {
			drawChipCard(cL, cardW, "RAM", t.accent, func(cx, maxW float64) {
				drawGlyphsRGBA(img, fMain, cx, secY+28*s, truncateText(fMain, d.ram, maxW), t.text, bold)
			})
			drawChipCard(cL+cardW+gridGap, cardW, "РКН", okColor, drawRKN)
		} else if d.ram != "" {
			drawChipCard(cL, contentW, "RAM", t.accent, func(cx, maxW float64) {
				drawGlyphsRGBA(img, fMain, cx, secY+28*s, truncateText(fMain, d.ram, maxW), t.text, bold)
			})
		} else {
			drawChipCard(cL, contentW, "РКН", okColor, drawRKN)
		}
	}

	// Полоса предупреждений о проблемных тестах (если есть).
	if len(d.issues) > 0 {
		fillRoundedSolid(img, cL, issueY, contentW, issueH, 8*s, mix(cardBg, warnColor, 0.10))
		strokeRoundedRect(img, cL, issueY, contentW, issueH, 8*s, borderW, mix(cardBorder, warnColor, 0.40))
		fillCircleRGBA(img, cL+15*s, issueY+issueH/2, 3.5*s, warnColor)
		line := "Не пройдены: " + strings.Join(d.issues, " · ")
		drawGlyphsRGBA(img, fSub, cL+26*s, issueY+22.5*s, truncateText(fSub, line, contentW-38*s), warnColor, 0)
	}

	// Легенда шкалы внизу окна.
	legend := "Шкала: A+ (6) · A (5) · B (4) · C (3) · D (2) · F (1) · N/A не учитывается"
	drawGlyphsRGBA(img, fSmall, cL, legendY+10*s, legend, mix(t.footer, t.window, 0.28), 0)

	// Фирменный подвал (используем drawFooter из render.go без дублирования).
	footR := &renderer{
		t:          t,
		scale:      s,
		version:    version,
		w:          w,
		h:          h,
		winL:       winL,
		winR:       winL + winW,
		foot:       fFoot,
		footerX:    winL,
		footerBase: float64(h) - footerBottom*s,
		promo:      promo,
		promoW:     promoW,
	}
	yStart := max(0, int(math.Floor(winB)))
	for y := yStart; y < h; y++ {
		row := img.Pix[y*img.Stride : y*img.Stride+w*4]
		footR.drawFooter(row, y)
	}

	return img, nil
}
