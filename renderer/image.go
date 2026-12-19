package main

import (
	"image"
	"image/color"
)

// pngImage отдаёт кодировщику PNG по одной строке и хранит только несколько
// последних, поэтому длинный лог не требует памяти на всё полотно.
type pngImage struct {
	r     *renderer
	cache map[int][]byte
	order []int
}

func newImage(r *renderer) *pngImage {
	return &pngImage{r: r, cache: make(map[int][]byte, 8)}
}

func (m *pngImage) ColorModel() color.Model { return color.RGBAModel }
func (m *pngImage) Bounds() image.Rectangle { return image.Rect(0, 0, m.r.w, m.r.h) }
func (m *pngImage) Opaque() bool            { return true }

func (m *pngImage) At(x, y int) color.Color {
	row := m.cache[y]
	if row == nil {
		row = m.r.row(y)
		if len(m.order) >= 8 {
			delete(m.cache, m.order[0])
			m.order = m.order[1:]
		}
		m.cache[y] = row
		m.order = append(m.order, y)
	}
	i := x * 4
	if i < 0 || i+3 >= len(row) {
		return color.RGBA{}
	}
	return color.RGBA{row[i], row[i+1], row[i+2], 255}
}
