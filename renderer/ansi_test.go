package main

import (
	"image/color"
	"strings"
	"testing"
)

func TestLayoutColors(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("\x1b[32mOK\x1b[0m \x1b[38;2;1;2;3mX\x1b[48;5;196mY\x1b[41mZ\x1b[0m\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if cols != 6 || len(rows) != 1 {
		t.Fatalf("cols=%d rows=%d", cols, len(rows))
	}
	got := rows[0]
	if got[0].char != 'O' || got[0].fg != dark.palette[2] {
		t.Fatalf("зелёный не разобран: %+v", got[0])
	}
	if got[3].fg != (color.RGBA{1, 2, 3, 255}) {
		t.Fatalf("truecolor не разобран: %+v", got[3])
	}
	if got[4].bg != (color.RGBA{255, 0, 0, 255}) {
		t.Fatalf("фон 256-палитры не разобран: %+v", got[4])
	}
	if got[5].bg != dark.palette[1] {
		t.Fatalf("стандартный фон не взял палитру темы: %+v", got[5])
	}
}

func TestLayoutWrapsAndStripsVersion(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("scriptest v1.2.3\n"+strings.Repeat("a", 130)+"\n"), dark, "1.2.3")
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) != 2 || len(rows[0]) != 120 || len(rows[1]) != 10 || cols != 120 {
		t.Fatalf("перенос неверный: rows=%d %d %d cols=%d", len(rows), len(rows[0]), len(rows[1]), cols)
	}
	if rows[0][0].char != 'a' {
		t.Fatalf("строка версии не убрана: %q", rows[0][0].char)
	}
}

func TestGeoCheckTableDoesNotWrap(t *testing.T) {
	for _, width := range []int{126, tableColumns} {
		var b strings.Builder
		for _, pair := range [][2]string{{"╭", "╮"}, {"│", "│"}, {"├", "┤"}, {"╰", "╯"}} {
			b.WriteString("\033[90m" + pair[0] + "\033[0m" + strings.Repeat("─", width-2) + pair[1] + "\n")
		}
		rows, cols, err := layout(strings.NewReader(b.String()), themes["dark"], "")
		if err != nil || len(rows) != 4 || cols != width || rows[1][width-1].char != '│' {
			t.Fatalf("рамка разбита: %d строк, ширина %d, ошибка %v", len(rows), cols, err)
		}
		if _, err := newRenderer(themes["dark"], rows, cols, 4, "0.4.1"); err != nil {
			t.Fatal(err)
		}
	}
}

func TestLayoutKeepsColorAcrossWrap(t *testing.T) {
	dark := themes["dark"]
	rows, _, err := layout(strings.NewReader("\x1b[31m"+strings.Repeat("b", 121)+"\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if rows[1][0].fg != dark.palette[1] {
		t.Fatalf("цвет потерялся на переносе: %+v", rows[1][0])
	}
}

func TestLayoutDropsControlSequences(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("\x1b[2K\x1b[1Aab\x1b]0;title\x07\x1b(B\x1bPignored\x07still\x1b\\c\ufe0f\u0085\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if cols != 3 || string([]rune{rows[0][0].char, rows[0][1].char, rows[0][2].char}) != "abc" {
		t.Fatalf("управляющие последовательности остались в тексте: cols=%d", cols)
	}
	// Неполный nF/ESC не должен резать UTF-8 и глотать следующий ESC.
	rows, _, err = layout(strings.NewReader("\x1b(\x1b[31mR\x1b(П\x1b\x1b[32mG\x1bЯ\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	got := []rune{rows[0][0].char, rows[0][1].char, rows[0][2].char, rows[0][3].char}
	if string(got) != "RПGЯ" || rows[0][0].fg != dark.palette[1] || rows[0][2].fg != dark.palette[2] {
		t.Fatalf("неполный ESC повредил текст или цвет: %q %+v %+v", string(got), rows[0][0], rows[0][2])
	}
}

func TestLayoutSGRPartialAndLongParams(t *testing.T) {
	dark := themes["dark"]
	// Ведущий сброс 0 должен применяться и при неизвестном коде, и при >32 параметрах (32-й+ код отбрасывается).
	rows, _, err := layout(strings.NewReader("\x1b[31mR\x1b[0;999mN\x1b[31m\x1b["+strings.Repeat("0;", 100)+"32mG\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if rows[0][0].fg != dark.palette[1] || rows[0][1].fg != dark.text || rows[0][2].fg != dark.text {
		t.Fatalf("сброс SGR не сработал: %+v %+v %+v", rows[0][0], rows[0][1], rows[0][2])
	}
}

func TestLayoutRejectsOversizedSingleLine(t *testing.T) {
	_, _, err := layout(strings.NewReader(strings.Repeat("x", maxInput+10)), themes["dark"], "")
	if err == nil || !strings.Contains(err.Error(), "8 МиБ") {
		t.Fatalf("ожидалась ошибка лимита 8 МиБ, получено: %v", err)
	}
}

func TestLayoutFlags(t *testing.T) {
	dark := themes["dark"]
	rows, cols, err := layout(strings.NewReader("🇵🇱 ☁️ 🇯🇵\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) != 1 || cols != 8 {
		t.Fatalf("неверная ширина строки с флагами: rows=%d cols=%d", len(rows), cols)
	}
	if rows[0][0].flag != flagPL || rows[0][1].flag != flagSpacer ||
		rows[0][3].flag != flagCF || rows[0][4].flag != flagSpacer ||
		rows[0][6].flag != flagJP || rows[0][7].flag != flagSpacer {
		t.Fatalf("флаги разобраны неверно: %+v", rows[0])
	}
	// Флаг на границе строки переносится целиком (не рвётся на две строки).
	rows, _, err = layout(strings.NewReader(strings.Repeat("a", columns-1)+"🇩🇪\n"), dark, "")
	if err != nil || len(rows) != 2 || len(rows[0]) != columns-1 || rows[1][0].flag != flagDE || rows[1][1].flag != flagSpacer {
		t.Fatalf("перенос флага на границе сломан: err=%v rows=%d", err, len(rows))
	}
	// Векторные иконки sysinfo (включая вариант с variation selector U+FE0F).
	rows, cols, err = layout(strings.NewReader("🔲 📟 💾 🖥\ufe0f ⚙\ufe0f\n"), dark, "")
	if err != nil || cols != 14 || rows[0][0].flag != iconCPU || rows[0][3].flag != iconRAM ||
		rows[0][6].flag != iconDisk || rows[0][9].flag != iconHost || rows[0][12].flag != iconKernel {
		t.Fatalf("иконки sysinfo разобраны неверно: cols=%d err=%v", cols, err)
	}
}

func TestLayoutEmpty(t *testing.T) {
	if _, _, err := layout(strings.NewReader("\n\n"), themes["dark"], ""); err == nil {
		t.Fatal("пустой лог принят")
	}
}
