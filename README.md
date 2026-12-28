<div align="center">

<img src="docs/banner.svg" alt="scriptest - not just another multi-script" width="760" />

<br />

[![CI](https://github.com/pashtetusss777/scriptest/actions/workflows/smoke.yml/badge.svg)](https://github.com/pashtetusss777/scriptest/actions/workflows/smoke.yml)

**English** | [Русский](#русский)

</div>

---

## Overview

`scriptest` is a single-file Bash benchmark and audit script for Linux VPS, VDS, and dedicated servers. Run one command, pick the checks you need from the interactive menu (or pass CLI flags), and get clean terminal output plus ready-to-share PNG screenshots packed into a ZIP archive.

## Quick Start

Run directly over SSH:

```bash
bash <(curl -sL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh)
```

In the menu, enter test numbers separated by commas (e.g. `1,10,12`) or choose a preset:

| Key | Flag | Description |
|---|---|---|
| `a` | `--all` | Core benchmark suite (tests 2-9 and 13, excluding quick tests) |
| `f` | `--quick` | Fast check: `sysbench`, `steal`, `ram`, `net-quality` (~30 sec) |
| `t` | `--telegram` | Telegram suite: `1, 2, 3, 6, 7, 10, 13, 14` |
| `0` | `--no-png` | Toggle PNG screenshots and ZIP archive on/off |
| `c` | `--theme` | Switch screenshot theme between dark and light |
| `p` | `--hide-ip` | Anonymity mode - masks public IPv4/IPv6 addresses in output, logs, and PNGs |
| `u` | - | Utilities: persistent BBR + Cake toggle, temporary IPv6 disable |

In a terminal, `scriptest` offers to enable BBR + Cake once before the first run if BBR is inactive. Press `Enter` to keep your current settings. Without a terminal, the prompt is skipped.

Non-interactive & JSON automation examples:

```bash
curl -fsSL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh -o scriptest.sh

# Pure JSON to stdout (logs go to stderr, no prompts, no PNG/ZIP, no leftover temp dir)
bash scriptest.sh --quick --json --hide-ip | jq '.verdict.overall, .metrics.net'

# Non-interactive run with PNG/ZIP report + JSON file
bash scriptest.sh --quick --non-interactive --json-out report.json
```

## Output & Screenshots

Live test output streams directly to your terminal with a running timer. When screenshots are enabled, `scriptest` cleans ANSI clutter, renders crisp PNG cards (with `summary.png` first), and packs them into `report.zip`. When screenshots are disabled (`0` or `--no-png`), results stay on screen until you press `Enter` to return to the menu or `Ctrl+C` to exit.

![Server Summary](docs/summary.png)

| System Specs | IP Quality |
|---|---|
| ![System Info](docs/sysinfo.png) | ![IP Check Place](docs/ipcheck.png) |

| IP Region | Network Quality |
|---|---|
| ![IP Region](docs/ipregion.png) | ![Network Quality](docs/net-quality.png) |

<details>
<summary><b>Included Tests (14)</b></summary>

| # | ID | Description |
|---:|---|---|
| 1 | `sysbench` | Single-thread CPU benchmark (events/sec) |
| 2 | `ipcheck` | [IP.Check.Place](https://ip.check.place) - IP reputation and service blocks (separate IPv4/IPv6 reports, no sponsor spam) |
| 3 | `ipregion` | Detected IP country/region across web services |
| 4 | `dpi` | DPI filtering check (for RU servers) |
| 5 | `insta` | Instagram audio availability check |
| 6 | `speed-ru` | Speed test to Russian providers (`bench.tlab.pw`) |
| 7 | `speed-world` | Speed test to international providers (`bench.sh`, fallback `speed.tlab.pw`) |
| 8 | `yabs` | Disk 4K IOPS, iperf3 network, Geekbench ([YABS](https://yabs.sh)) |
| 9 | `geocheck` | [GeoCheck](https://geocheck.ing) IP geolocation (long reports split cleanly into 2-3 PNGs) |
| 10 | `steal` | 5-second `/proc/stat` CPU steal profile (average, peak, sparkline, busy/iowait/idle) |
| 11 | `ram` | Sequential RAM read/write via `sysbench` (1 thread, 32 MiB blocks) |
| 12 | `net-quality` | 14 global mirrors with country flags: RTT, jitter, packet loss, 4-stream HTTPS down/up, bufferbloat |
| 13 | `rkn` | [CensorCheck TLAB](https://censorcheck.tlab.pw) - RKN/TSPU blocking check |
| 14 | `disk` | Built-in `fio` test: sequential read/write (1 MiB) and mixed random 4K IOPS (50/50, QD32). Uses a temporary 256 MiB file on the report filesystem and requires 512 MiB free. |

</details>

<details>
<summary><b>CLI Flags</b></summary>

| Flag | Description |
|---|---|
| `-a`, `--all` | Run all core tests |
| `-f`, `--quick` | Run `sysbench,steal,ram,net-quality` |
| `--telegram` | Run `sysbench,ipcheck,ipregion,speed-ru,speed-world,steal,rkn,disk`. Use `--skip disk` to skip the disk test. |
| `-o`, `--only <ids>` | Run only listed test IDs (comma-separated) |
| `-s`, `--skip <ids>` | Skip listed test IDs |
| `-l`, `--list` | Print all test IDs and exit |
| `-t`, `--theme dark\|light` | Screenshot theme (`dark` by default) |
| `--hide-ip`, `--anon` | Mask public IPv4/IPv6 addresses in banner, logs, and PNGs |
| `--non-interactive`, `--batch` | Never open the menu, clear screen, or prompt for BBR / sudo passwords |
| `--json` | Emit pure JSON report to `stdout` (progress goes to `stderr`, implies `--non-interactive --no-png --no-zip`) |
| `--json-out <file>` | Write the JSON report to `<file>` (pass `-` for `stdout`, same as `--json`) |
| `--no-png` | Save `.txt` logs and `summary.md` only (no PNG/ZIP) |
| `--no-zip` | Keep PNGs in the output directory without creating a ZIP |
| `--workdir <dir>` | Custom empty directory for report output |
| `--strict` | Exit with code `1` if any test fails, is skipped, or ends `PARTIAL` |
| `--banner`, `-h`, `-v` | Show banner / help / version |

</details>

<details>
<summary><b>Grading Scale</b></summary>

Grades map to `A+ = 6, A = 5, B = 4, C = 3, D = 2, F = 1`. The overall grade is the rounded average across measured categories (`A+` requires every measured category to score `A+`).

| Metric | A+ | A | B | C | D |
|---|---:|---:|---:|---:|---:|
| `sysbench` CPU (events/s) | 5000 | 3500 | 2000 | 1000 | 500 |
| Geekbench 4 / 5 / 6 (single) | 7000 / 2200 / 3000 | 5500 / 1600 / 2200 | 4000 / 1100 / 1500 | 2500 / 700 / 1000 | 1200 / 350 / 500 |
| Avg CPU Steal (max) | 0.5% | 1% | 3% | 5% | 10% |
| Disk 4K IOPS (min R/W) | 100k | 50k | 20k | 10k | 3k |
| Network speed (Mbps) | 2000 | 900 | 500 | 200 | 50 |
| Jitter (max ms) | 1 | 3 | 8 | 15 | 30 |
| Packet loss (max) | 0% | 0% | 0% | 10% | 20% |
| IP checks passed | 100% | 95% | 85% | 70% | 50% |
| DNSBL listings (max) | 0 | 0 | 1 | 3 | 5 |

</details>

<details>
<summary><b>Supported OS, Limits & Development</b></summary>

- **OS & Arch:** Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, Fedora, RHEL, Arch, openSUSE, Alpine (`x86_64` and `arm64`). Package installation and BBR/IPv6 utilities require `root` or `sudo`.
- **Arch Linux:** `sysbench` is AUR-only, so `sysbench` and `ram` tests are skipped automatically.
- **IPv6 utility:** Disabling IPv6 lasts only until reboot and refuses to run inside an IPv6 SSH session.
- **PNG Limits:** Up to 8 MiB input and 1500 wrapped rows (120 cols text / 192 cols wide tables).
- **Local tests:**
  ```bash
  bash -n scriptest.sh
  bash tests/smoke.sh
  cd renderer && go test ./...
  ```
  CI runs renderer unit tests on Ubuntu `x86_64` and smoke tests on both `x86_64` and `arm64`.

</details>

---

## Русский

### Описание

`scriptest` - однофайловый Bash-скрипт для комплексной проверки Linux-серверов (VPS, VDS, Dedicated). Запускается одной командой, сам ставит недостающие пакеты, выводит чистые логи в терминал и собирает аккуратные PNG-скриншоты в `report.zip`.

### Быстрый старт

```bash
bash <(curl -sL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh)
```

В меню укажите номера тестов через запятую (например `1,10,12`) или выберите пункт:

| Клавиша | Флаг | Описание |
|---|---|---|
| `a` | `--all` | Все основные тесты (2-9 и 13, без быстрых) |
| `f` | `--quick` | Быстрый прогон: `sysbench`, `steal`, `ram`, `net-quality` (~30 сек) |
| `t` | `--telegram` | Набор для Telegram: `1, 2, 3, 6, 7, 10, 13, 14` |
| `0` | `--no-png` | Включить или выключить скриншоты и ZIP |
| `c` | `--theme` | Переключить тему скриншотов (чёрная / белая) |
| `p` | `--hide-ip` | Анонимность - скрывает публичные IPv4/IPv6 в выводе, логах и PNG |
| `u` | - | Утилиты: BBR + Cake (навсегда) и отключение IPv6 (до перезагрузки) |

В терминале перед первым прогоном скрипт один раз предложит включить BBR + Cake, если BBR ещё не активен. Нажмите `Enter`, чтобы оставить текущие настройки. Без терминала вопрос пропускается.

Тест №14 (`--only disk`) через `fio` измеряет последовательное чтение и запись блоками по 1 МиБ и случайные операции по 4 КиБ (50% чтения, 50% записи, глубина очереди 32). Он создаёт временный файл на 256 МиБ в папке отчёта, проверяет наличие 512 МиБ свободного места и сохраняет результаты в `disk.png` и сводке. Для выбора диска укажите `--workdir` на нужной файловой системе. Пропустить проверку в Telegram-наборе можно через `--skip disk`. В наборе `a` диск по-прежнему проверяет YABS.

Примеры запуска для автоматизации и JSON-вывода:

```bash
curl -fsSL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh -o scriptest.sh

# Чистый JSON в stdout (логи в stderr, без вопросов, PNG/ZIP и временных папок)
bash scriptest.sh --quick --json --hide-ip | jq '.verdict.overall, .metrics.net'

# Неинтерактивный прогон со скриншотами и сохранением JSON в файл
bash scriptest.sh --quick --non-interactive --json-out report.json
```

### Результаты

- Со скриншотами скрипт собирает `summary.png` и отдельные PNG по каждому тесту в `report.zip`, затем показывает время выполнения и путь к архиву.
- Без скриншотов (`0` или `--no-png`) вывод остаётся на экране, а скрипт ждёт `Enter` для возврата в меню или `Ctrl+C` для выхода.
- Поддерживаются Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, Fedora, RHEL, Arch, openSUSE и Alpine (`x86_64`, `arm64`). В Arch тесты `sysbench` и `ram` пропускаются, так как `sysbench` доступен только в AUR.

---

<div align="center">

<sub>MIT License - Embedded JetBrains Mono font under SIL OFL 1.1 (<a href="renderer/fonts/OFL.txt">renderer/fonts/OFL.txt</a>)</sub>

</div>
