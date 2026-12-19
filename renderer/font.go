package main

import (
	_ "embed"
	"errors"
	"image"
	"image/draw"

	"golang.org/x/image/font"
	"golang.org/x/image/font/opentype"
	"golang.org/x/image/font/sfnt"
	"golang.org/x/image/math/fixed"
)

// JetBrains Mono 2.304, SIL Open Font License. Шрифт лежит в бинарнике,
// поэтому на сервере не нужны системные шрифты и отдельные файлы.
//
//go:embed fonts/JetBrainsMono-Regular.ttf
var fontTTF []byte

var parsedFont *sfnt.Font

func loadFont() (*sfnt.Font, error) {
	if parsedFont == nil {
		f, err := sfnt.Parse(fontTTF)
		if err != nil {
			return nil, errors.New("встроенный шрифт не читается: " + err.Error())
		}
		parsedFont = f
	}
	return parsedFont, nil
}

// glyph — растровая маска одного символа и её положение относительно курсора.
type glyph struct {
	mask *image.Alpha
	offX int
	offY int
	adv  fixed.Int26_6
}

type glyphs struct {
	face     font.Face
	ascent   fixed.Int26_6
	spaceAdv fixed.Int26_6
	cache    map[rune]glyph
}

func newGlyphs(size float64) (*glyphs, error) {
	f, err := loadFont()
	if err != nil {
		return nil, err
	}
	face, err := opentype.NewFace(f, &opentype.FaceOptions{
		Size: size, DPI: 72, Hinting: font.HintingFull,
	})
	if err != nil {
		return nil, err
	}
	g := &glyphs{face: face, cache: make(map[rune]glyph, 256)}
	g.ascent = face.Metrics().Ascent
	g.spaceAdv = g.glyph('M').adv
	return g, nil
}

func (g *glyphs) glyph(r rune) glyph {
	if gl, ok := g.cache[r]; ok {
		return gl
	}
	dr, mask, maskp, adv, ok := g.face.Glyph(fixed.Point26_6{}, r)
	gl := glyph{adv: adv}
	if !ok {
		gl.adv = g.spaceAdv
	}
	if !dr.Empty() {
		// Face.Glyph переиспользует внутренний буфер, поэтому копируем маску.
		a := image.NewAlpha(image.Rect(0, 0, dr.Dx(), dr.Dy()))
		draw.Draw(a, a.Bounds(), mask, maskp, draw.Src)
		gl.mask = a
		gl.offX = dr.Min.X
		gl.offY = dr.Min.Y
	}
	g.cache[r] = gl
	return gl
}

func (g *glyphs) advance() fixed.Int26_6 {
	return g.spaceAdv
}
