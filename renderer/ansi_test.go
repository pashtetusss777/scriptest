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
	rows, cols, err := layout(strings.NewReader("\x1b[2K\x1b[1Aab\x1b]0;title\x07c\n"), dark, "")
	if err != nil {
		t.Fatal(err)
	}
	if cols != 3 || string([]rune{rows[0][0].char, rows[0][1].char, rows[0][2].char}) != "abc" {
		t.Fatalf("управляющие последовательности остались в тексте: cols=%d", cols)
	}
}

func TestLayoutEmpty(t *testing.T) {
	if _, _, err := layout(strings.NewReader("\n\n"), themes["dark"], ""); err == nil {
		t.Fatal("пустой лог принят")
	}
}
