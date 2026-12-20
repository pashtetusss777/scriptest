package main

import (
	"bytes"
	"image/png"
	"strings"
	"testing"
)

const sampleSummaryCard = `done=13/13
elapsed=00:12:34
hw=AMD EPYC 9654 · 2 vCPU · 4 GB RAM · 80G · Ubuntu 24.04 · BBR
date=2026-12-20 03:00 UTC
overall=4
avg=4.00
count=4
title=Хорошая оценка
subtitle=есть ограничения по IP
tip=ok	Хорошая однопоточная производительность
tip=ok	Диск 4K: минимум 82000 IOPS при чтении и записи
tip=ok	До 928 Мбит/с в обоих направлениях
tip=bad	Reddit: блокировка для этого IPv4
cat=CPU	4	sysbench 3205 событий/с · GB4 4499 / 13590	Steal: в среднем 0.13%, пик 0.50%
cat=Диск	5	4K чтение / запись: 82000 / 91000 IOPS	по данным YABS (fio)
cat=Сеть	4	↓ 943.0  ↑ 928.0 Мбит/с	Джиттер 4.13 мс · потери 0.0%
cat=IP	3	IPQuality: пройдено 6 из 7 проверок	DNSBL: 3 (максимум на один адрес)
ram=Чтение 10133 МиБ/с · запись 12000 МиБ/с
rkn=26	2	1	29
`

func TestRenderSummaryThemesAndContent(t *testing.T) {
	var darkBytes, lightBytes bytes.Buffer
	for _, name := range []string{"dark", "light"} {
		img, err := renderSummary(strings.NewReader(sampleSummaryCard), themes[name], "0.4.4", 2)
		if err != nil {
			t.Fatalf("%s: renderSummary: %v", name, err)
		}
		b := img.Bounds()
		if b.Dx() < 1600 || b.Dy() < 1000 {
			t.Fatalf("%s: неожиданный размер %v", name, b)
		}
		var out bytes.Buffer
		if err := png.Encode(&out, img); err != nil {
			t.Fatalf("%s: png.Encode: %v", name, err)
		}
		if name == "dark" {
			darkBytes = out
		} else {
			lightBytes = out
		}
	}
	if bytes.Equal(darkBytes.Bytes(), lightBytes.Bytes()) {
		t.Fatal("тёмная и светлая карточки сводки совпадают")
	}
}

func TestRenderSummaryMinimalAndEmpty(t *testing.T) {
	if _, err := renderSummary(strings.NewReader("\n\n"), themes["dark"], "0.4.4", 1); err == nil {
		t.Fatal("пустая сводка принята")
	}
	minimal := "done=0/1\nelapsed=00:00:01\noverall=0\navg=0.00\ncount=0\ntitle=Недостаточно данных для оценки\nissue=sysbench: FAILED\n"
	img, err := renderSummary(strings.NewReader(minimal), themes["dark"], "0.4.4", 1)
	if err != nil {
		t.Fatalf("минимальная сводка не отрисовалась: %v", err)
	}
	if img.Bounds().Dx() < 800 || img.Bounds().Dy() < 400 {
		t.Fatalf("слишком маленький PNG: %v", img.Bounds())
	}
}
