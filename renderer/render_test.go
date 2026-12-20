package main

import (
	"bytes"
	"image"
	"image/png"
	"strings"
	"testing"
)

func renderSample(t *testing.T, themeName, version string) image.Image {
	t.Helper()
	var out bytes.Buffer
	rows, cols, err := layout(strings.NewReader("\x1b[32mOK\x1b[0m 12.34\n\x1b[38;2;147;169;255mСиний\x1b[0m текст\n"), themes[themeName], version)
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRenderer(themes[themeName], rows, cols, 1, version)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(&out, newImage(r)); err != nil {
		t.Fatal(err)
	}
	img, err := png.Decode(&out)
	if err != nil {
		t.Fatal(err)
	}
	return img
}

func renderBytes(t *testing.T, themeName, version, text string) []byte {
	t.Helper()
	rows, cols, err := layout(strings.NewReader(text), themes[themeName], "")
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRenderer(themes[themeName], rows, cols, 1, version)
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := png.Encode(&out, newImage(r)); err != nil {
		t.Fatal(err)
	}
	return out.Bytes()
}

func TestRenderOpaqueWithCanvas(t *testing.T) {
	for _, name := range []string{"dark", "light"} {
		img := renderSample(t, name, "0.3.21")
		b := img.Bounds()
		if b.Dx() < 300 || b.Dy() < 100 {
			t.Fatalf("%s: слишком маленький PNG %v", name, b)
		}
		want := themes[name].canvas
		for _, p := range [][2]int{{0, 0}, {b.Dx() - 1, 0}, {0, b.Dy() - 1}, {b.Dx() - 1, b.Dy() - 1}} {
			r, g, bl, a := img.At(p[0], p[1]).RGBA()
			if a != 0xffff {
				t.Fatalf("%s: пиксель %v не непрозрачный: alpha=%d", name, p, a)
			}
			if uint8(r>>8) != want.R || uint8(g>>8) != want.G || uint8(bl>>8) != want.B {
				t.Fatalf("%s: фон в %v не совпал: %d,%d,%d", name, p, r>>8, g>>8, bl>>8)
			}
		}
	}
}

func TestRenderDrawsFooterAndText(t *testing.T) {
	dark := themes["dark"]
	img := renderSample(t, "dark", "0.3.21")
	b := img.Bounds()

	found := 0
	for y := b.Dy() - 40; y < b.Dy(); y++ {
		for x := 0; x < 200; x++ {
			r, g, bl, _ := img.At(x, y).RGBA()
			if uint8(r>>8) != dark.canvas.R || uint8(g>>8) != dark.canvas.G || uint8(bl>>8) != dark.canvas.B {
				found++
			}
		}
	}
	if found < 50 {
		t.Fatalf("внизу слева нет подписи версии: пикселей %d", found)
	}

	inWindow := false
	for y := b.Dy() / 2; y < b.Dy()/2+40 && !inWindow; y++ {
		for x := 60; x < 220; x++ {
			r, g, bl, _ := img.At(x, y).RGBA()
			if uint8(r>>8) != dark.window.R || uint8(g>>8) != dark.window.G || uint8(bl>>8) != dark.window.B {
				inWindow = true
				break
			}
		}
	}
	if !inWindow {
		t.Fatal("в окне не нарисован текст")
	}
}

func TestPromoFooterContent(t *testing.T) {
	joined := ""
	flags := map[promoKind]bool{}
	for _, it := range buildPromo(themes["dark"]) {
		joined += it.text + "|"
		flags[it.kind] = true
	}
	for _, want := range []string{"Польша", "Нидерланды", "vyrex.co", "промокод ", "STEST"} {
		if !strings.Contains(joined, want) {
			t.Fatalf("в промо-подвале нет %q: %q", want, joined)
		}
	}
	if !flags[promoFlagPL] || !flags[promoFlagNL] {
		t.Fatal("в промо-подвале нет флагов Польши и Нидерландов")
	}
}

func TestRenderVersionChangesImage(t *testing.T) {
	if bytes.Equal(
		renderBytes(t, "dark", "0.3.21", "текст\n"),
		renderBytes(t, "dark", "0.3.22", "текст\n"),
	) {
		t.Fatal("версия в подписи не влияет на PNG")
	}
}

func TestRenderDifferentTextDiffers(t *testing.T) {
	if bytes.Equal(renderBytes(t, "dark", "0.3.21", "AAA\n"), renderBytes(t, "dark", "0.3.21", "WWW\n")) {
		t.Fatal("разный текст даёт одинаковый PNG")
	}
}

func TestLayoutRejectsHugeLog(t *testing.T) {
	var b strings.Builder
	for range maxRows + 1 {
		b.WriteString("a\n")
	}
	if _, _, err := layout(strings.NewReader(b.String()), themes["dark"], ""); err == nil {
		t.Fatal("слишком длинный лог принят")
	}
}

func TestRendererAcceptsMaxRowsAndScales(t *testing.T) {
	var b strings.Builder
	for range maxRows {
		b.WriteString("a\n")
	}
	rows, cols, err := layout(strings.NewReader(b.String()), themes["dark"], "0.3.30")
	if err != nil {
		t.Fatalf("layout на %d строках: %v", maxRows, err)
	}
	if _, err := newRenderer(themes["dark"], rows, cols, 2, "0.3.30"); err != nil {
		t.Fatalf("newRenderer(scale=2) отклонил %d строк: %v", maxRows, err)
	}
	wideRows, wideCols, err := layout(strings.NewReader(strings.Repeat("A", columns)+"\n"), themes["dark"], "0.3.30")
	if err != nil {
		t.Fatal(err)
	}
	for _, scale := range []int{1, 2, 3, 4} {
		if _, err := newRenderer(themes["dark"], wideRows, wideCols, scale, "0.3.30"); err != nil {
			t.Fatalf("newRenderer(scale=%d, cols=%d): %v", scale, wideCols, err)
		}
	}
	// Обычный лог 1500×120 на scale=2 должен укладываться в maxPixels.
	var regular strings.Builder
	regRow := strings.Repeat("a", columns) + "\n"
	for range maxRows {
		regular.WriteString(regRow)
	}
	regRows, regCols, err := layout(strings.NewReader(regular.String()), themes["dark"], "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := newRenderer(themes["dark"], regRows, regCols, 2, "0.5.1"); err != nil {
		t.Fatalf("обычный лог %dx%d на scale=2 отклонён: %v", maxRows, columns, err)
	}
	// Бомба из 1500 широких строк (192 кол.) на scale=2 превышает maxPixels и должна отклоняться.
	var bomb strings.Builder
	row := "│" + strings.Repeat("x", tableColumns-1) + "\n"
	for range maxRows {
		bomb.WriteString(row)
	}
	bombRows, bombCols, err := layout(strings.NewReader(bomb.String()), themes["dark"], "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := newRenderer(themes["dark"], bombRows, bombCols, 2, "0.5.1"); err == nil {
		t.Fatal("огромное полотно (>maxPixels) не отклонено")
	}
}

func TestGlyphCacheSharesNotdefAndCapsSize(t *testing.T) {
	g, err := newGlyphs(22)
	if err != nil {
		t.Fatal(err)
	}
	a := g.glyph(0xE100)
	b := g.glyph(0xE101)
	if a.mask == nil {
		t.Fatal(".notdef маска пуста")
	}
	if a.mask != b.mask {
		t.Fatal("неизвестные руны не переиспользуют общую маску .notdef")
	}
	for i := range maxGlyphCache + 500 {
		gl := g.glyph(rune(0xF0000 + i))
		if gl.mask != a.mask {
			t.Fatal("неизвестная руна получила отдельную маску вместо .notdef")
		}
	}
	if len(g.cache) > maxGlyphCache {
		t.Fatalf("кэш превысил лимит %d: %d", maxGlyphCache, len(g.cache))
	}
}

func TestRenderBoldBgDimStrikeAndEmptyVersion(t *testing.T) {
	dark := themes["dark"]
	// Пустая версия не рисует лишнюю "v".
	rows, cols, err := layout(strings.NewReader("OK\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	rNoVer, err := newRenderer(dark, rows, cols, 1, "")
	if err != nil || rNoVer.verLabel != " scriptest" {
		t.Fatalf("неверная подпись без версии: %q, err=%v", rNoVer.verLabel, err)
	}

	// Dim + зачёркивание на scale=2: толщина линии 2 px, цвет приглушён.
	rows, cols, err = layout(strings.NewReader("\x1b[2;9;31mA\x1b[0m\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRenderer(dark, rows, cols, 2, "")
	if err != nil {
		t.Fatal(err)
	}
	wantDim := mix(dark.palette[1], dark.window, 0.45)
	baseline := int(r.baseline0 + 0.5)
	strikeY := baseline - int(0.32*bodyFontSize*r.scale)
	buf := make([]byte, r.w*4)
	px := int(r.textX+0.5) * 4
	for dy := range 2 {
		r.renderRow(buf, strikeY+dy)
		if buf[px] != wantDim.R || buf[px+1] != wantDim.G || buf[px+2] != wantDim.B {
			t.Fatalf("dim+strike строка +%d: got %d,%d,%d want %d,%d,%d",
				dy, buf[px], buf[px+1], buf[px+2], wantDim.R, wantDim.G, wantDim.B)
		}
	}

	// Двухпроходная отрисовка: bold-глиф перед ячейкой с фоном не затирается её фоном.
	rows, cols, err = layout(strings.NewReader("\x1b[1;38;2;255;255;255m█\x1b[0;48;2;0;0;200m \x1b[0m\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	r2, err := newRenderer(dark, rows, cols, 2, "")
	if err != nil {
		t.Fatal(err)
	}
	buf2 := make([]byte, r2.w*4)
	xNext := int(r2.textX + r2.advPx + 0.5)
	blended := false
	for y := int(r2.textTop); y < int(r2.textTop+r2.lh); y++ {
		r2.renderRow(buf2, y)
		i := xNext * 4
		if buf2[i] > 0 || buf2[i+1] > 0 {
			blended = true
			break
		}
	}
	if !blended {
		t.Fatal("фон соседней ячейки затёр выступ bold-глифа")
	}
}

func TestRenderRectFlags(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("🇵🇱 ☁ 🇯🇵\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRenderer(dark, rows, cols, 2, "0.5.3")
	if err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, r.w*4)
	baseline := int(r.baseline0 + 0.5)
	capMid := int(float64(baseline) - 0.34*bodyFontSize*r.scale)
	// Польша: верхняя половина белая, нижняя — красная.
	plX := int(r.textX+0.8*r.advPx) * 4
	r.renderRow(buf, capMid-6)
	if buf[plX] < 200 || buf[plX+1] < 200 || buf[plX+2] < 200 {
		t.Fatalf("верх флага PL не белый: %d,%d,%d", buf[plX], buf[plX+1], buf[plX+2])
	}
	r.renderRow(buf, capMid+6)
	if buf[plX] < 180 || buf[plX+1] > 60 {
		t.Fatalf("низ флага PL не красный: %d,%d,%d", buf[plX], buf[plX+1], buf[plX+2])
	}
	// Япония: красный круг в центре.
	jpX := int(r.textX+(6+0.8)*r.advPx) * 4
	r.renderRow(buf, capMid)
	if buf[jpX] < 150 || buf[jpX+1] > 40 {
		t.Fatalf("центр флага JP не красный: %d,%d,%d", buf[jpX], buf[jpX+1], buf[jpX+2])
	}
}

func TestRenderVectorIcons(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("\x1b[38;2;92;224;125m🔲\x1b[0m \x1b[38;2;147;169;255m📟\x1b[0m \x1b[38;2;242;190;76m💾\x1b[0m\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRenderer(dark, rows, cols, 2, "0.5.5")
	if err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, r.w*4)
	baseline := int(r.baseline0 + 0.5)
	capMid := int(float64(baseline) - 0.35*bodyFontSize*r.scale)
	// Центр иконки CPU (залитый кристалл) должен быть зелёным.
	cpuX := int(r.textX+0.82*r.advPx) * 4
	r.renderRow(buf, capMid)
	if buf[cpuX+1] < 180 || buf[cpuX] > 120 {
		t.Fatalf("иконка CPU не нарисована зелёным: %d,%d,%d", buf[cpuX], buf[cpuX+1], buf[cpuX+2])
	}
}
