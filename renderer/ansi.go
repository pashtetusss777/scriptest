package main

import (
	"bufio"
	"errors"
	"image/color"
	"io"
	"strconv"
	"strings"
	"unicode/utf8"
)

const (
	columns      = 120
	tableColumns = 192
	maxRows      = 1500
	maxInput     = 8 << 20
)

func rgb(hex int) color.RGBA {
	return color.RGBA{uint8(hex >> 16), uint8(hex >> 8), uint8(hex), 255}
}

type style struct {
	fg, bg                                color.RGBA
	bold, dim, underline, reverse, strike bool
}

type cell struct {
	char rune
	flag uint8
	style
}

// indexed раскрывает 256-палитру: 16 базовых, куб 6x6x6 и 24 оттенка серого.
func indexed(n int, palette [16]color.RGBA) color.RGBA {
	if n < 16 {
		return palette[n]
	}
	if n >= 232 {
		return rgb((8 + (n-232)*10) * 0x010101)
	}
	level := [...]uint8{0, 95, 135, 175, 215, 255}
	n -= 16
	return color.RGBA{level[n/36], level[n/6%6], level[n%6], 255}
}

func (s *style) sgr(params string, t theme) {
	var values [32]int
	n := 0
	for rest := params; n < len(values); {
		field := rest
		more := false
		if idx := strings.IndexByte(rest, ';'); idx >= 0 {
			field = rest[:idx]
			rest = rest[idx+1:]
			more = true
		}
		if field == "" {
			values[n] = 0
		} else {
			v, err := strconv.Atoi(field)
			if err != nil || v < 0 || v > 255 {
				break
			}
			values[n] = v
		}
		n++
		if !more {
			break
		}
	}
	for i := 0; i < n; i++ {
		v := values[i]
		switch {
		case v == 0:
			*s = style{fg: t.text}
		case v == 1:
			s.bold = true
		case v == 2:
			s.dim = true
		case v == 22:
			s.bold, s.dim = false, false
		case v == 4 || v == 24:
			s.underline = v == 4
		case v == 7 || v == 27:
			s.reverse = v == 7
		case v == 9 || v == 29:
			s.strike = v == 9
		case v == 39:
			s.fg = t.text
		case v == 49:
			s.bg = color.RGBA{}
		case v >= 30 && v <= 37:
			s.fg = t.palette[v-30]
		case v >= 90 && v <= 97:
			s.fg = t.palette[v-90+8]
		case v >= 40 && v <= 47:
			s.bg = t.palette[v-40]
		case v >= 100 && v <= 107:
			s.bg = t.palette[v-100+8]
		case v == 38 || v == 48:
			var c color.RGBA
			switch {
			case i+2 < n && values[i+1] == 5:
				c = indexed(values[i+2], t.palette)
				i += 2
			case i+4 < n && values[i+1] == 2:
				c = color.RGBA{uint8(values[i+2]), uint8(values[i+3]), uint8(values[i+4]), 255}
				i += 4
			default:
				return
			}
			if v == 38 {
				s.fg = c
			} else {
				s.bg = c
			}
		}
	}
}

func isZeroWidth(ch rune) bool {
	return (ch >= 0x80 && ch <= 0x9f) ||
		ch == 0xfe0e || ch == 0xfe0f || ch == 0xfeff ||
		(ch >= 0x200b && ch <= 0x200d)
}

// layout разбирает лог в строки ячеек, переносит длинные строки по видимым
// символам и сохраняет активный цвет на переносе.
func layout(r io.Reader, t theme, version string) ([][]cell, int, error) {
	input := &io.LimitedReader{R: r, N: maxInput + 1}
	scanner := bufio.NewScanner(input)
	scanner.Buffer(make([]byte, 0, 64<<10), maxInput+1)
	var rows [][]cell
	width := 0
	s := style{fg: t.text}
	for first := true; scanner.Scan(); first = false {
		line := strings.TrimSuffix(scanner.Text(), "\r")
		if first {
			line = strings.TrimPrefix(line, "\ufeff")
			if version != "" && line == "scriptest v"+version {
				continue
			}
		}
		rows = append(rows, nil)
		limit := columns
		start := true
		for len(line) > 0 {
			if line[0] == 0x1b {
				line = skipEscape(line, &s, t)
				continue
			}
			ch, size := utf8.DecodeRuneInString(line)
			line = line[size:]
			flag := lookupIcon(ch)
			if flag == flagNone {
				if ch == 0x2601 {
					flag = flagCF
				} else if ch >= 0x1f1e6 && ch <= 0x1f1ff && len(line) > 0 {
					nextCh, nextSz := utf8.DecodeRuneInString(line)
					if fc := lookupFlag(ch, nextCh); fc != flagNone {
						line = line[nextSz:]
						flag = fc
					}
				}
			}
			if flag != flagNone {
				start = false
				if len(rows[len(rows)-1])+2 > limit {
					rows = append(rows, nil)
				}
				if len(rows) > maxRows {
					return nil, 0, errors.New("лог слишком длинный для одного PNG")
				}
				row := &rows[len(rows)-1]
				*row = append(*row, cell{char: ' ', flag: flag, style: s}, cell{char: ' ', flag: flagSpacer, style: s})
				if len(*row) > width {
					width = len(*row)
				}
				continue
			}
			repeat := 1
			if ch == '\t' {
				ch, repeat = ' ', 4-len(rows[len(rows)-1])%4
			} else if ch < ' ' || ch == 0x7f || isZeroWidth(ch) {
				continue
			}
			// Широкие таблицы (GeoCheck и др.): правая рамка должна остаться в той же строке.
			if start && ch != ' ' {
				start = false
				if strings.ContainsRune("╭╰┌└├│╔╚╠║┏┗┣┃", ch) {
					limit = tableColumns
				}
			}
			for range repeat {
				if len(rows[len(rows)-1]) == limit {
					rows = append(rows, nil)
				}
				if len(rows) > maxRows {
					return nil, 0, errors.New("лог слишком длинный для одного PNG")
				}
				row := &rows[len(rows)-1]
				*row = append(*row, cell{char: ch, style: s})
				if len(*row) > width {
					width = len(*row)
				}
			}
		}
		if len(rows) > maxRows {
			return nil, 0, errors.New("лог слишком длинный для одного PNG")
		}
	}
	if input.N == 0 {
		return nil, 0, errors.New("лог больше 8 МиБ")
	}
	if err := scanner.Err(); err != nil {
		return nil, 0, err
	}
	if width == 0 {
		return nil, 0, errors.New("пустой лог")
	}
	return rows, width, nil
}

// skipEscape убирает управляющую последовательность и применяет SGR-цвета.
func skipEscape(line string, s *style, t theme) string {
	if len(line) < 2 {
		return line[1:]
	}
	switch line[1] {
	case '[':
		j := 2
		for j < len(line) && (line[j] < 0x40 || line[j] > 0x7e) {
			j++
		}
		if j == len(line) {
			return ""
		}
		if line[j] == 'm' {
			s.sgr(line[2:j], t)
		}
		return line[j+1:]
	case ']', 'P', 'X', '^', '_':
		// OSC / DCS / SOS / PM / APC: до BEL (для OSC) или ST (ESC \).
		for j := 2; j < len(line); j++ {
			if line[1] == ']' && line[j] == 0x07 {
				return line[j+1:]
			}
			if line[j] == 0x1b && j+1 < len(line) && line[j+1] == '\\' {
				return line[j+2:]
			}
		}
		return ""
	}
	// Последовательности nF (например ESC ( B из tput sgr0): промежуточные 0x20..0x2F + финальный 0x30..0x7E.
	if line[1] >= 0x20 && line[1] <= 0x2f {
		j := 2
		for j < len(line) && line[j] >= 0x20 && line[j] <= 0x2f {
			j++
		}
		if j < len(line) && line[j] >= 0x30 && line[j] <= 0x7e {
			return line[j+1:]
		}
		return line[j:]
	}
	if line[1] >= 0x30 && line[1] <= 0x7e {
		return line[2:]
	}
	return line[1:]
}
