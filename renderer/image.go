package main

import (
	"image"
	"image/color"
)

// pngImage отдаёт кодировщику PNG по одной строке в один переиспользуемый
// буфер, поэтому длинный лог не требует памяти на всё полотно и лишних аллокаций.
type pngImage struct {
	r     *renderer
	lastY int
	buf   []byte
}

func newImage(r *renderer) *pngImage {
	return &pngImage{r: r, lastY: -1, buf: make([]byte, r.w*4)}
}

func (m *pngImage) ColorModel() color.Model { return color.RGBAModel }
func (m *pngImage) Bounds() image.Rectangle { return image.Rect(0, 0, m.r.w, m.r.h) }
func (m *pngImage) Opaque() bool            { return true }

func (m *pngImage) At(x, y int) color.Color {
	if y != m.lastY {
		m.r.renderRow(m.buf, y)
		m.lastY = y
	}
	i := x * 4
	if i < 0 || i+3 >= len(m.buf) {
		return color.RGBA{}
	}
	return color.RGBA{m.buf[i], m.buf[i+1], m.buf[i+2], 255}
}
