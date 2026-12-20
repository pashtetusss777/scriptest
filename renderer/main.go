package main

import (
	"flag"
	"fmt"
	"image/png"
	"os"
)

func main() {
	output := flag.String("output", "", "куда сохранить PNG")
	themeName := flag.String("theme", "dark", "оформление: dark или light")
	version := flag.String("version", "", "версия scriptest для подписи")
	scale := flag.Int("scale", 2, "масштаб отрисовки")
	flag.Parse()

	if err := run(*output, *themeName, *version, *scale); err != nil {
		fmt.Fprintf(os.Stderr, "scriptest-render: %v\n", err)
		os.Exit(1)
	}
}

func run(output, themeName, version string, scale int) error {
	if output == "" {
		return fmt.Errorf("не указан --output")
	}
	t, ok := themes[themeName]
	if !ok {
		return fmt.Errorf("неизвестная тема %q", themeName)
	}
	rows, cols, err := layout(os.Stdin, t, version)
	if err != nil {
		return err
	}
	r, err := newRenderer(t, rows, cols, scale, version)
	if err != nil {
		return err
	}
	f, err := os.Create(output)
	if err != nil {
		return err
	}
	if err := png.Encode(f, newImage(r)); err != nil {
		f.Close()
		os.Remove(output)
		return err
	}
	if err := f.Close(); err != nil {
		os.Remove(output)
		return err
	}
	return nil
}
