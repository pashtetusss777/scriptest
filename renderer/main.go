package main

import (
	"flag"
	"fmt"
	"image"
	"image/png"
	"os"
)

func main() {
	output := flag.String("output", "", "куда сохранить PNG")
	themeName := flag.String("theme", "dark", "оформление: dark или light")
	version := flag.String("version", "", "версия scriptest для подписи")
	scale := flag.Int("scale", 2, "масштаб отрисовки")
	summaryMode := flag.Bool("summary", false, "графическая карточка сводки")
	flag.Parse()

	if err := run(*output, *themeName, *version, *scale, *summaryMode); err != nil {
		fmt.Fprintf(os.Stderr, "scriptest-render: %v\n", err)
		os.Exit(1)
	}
}

func run(output, themeName, version string, scale int, summaryMode bool) error {
	if output == "" {
		return fmt.Errorf("не указан --output")
	}
	t, ok := themes[themeName]
	if !ok {
		return fmt.Errorf("неизвестная тема %q", themeName)
	}
	var img image.Image
	if summaryMode {
		var err error
		img, err = renderSummary(os.Stdin, t, version, scale)
		if err != nil {
			return err
		}
	} else {
		rows, cols, err := layout(os.Stdin, t, version)
		if err != nil {
			return err
		}
		r, err := newRenderer(t, rows, cols, scale, version)
		if err != nil {
			return err
		}
		img = newImage(r)
	}
	f, err := os.Create(output)
	if err != nil {
		return err
	}
	if err := png.Encode(f, img); err != nil {
		f.Close()
		os.Remove(output)
		return err
	}
	return f.Close()
}
