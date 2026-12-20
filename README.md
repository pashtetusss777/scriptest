<div align="center">

<img src="docs/banner.svg" alt="scriptest — not just another server multi-script" width="760" />

<br />

[![CI](https://github.com/pashtetusss777/scriptest/actions/workflows/smoke.yml/badge.svg)](https://github.com/pashtetusss777/scriptest/actions/workflows/smoke.yml)

*лень каждый раз гуглить 10 разных команд чтобы чекнуть vps, так что склеил всё в один bash-файл.*

</div>

---

### запуск

кидаешь одну строчку на сервер и всё:

```bash
bash <(curl -sL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh)
```

откроется менюшка. вводишь номера тестов через запятую (например `1,10,12`) или жмёшь готовый пресет:

- `a` — все основные тесты (`2–9, 13`, без быстрых)
- `f` — быстрый чек (`sysbench`, `steal`, `ram`, `net-quality`, ~30 сек)
- `t` — набор для telegram (`1, 2, 3, 6, 7, 10, 13`)
- `0` — вкл/выкл скриншоты и zip (если выкл — логи остаются на экране, никуда не сбрасывает пока сам не нажмёшь `enter` или `ctrl+c`)
- `c` — тема скриншотов: чёрная / белая
- `p` — анонимность (прячет ip-адреса из баннера, логов и скриншотов)
- `u` — включить bbr + cake навсегда или вырубить ipv6 до ребута

если меню лень открывать, можно сразу с флагами:

```bash
curl -fsSL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh -o scriptest.sh
bash scriptest.sh --quick --hide-ip
```

---

### что получается на выходе

скрипт сам прогоняет выбранные тесты, чистит весь терминальный мусор/спиннеры, рисует png собственным бинарником `scriptest-render` (jetbrains mono уже внутри, системные шрифты не нужны) и пакует всё в `report.zip`. первым файлом идёт `summary.png` с общим баллом.

![summary](docs/summary.png)

| `sysinfo` | `ipcheck` |
|---|---|
| ![sysinfo](docs/sysinfo.png) | ![ipcheck](docs/ipcheck.png) |

| `ipregion` | `net-quality` |
|---|---|
| ![ipregion](docs/ipregion.png) | ![net-quality](docs/net-quality.png) |

---

<details>
<summary><b>что за тесты внутри (13 шт)</b></summary>

| # | id | что делает |
|---:|---|---|
| 1 | `sysbench` | однопоток cpu, событий/с |
| 2 | `ipcheck` | [ip.check.place](https://ip.check.place) — блокировки ip зарубежными сервисами (отдельно ipv4 и ipv6, без рекламы) |
| 3 | `ipregion` | какой регион сайты видят по ip |
| 4 | `dpi` | блокировки по dpi (для рф-серверов) |
| 5 | `insta` | чек аудио в instagram |
| 6 | `speed-ru` | скорость к рф-провайдерам (`bench.tlab.pw`) |
| 7 | `speed-world` | скорость к зарубежным (`bench.sh`, фоллбек `speed.tlab.pw`) |
| 8 | `yabs` | диск 4k, сеть iperf3, geekbench ([yabs.sh](https://yabs.sh)) |
| 9 | `geocheck` | [geocheck.ing](https://geocheck.ing) — геолокация ip, длинный вывод режется на 2–3 png |
| 10 | `steal` | 5 сек по `/proc/stat` — среднее, пик и спарклайн cpu steal |
| 11 | `ram` | чтение/запись памяти через sysbench (1 поток, блок 32 миб) |
| 12 | `net-quality` | 14 узлов (eu/ru/us/asia) с флагами: пинг, разброс, джиттер, потери, 4-поточный down/up и буферблоат |
| 13 | `rkn` | [censorcheck.tlab.pw](https://censorcheck.tlab.pw) — проверки ркн и тспу |

</details>

<details>
<summary><b>флаги командной строки</b></summary>

| флаг | зачем |
|---|---|
| `-a`, `--all` | все основные тесты (в терминале спросит про bbr) |
| `-f`, `--quick` | быстрый набор (`sysbench,steal,ram,net-quality`) |
| `--telegram` | telegram-набор (`sysbench,ipcheck,ipregion,speed-ru,speed-world,steal,rkn`) |
| `-o`, `--only <ids>` | только указанные тесты, напр. `--only sysbench,net-quality` |
| `-s`, `--skip <ids>` | пропустить тесты, напр. `--skip yabs,geocheck` |
| `-l`, `--list` | вывести список id тестов |
| `-t`, `--theme dark\|light` | чёрная (дефолт) или белая тема png |
| `--hide-ip`, `--anon` | скрыть ip-адреса в выводе, логах и скриншотах |
| `--no-png` | только `.txt` и `summary.md`, без png и zip |
| `--no-zip` | оставить папку с png без архива |
| `--workdir <dir>` | своя пустая папка под отчёт |
| `--strict` | вернуть код `1`, если хоть один тест упал, пропущен или `PARTIAL` |
| `--banner` / `-h` / `-v` | баннер / справка / версия |

</details>

<details>
<summary><b>как считается оценка (если интересно)</b></summary>

шкала `A+ = 6, A = 5, B = 4, C = 3, D = 2, F = 1`, итог — округлённое среднее по доступным категориям (для `A+` нужны все `A+`).

| метрика | A+ | A | B | C | D |
|---|---:|---:|---:|---:|---:|
| sysbench, событий/с | 5000 | 3500 | 2000 | 1000 | 500 |
| geekbench 4 / 5 / 6 (single) | 7000 / 2200 / 3000 | 5500 / 1600 / 2200 | 4000 / 1100 / 1500 | 2500 / 700 / 1000 | 1200 / 350 / 500 |
| средний cpu steal, до | 0,5% | 1% | 3% | 5% | 10% |
| диск 4k, iops | 100k | 50k | 20k | 10k | 3k |
| сеть, мбит/с | 2000 | 900 | 500 | 200 | 50 |
| джиттер, мс до | 1 | 3 | 8 | 15 | 30 |
| потери, до | 0% | 0% | 0% | 10% | 20% |
| ip ok, % | 100% | 95% | 85% | 70% | 50% |
| dnsbl, до | 0 | 0 | 1 | 3 | 5 |

</details>

<details>
<summary><b>мелочи, ос и сборка</b></summary>

- **ос:** ubuntu, debian, almalinux, rocky, centos, fedora, rhel, arch, opensuse, alpine (`x86_64` и `arm64`). зависимости ставятся сами, для пакетов и bbr нужен `root`/`sudo`.
- **arch:** `sysbench` живёт в aur, поэтому `sysbench` и `ram` там пропускаются.
- **ipv6:** отключается только до перезагрузки (специально, чтобы случайно не отпилить себе доступ навсегда), из ipv6 ssh-сессии отключить не даст.
- **рендерер:** качается один статический бинарник из релизов, проверяется sha256. лимит картинки: до 8 миб и 1500 строк (120 кол. текст / 192 таблицы).
- **локальная проверка:**
  ```bash
  bash -n scriptest.sh
  bash tests/smoke.sh
  cd renderer && go test ./...
  ```
  ci гоняет тесты рендерера на ubuntu `x86_64` и дымовые тесты на `x86_64` и `arm64`.

</details>

---

<div align="center">

<sub>mit · встроенный шрифт jetbrains mono по sil ofl 1.1 (<a href="renderer/fonts/OFL.txt">OFL.txt</a>)</sub>

</div>
