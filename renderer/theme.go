package main

import "image/color"

// theme — палитра окна и ANSI-цвета для одного оформления.
type theme struct {
	canvas      color.RGBA
	window      color.RGBA
	border      color.RGBA
	text        color.RGBA
	accent      color.RGBA
	footer      color.RGBA
	shadow      color.RGBA
	shadowAlpha float64
	palette     [16]color.RGBA
}

var themes = map[string]theme{
	"dark": {
		canvas:      rgb(0x0d1016),
		window:      rgb(0x17191f),
		border:      rgb(0x383c46),
		text:        rgb(0xd6dae2),
		accent:      rgb(0x93a9ff),
		footer:      rgb(0x99a6ba),
		shadow:      rgb(0x000000),
		shadowAlpha: 0.62,
		palette: [16]color.RGBA{
			rgb(0x26292f), rgb(0xf05b6a), rgb(0x52c12b), rgb(0xe6bf29),
			rgb(0x5b9dff), rgb(0xc678dd), rgb(0x46c7d4), rgb(0xd7dae0),
			rgb(0x6b7280), rgb(0xff7a85), rgb(0x7ee787), rgb(0xf2cc60),
			rgb(0x82aaff), rgb(0xd2a8ff), rgb(0x7dd3fc), rgb(0xffffff),
		},
	},
	"light": {
		canvas:      rgb(0xf2f4f8),
		window:      rgb(0xfafafa),
		border:      rgb(0xd4d4d4),
		text:        rgb(0x1f2328),
		accent:      rgb(0x4956b1),
		footer:      rgb(0x4f5c72),
		shadow:      rgb(0x1b2333),
		shadowAlpha: 0.18,
		palette: [16]color.RGBA{
			rgb(0x24292f), rgb(0xcf222e), rgb(0x1a7f37), rgb(0x9a6700),
			rgb(0x0969da), rgb(0x8250df), rgb(0x1b7c83), rgb(0x6e7781),
			rgb(0x57606a), rgb(0xa40e26), rgb(0x116329), rgb(0x7d4e00),
			rgb(0x0550ae), rgb(0x6639ba), rgb(0x0f6f74), rgb(0x24292f),
		},
	},
}
