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

const maxGlyphCache = 4096

type glyphs struct {
	font     *sfnt.Font
	buf      sfnt.Buffer
	face     font.Face
	ascent   fixed.Int26_6
	spaceAdv fixed.Int26_6
	ascii    [128]glyph
	hasASCII [128]bool
	notdef   glyph
	hasND    bool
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
	g := &glyphs{font: f, face: face, cache: make(map[rune]glyph, 256)}
	g.ascent = face.Metrics().Ascent
	g.spaceAdv = g.glyph('M').adv
	return g, nil
}

func (g *glyphs) rasterize(r rune) glyph {
	dr, mask, maskp, adv, _ := g.face.Glyph(fixed.Point26_6{}, r)
	gl := glyph{adv: adv}
	if !dr.Empty() {
		// Face.Glyph переиспользует внутренний буфер, поэтому копируем маску.
		a := image.NewAlpha(image.Rect(0, 0, dr.Dx(), dr.Dy()))
		draw.Draw(a, a.Bounds(), mask, maskp, draw.Src)
		gl.mask = a
		gl.offX = dr.Min.X
		gl.offY = dr.Min.Y
	}
	return gl
}

func (g *glyphs) glyph(r rune) glyph {
	if r >= 0 && r < 128 {
		if g.hasASCII[r] {
			return g.ascii[r]
		}
		idx, err := g.font.GlyphIndex(&g.buf, r)
		var gl glyph
		if err != nil || idx == 0 {
			gl = g.missing()
		} else {
			gl = g.rasterize(r)
		}
		g.ascii[r] = gl
		g.hasASCII[r] = true
		return gl
	}
	if gl, ok := g.cache[r]; ok {
		return gl
	}
	idx, err := g.font.GlyphIndex(&g.buf, r)
	if err != nil || idx == 0 {
		// Неизвестные руны делят один .notdef без повторной растеризации и с лимитом кэша.
		gl := g.missing()
		if len(g.cache) < maxGlyphCache {
			g.cache[r] = gl
		}
		return gl
	}
	gl := g.rasterize(r)
	g.cache[r] = gl
	return gl
}

func (g *glyphs) missing() glyph {
	if !g.hasND {
		gl := g.rasterize(0)
		gl.adv = g.spaceAdv
		g.notdef = gl
		g.hasND = true
	}
	return g.notdef
}
