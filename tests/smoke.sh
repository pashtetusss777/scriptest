#!/usr/bin/env bash

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." || exit 1
source ./scriptest.sh

(
  for ONLY in '' __all__; do
    select_tests
    [[ "${SELECTED[*]}" == 'ipcheck ipregion dpi insta speed-ru speed-world yabs geocheck rkn' ]] || exit 1
    SKIP=geocheck select_tests
    [[ " ${SELECTED[*]} " != *' geocheck '* ]] || exit 1
  done
  ONLY=geocheck
  select_tests
  [[ "${SELECTED[*]}" == geocheck ]]
) || die "GeoCheck должен входить в полный прогон и поддерживать --only и --skip."
(
  choose_tests <<< '1,1' >/dev/null
  [[ "${SELECTED[*]}" == sysbench ]]
) || die "Повторный выбор в меню дублирует отчёт."
(
  choose_tests <<< '08,09' >/dev/null
  [[ "${SELECTED[*]}" == 'yabs geocheck' ]]
) || die "Ведущий ноль (08/09) в меню ломает выбор."
(
  SKIP=geocheck
  choose_tests <<< '1,9,10,11,12' >/dev/null
  [[ "${SELECTED[*]}" == 'sysbench steal ram net-quality' ]] || exit 1
  SKIP=ram
  choose_tests <<< f >/dev/null
  [[ "${SELECTED[*]}" == 'sysbench steal net-quality' && -z "$ONLY" ]] || exit 1
  parse_flags --quick --strict
  choose_tests
  [[ "${SELECTED[*]}" == 'sysbench steal net-quality' && "$STRICT" == 1 ]]
) || die "Ошибка выбора быстрого режима или --skip."
(
  choose_tests <<< t >/dev/null
  [[ "${SELECTED[*]}" == 'sysbench ipcheck ipregion speed-ru speed-world steal rkn disk' && -z "$ONLY" ]] || exit 1
  choose_tests <<< '13,1,14' >/dev/null
  [[ "${SELECTED[*]}" == 'rkn sysbench disk' ]] || exit 1
  parse_flags --telegram --skip speed-ru,rkn
  choose_tests
  [[ "${SELECTED[*]}" == 'sysbench ipcheck ipregion speed-world steal disk' ]] || exit 1
  SKIP=disk choose_tests
  [[ " ${SELECTED[*]} " != *' disk '* ]]
) || die "Неверный набор Telegram-тестов."
bash scriptest.sh --banner | grep -qF "scriptest v$VERSION" || die "Нет баннера."
(
  out="$(bash scriptest.sh --list)"
  [[ "$out" == *'sysbench'* && "$out" == *'net-quality'* && "$out" == *'rkn'* ]]
) || die "--list не выводит идентификаторы тестов."
(
  out="$(choose_tests <<< $'99\n1' 2>&1)"
  [[ "$out" == *'Некорректный номер: 99'* ]]
) || die "Ошибка неверного номера в меню не отображается после перерисовки."
(
  # Битый UTF-8 байт (0xD0 после Backspace без stty iutf8), U+FFFD, сырой DEL/BS и стрелки CSI/SS3.
  choose_tests <<< $'12\xd0' >/dev/null
  [[ "${SELECTED[*]}" == net-quality ]] || exit 1
  choose_tests <<< $'12\xef\xbf\xbd' >/dev/null
  [[ "${SELECTED[*]}" == net-quality ]] || exit 1
  choose_tests <<< $'123\x7f\033[D' >/dev/null
  [[ "${SELECTED[*]}" == net-quality ]] || exit 1
  choose_tests <<< $'12\xd0,1\033OD' >/dev/null
  [[ "${SELECTED[*]}" == 'net-quality sysbench' ]] || exit 1
  [[ "$(clean_input $'да\x7f')" == 'д' ]] || exit 1
  out="$(choose_tests <<< $'12ф\n1' 2>&1)"
  [[ "$out" == *'Некорректный номер: 12ф'* ]]
) || die "Меню не очистило битый UTF-8 / Backspace / стрелки во вводе."

scratch="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$scratch"' EXIT
export TMPDIR="$scratch" SMOKE_DIR="$scratch"
# Без этих утилит падения будут в середине с несоответствующими сообщениями.
command -v script setsid unzip zip od timeout >/dev/null ||
  die "В системе нет нужных утилит: script, setsid, unzip, zip, od, timeout."
# stdin несёт код, а ответ q приходит через отдельный управляющий терминал.
printf 'q\n' | timeout 10 script -qec 'cat scriptest.sh | bash' /dev/null > "$scratch/menu" ||
  die "Не удалось выйти из меню при запуске через пайп."
[ "$(grep -c 'Доступные тесты' "$scratch/menu")" = 1 ] && grep -Fq 'Выход.' "$scratch/menu" ||
  die "Меню не приняло ввод или перерисовалось."
items="$(sed -E $'s/\033\\[[0-9;]*m//g' "$scratch/menu" |
  awk '$1 ~ /^([1-9][0-9]*|a|f|t)\)$/ {print $1}' | paste -sd ' ')"
[[ "$items" == '1) 2) 3) 4) 5) 6) 7) 8) 9) 10) 11) 12) 13) 14) a) f) t)' ]] ||
  die "Нарушен порядок тестов и наборов в меню: $items"
printf '0\nq\n' | timeout 10 script -qec 'cat scriptest.sh | bash' /dev/null > "$scratch/toggle-menu" ||
  die "Не удалось переключить скриншоты в меню."
grep -qF $'\033[32mВКЛ\033[0m' "$scratch/toggle-menu" &&
  grep -qF $'\033[31mВЫКЛ\033[0m' "$scratch/toggle-menu" ||
  die "В меню ВКЛ должно быть зелёным, а ВЫКЛ — красным."
cat > "$scratch/rounds.sh" <<'SH'
source ./scriptest.sh
sysctl_read() { echo cubic; }
enable_bbr() { exit 1; }
install_deps() { :; }
curl() { echo 203.0.113.1; }
run_test_by_id() { run_test "$1" 'тест' 5 'echo sample'; }
main --no-png --workdir "$SMOKE_DIR/rounds"
SH
printf '1\nn\n\n13\n\nq\n' | TERM=xterm-256color timeout 12 script -qec 'bash "$TMPDIR/rounds.sh"' /dev/null > "$scratch/rounds.log" ||
  die "Пауза после прогона без скриншотов не приняла Enter."
[[ $(grep -c 'Доступные тесты' "$scratch/rounds.log") == 3 &&
   $(grep -c 'Включить BBR' "$scratch/rounds.log") == 1 &&
   -s "$scratch/rounds/sysbench.txt" ]] &&
  grep -qF $'\033[3J\033[2J\033[H' "$scratch/rounds.log" &&
  grep -qF 'перейти в главное меню' "$scratch/rounds.log" &&
  grep -qF 'Скрипт успешно завершен через ' "$scratch/rounds.log" &&
  grep -qF '✓' "$scratch/rounds.log" &&
  grep -qF sample "$scratch"/rounds/scriptest-*/rkn.txt &&
  grep -qF "$scratch/rounds" "$scratch/rounds.log" ||
  die "Повторный прогон из меню без скриншотов потерял паузу, отчёт или путь к нему."
cat > "$scratch/bbr-prompt.sh" <<'SH'
source ./scriptest.sh
sysctl_read() { echo "${TEST_CC:-cubic}"; }
enable_bbr() { exit 1; }
install_deps() { :; }
setup_workdir() { exit 0; }
main "$@"
SH
printf 'n\n' | timeout 10 script -qec 'cat "$TMPDIR/bbr-prompt.sh" | bash -s -- --telegram' /dev/null > "$scratch/bbr-tty" &&
  grep -qF 'Включить BBR' "$scratch/bbr-tty" || die "Запуск --telegram через пайп пропустил вопрос про BBR."
printf 'f\n' | timeout 10 script -qec 'TEST_CC=bbr bash "$TMPDIR/bbr-prompt.sh"' /dev/null > "$scratch/bbr-on" &&
  grep -qF 'BBR уже включён' "$scratch/bbr-on" &&
  ! grep -qF 'Включить BBR' "$scratch/bbr-on" || die "Скрипт предложил включить уже активный BBR."
setsid --wait bash "$scratch/bbr-prompt.sh" --quick </dev/null > "$scratch/bbr-headless" &&
  ! grep -qF 'Включить BBR' "$scratch/bbr-headless" || die "Скрипт спросил про BBR без терминала."
# Без скриншотов на паузе Ctrl+C должен завершать скрипт без возврата в меню.
cat > "$scratch/nopng-int.sh" <<'SH'
source ./scriptest.sh
sysctl_read() { echo bbr; }
install_deps() { :; }
curl() { echo 203.0.113.1; }
run_test_by_id() { run_test "$1" 'тест' 5 'echo sample'; }
main --no-png --workdir "$SMOKE_DIR/nopng-int"
SH
(
  printf '1\n'
  for ((i=0; i<200; i++)); do grep -qF 'перейти в главное меню' "$scratch/nopng-int.log" 2>/dev/null && break; sleep .05; done
  printf '\003'
  sleep 0.5
) | TERM=xterm-256color timeout 12 script -qec 'bash "$TMPDIR/nopng-int.sh"' /dev/null > "$scratch/nopng-int.log"
[[ $? == 130 && $(grep -c 'Доступные тесты' "$scratch/nopng-int.log") == 1 ]] ||
  die "Ctrl+C на паузе после --no-png не вышел из скрипта."
(
  OUT="$scratch/text"
  mkdir "$OUT" || exit 1
  curl() { die "Скачивание рендера при выключенных скриншотах."; }
  choose_tests <<< $'0\na\ny' > "$scratch/toggle"
  [[ $MAKE_PNG == 0 && " ${SELECTED[*]} " == *' geocheck '* ]] || exit 1
  grep -q '0).*Скриншоты и ZIP: \[ВЫКЛ\]' "$scratch/toggle" || exit 1
  ensure_renderer && make_zip && [[ -z "$RENDER_DIR" ]] || exit 1
  choose_tests <<< '9' >/dev/null
  [[ $MAKE_PNG == 0 && "${SELECTED[*]}" == geocheck ]] || exit 1
  choose_tests <<< $'0\n9' >/dev/null
  [[ $MAKE_PNG == 1 && $MAKE_ZIP == 1 && "${SELECTED[*]}" == geocheck ]] || exit 1
  choose_tests <<< $'s\n9' >/dev/null
  [[ $MAKE_PNG == 0 ]] || exit 1
  choose_tests <<< $'S\n9' >/dev/null
  [[ $MAKE_PNG == 1 && $MAKE_ZIP == 1 ]] || exit 1
  # Переключатели темы (c) и анонимности (p) в меню + флаг --hide-ip.
  choose_tests <<< $'c\np\n9' > "$scratch/toggle-cp"
  [[ "$THEME" == light && $HIDE_IP == 1 ]] || exit 1
  grep -qF 'БЕЛАЯ' "$scratch/toggle-cp" && grep -qF 'Анонимность' "$scratch/toggle-cp" &&
    grep -qF 'IP: [скрыт]' "$scratch/toggle-cp" || exit 1
  choose_tests <<< $'c\np\n9' >/dev/null
  [[ "$THEME" == dark && $HIDE_IP == 0 ]] || exit 1
  parse_flags --hide-ip
  [[ $HIDE_IP == 1 ]]
) || die "Не работают переключатели скриншотов, темы или анонимности в меню."
if setsid --wait bash < scriptest.sh > "$scratch/headless" 2>&1; then die "Меню запустилось без терминала."; fi
grep -Fq 'Нет терминала.' "$scratch/headless" || die "Не обработано отсутствие терминала."
OUT="$scratch/отчёт с пробелами"
mkdir -p "$OUT" || exit 1
OUT_CREATED=1
SYSINFO_FILE="$OUT/sysinfo.txt"
printf 'scriptest v%s\nOS       : Linux\n' "$VERSION" > "$SYSINFO_FILE"
REPORT_LOGS=(sysinfo.txt)

# Тест допишет последнюю строку, только если первая уже появилась в терминале.
cat > "$scratch/live.sh" <<'SH'
source ./scriptest.sh
OUT="$SMOKE_DIR/text"
MAKE_PNG=0
run_test live 'Живой вывод' 6 '
  printf "\033[32mLIVE_FIRST\033[0m\n"
  until grep -q LIVE_FIRST "$SMOKE_DIR/live-output"; do sleep .05; done
  printf "LIVE_"; sleep .3; printf "LAST"'
[[ "${RESULTS[0]}" == 'live|OK|'* ]]
SH
timeout 10 script -qefc 'bash "$TMPDIR/live.sh"' /dev/null </dev/null > "$scratch/live-output" ||
  die "Первую строку не видно до завершения теста."
for output in "$scratch/live-output" "$scratch/text/live.txt"; do
  [[ $(grep -cF $'\033[32mLIVE_FIRST\033[0m' "$output") == 1 && $(grep -cF LIVE_LAST "$output") == 1 ]] ||
    die "Живой вывод потерял цвет, повторил строку или обрезал её конец."
done
grep -qF 'тест выполняется' "$scratch/live-output" || die "При живом выводе пропал таймер."

# Сломанный stdbuf (rust-coreutils) не должен подмешивать ошибки ld.so в лог теста.
(
  fake="$scratch/fakebin"
  mkdir -p "$fake" || exit 1
  cat > "$fake/stdbuf" <<'SH'
#!/bin/sh
printf '%s\n' "ERROR: ld.so: object '/usr/lib/libstdbuf.so' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored." >&2
exec "$@"
SH
  chmod +x "$fake/stdbuf" || exit 1
  PATH="$fake:$PATH"
  STDBUF_OK=""
  stdbuf_ok && exit 1
  OUT="$scratch/stdbuf"
  mkdir -p "$OUT" || exit 1
  MAKE_PNG=0
  RESULTS=()
  run_test stdbuf 'Сломанный stdbuf' 5 'echo STDBUF_OK_LINE'
  [[ "${RESULTS[0]}" == 'stdbuf|OK|'* ]] || exit 1
  grep -qxF STDBUF_OK_LINE "$OUT/stdbuf.txt" || exit 1
  [[ "$(head -1 "$OUT/stdbuf.txt")" == STDBUF_OK_LINE ]] || exit 1
  ! grep -qF '====' "$OUT/stdbuf.txt" || exit 1
  ! grep -qF 'ERROR: ld.so' "$OUT/stdbuf.txt" || exit 1
) || die "Сломанный stdbuf попал в лог теста."

# Настоящий Ctrl+C в PTY; даже процесс, игнорирующий INT/TERM, не должен пережить тест.
cat > "$scratch/interrupt.sh" <<'SH'
source ./scriptest.sh
OUT="$TMPDIR/отчёт с пробелами"
SYSINFO_FILE="$OUT/sysinfo.txt"
run_speed interrupt interrupt 30 'trap "" INT TERM; echo $$ > "$SMOKE_DIR/ready"; exec sleep 30' 'touch "$SMOKE_DIR/fallback"'
SH
(
  # Ждём запуска теста до 20 секунд: на холодном раннере PTY поднимается долго.
  for ((i=0; i<400; i++)); do [[ ! -s "$scratch/ready" ]] || break; sleep .05; done
  printf '\003'
  # Держим пайп открытым, пока trap в run_test убивает группу теста.
  sleep 1
) | timeout 20 script -qec 'bash "$TMPDIR/interrupt.sh"' /dev/null > "$scratch/interrupt.log"
[[ $? == 130 && -s "$scratch/ready" && ! -e "$scratch/fallback" ]] ||
  { cat "$scratch/interrupt.log"; die "Ctrl+C не прервал тест."; }
if kill -0 "$(cat "$scratch/ready")" 2>/dev/null && [[ "$(ps -o stat= -p "$(cat "$scratch/ready")")" != Z* ]]; then
  die "После Ctrl+C остался процесс теста."
fi
# Логи прерванного теста больше не нужны: полный прогон дальше проходит без них.
rm -f -- "$OUT"/interrupt*.txt

run_speed speed-test 'Тест скорости' 5 'false | cat' 'touch "$TMPDIR/bench-probe" && printf "\033[?25l\033[38;2;10;20;30mTRUE\033[0m \033[48;2;40;40;80mBG\033[0m \033[38;5;208mORANGE\033[0m \033[32mGREEN\033[0m\n"'
run_test deadline 'Лимит времени' 1 'touch transient.txt; sleep 5'
[[ "${RESULTS[0]}" == 'speed-test|FAILED|'* &&
   "${RESULTS[1]}" == 'speed-test-fallback|OK|'* &&
   "${RESULTS[2]}" == 'deadline|TIMEOUT|'* ]] || die "Неверные итоги тестов."
(
  T_K=""; T_FG=""
  timeout_has_k && timeout_has_fg || exit 1
  timeout_run 1 1 bash -c 'trap "" TERM; sleep 10'
  rc=$?
  (( rc == 137 ))
) || die "timeout -k не добивает процесс, игнорирующий SIGTERM."
(
  OUT="$(mktemp -d "$scratch/empty-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  REPORT_LOGS=(sysinfo.txt)
  run_test empty-out 'Пустой вывод' 5 ':'
  [[ "${RESULTS[0]}" == 'empty-out|FAILED|'* ]]
) || die "Пустой вывод при коде 0 ошибочно помечен как OK."
(
  OUT="$(mktemp -d "$scratch/children-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  run_test blank 'Пустой вывод' 5 'printf "\033[1m  \t\033[0m\n"'
  [[ "${RESULTS[0]}" == 'blank|FAILED|'* ]] || exit 1
  run_test child 'Дочерний процесс' 1 'sleep 20 & echo $! > "$SMOKE_DIR/child"; wait'
  [[ "${RESULTS[1]}" == 'child|TIMEOUT|'* ]] || exit 1
  read -r child < "$scratch/child" || exit 1
  if kill -0 "$child" 2>/dev/null && [[ "$(ps -o stat= -p "$child")" != Z* ]]; then
    kill "$child" 2>/dev/null
    exit 1
  fi
) || die "Пустой ANSI-вывод принят или при таймауте остался потомок."
(
  fake="$scratch/fakeip"
  mkdir -p "$fake" || exit 1
  cat > "$fake/ip" <<'SH'
#!/bin/sh
echo "default dev venet0 scope link"
SH
  chmod +x "$fake/ip" || exit 1
  [[ "$(PATH="$fake:$PATH" default_iface)" == venet0 ]] || exit 1
  cat > "$fake/ip" <<'SH'
#!/bin/sh
if [ "$1" = -6 ]; then echo "default via fe80::1 dev eth6 proto ra"; fi
SH
  chmod +x "$fake/ip" || exit 1
  [[ "$(PATH="$fake:$PATH" default_iface)" == eth6 ]]
) || die "default_iface неверно разобрал маршрут без via или IPv6-only."
(
  fake="$scratch/faketc"
  mkdir -p "$fake" || exit 1
  cat > "$fake/tc" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$SMOKE_DIR/tc-calls"
SH
  chmod +x "$fake/tc" || exit 1
  SUDO="" PATH="$fake:$PATH" set_qdisc eth0 pfifo_fast
  grep -qxF 'qdisc del dev eth0 root' "$scratch/tc-calls"
) || die "set_qdisc не восстановил pfifo_fast через qdisc del."
(
  fake="$scratch/fakevirt"
  mkdir -p "$fake" || exit 1
  cat > "$fake/systemd-detect-virt" <<'SH'
#!/bin/sh
echo none
exit 1
SH
  chmod +x "$fake/systemd-detect-virt" || exit 1
  OUT="$scratch/virt-out"
  curl() { return 1; }
  PATH="$fake:$PATH" setup_workdir >/dev/null
  plain_sys="$(sed -E $'s/\033\\[[0-9;]*m//g' "$OUT/sysinfo.txt")"
  grep -qF 'Virt     : none' <<< "$plain_sys" && ! grep -qxF '?' <<< "$plain_sys" &&
    grep -qF '🔲' "$OUT/sysinfo.txt" && grep -qF '📟' "$OUT/sysinfo.txt" && grep -qF '💾' "$OUT/sysinfo.txt"
) || die "sysinfo.txt испортил строку Virt или потерял иконки."
ipcheck_stub="$scratch/ipcheck-stub.sh"
cat > "$ipcheck_stub" <<'SH'
#!/bin/bash
[[ " $* " == *' -p '* ]] || exit 1
printf '\033[36m[progress] 33%%\033[0m\r' >&2
printf 'SPONSOR SPAM\n' >&2
case " $* " in
  *" -4 "*)
    if [ -n "${IPCHECK_NO4:-}" ]; then printf 'ERROR: IPv4 is not available!\n'; exit 40; fi
    printf '\033[1mIP QUALITY CHECK REPORT: \033[36m203.0.113.10\033[0m\n'
    printf '  IPv4 body\n'
    printf '. Thanks for running xy scripts!\n'
    exit "${IPCHECK_RC4:-0}"
    ;;
  *" -6 "*)
    if [ -n "${IPCHECK_NO6:-}" ]; then printf 'ERROR: IPv6 is not available!\n'; exit 60; fi
    printf '\033[1mIP QUALITY CHECK REPORT: \033[36m2001:db8::1\033[0m\n'
    printf '  IPv6 body\n'
    printf '. Thanks for running xy scripts!\n'
    exit "${IPCHECK_RC6:-0}"
    ;;
esac
exit 2
SH
chmod +x "$ipcheck_stub"
(
  OUT="$(mktemp -d "$scratch/ipcheck-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  REPORT_LOGS=(sysinfo.txt)
  REPORT_IMAGES=()
  export IPCHECK_STUB="$ipcheck_stub" IPCHECK_RC4=1
  curl() {
    [[ "$*" == *https://ip.check.place* ]] || return 1
    cat "$IPCHECK_STUB"
  }
  export -f curl
  run_ipcheck 'IP Check Place — блокировки IP зарубежными сервисами' 30
  [[ "${RESULTS[0]}" == 'ipcheck|OK|'* ]] || exit 1
  [[ "${REPORT_LOGS[*]}" == *'ipcheck-v4.txt'* &&
     "${REPORT_LOGS[*]}" == *'ipcheck-v6.txt'* ]] || exit 2
  for fam in v4 v6; do
    log="$OUT/ipcheck-$fam.txt"
    grep -qF 'IP QUALITY CHECK REPORT' "$log" || exit 3
    ! grep -qF 'IP Check Place —' "$log" || exit 3
    grep -qF '[scriptest] OK · ' "$log" || exit 4
    ! grep -qF 'SPONSOR SPAM' "$log" || exit 5
    ! grep -qF 'progress' "$log" || exit 6
  done
  grep -qF 'IPv4 body' "$OUT/ipcheck-v4.txt" && ! grep -qF 'IPv6 body' "$OUT/ipcheck-v4.txt" || exit 7
  grep -qF 'IPv6 body' "$OUT/ipcheck-v6.txt" && ! grep -qF 'IPv4 body' "$OUT/ipcheck-v6.txt" || exit 8
) || die "IP Check Place не разделил отчёты IPv4/IPv6 или пропустил рекламу."
(
  OUT="$(mktemp -d "$scratch/ipcheck-no6-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  REPORT_LOGS=(sysinfo.txt)
  REPORT_IMAGES=()
  export IPCHECK_STUB="$ipcheck_stub" IPCHECK_NO6=1
  curl() {
    [[ "$*" == *https://ip.check.place* ]] || return 1
    cat "$IPCHECK_STUB"
  }
  export -f curl
  run_ipcheck 'IP Check Place — блокировки IP зарубежными сервисами' 30
  [[ "${RESULTS[0]}" == 'ipcheck|OK|'* ]] || exit 1
  [[ "${REPORT_LOGS[*]}" == *'ipcheck-v4.txt'* &&
     "${REPORT_LOGS[*]}" != *'ipcheck-v6.txt'* ]] || exit 2
  [ -s "$OUT/ipcheck-v4.txt" ] && [ ! -e "$OUT/ipcheck-v6.txt" ] || exit 3
) || die "IP Check Place не пропустил недоступный IPv6."
(
  OUT="$(mktemp -d "$scratch/ipcheck-none-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  REPORT_LOGS=(sysinfo.txt)
  REPORT_IMAGES=()
  export IPCHECK_STUB="$ipcheck_stub" IPCHECK_NO4=1 IPCHECK_NO6=1
  curl() {
    [[ "$*" == *https://ip.check.place* ]] || return 1
    cat "$IPCHECK_STUB"
  }
  export -f curl
  run_ipcheck 'IP Check Place' 30
  [[ "${RESULTS[0]}" == 'ipcheck|FAILED|'* && ! -e "$OUT/ipcheck-v4.txt" && ! -e "$OUT/ipcheck-v6.txt" ]]
) || die "IP Check Place упал при недоступности и IPv4, и IPv6."
(
  OUT="$(mktemp -d "$scratch/tls-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  curl() { echo 'echo incomplete-script-ran'; return 60; }
  export -f curl
  run_ipcheck sample 10
  run_test_by_id geocheck
  [[ "${RESULTS[0]}" == 'ipcheck|FAILED|'* && -s "$OUT/ipcheck-v6.txt" &&
     "${RESULTS[1]}" == 'geocheck|FAILED|'* ]] || exit 1
  ! grep -qF 'incomplete-script-ran' "$OUT/geocheck.txt"
) || die "Ошибка TLS принята за отсутствие IPv6 или запущен неполный скрипт."
(
  OUT="$(mktemp -d "$scratch/ipcheck-time-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  run_job() { echo 'IP QUALITY CHECK REPORT' >> "$5"; SECONDS=$((SECONDS+360)); }
  run_ipcheck sample 360
  [[ "${RESULTS[0]}" == 'ipcheck|PARTIAL|'* ]]
) || die "IP Check Place пропустил IPv6 по таймауту без PARTIAL."
(
  OUT="$(mktemp -d "$scratch/rkn-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  curl() {
    [[ "$*" == '-fsSL --connect-timeout 15 --max-time 60 https://censorcheck.tlab.pw' ]] || return 1
    echo 'printf "\033[32mOK:10\033[0m  BLOCKED:2  PARTIAL:1  Total:13\n"'
  }
  export -f curl
  run_test_by_id rkn
  [[ "${RESULTS[0]}" == 'rkn|OK|'* ]] &&
    grep -qF $'\033[32mOK:10\033[0m  BLOCKED:2' "$OUT/rkn.txt" || exit 1
  curl() { echo 'echo incomplete-script-ran'; return 22; }
  run_test_by_id rkn
  [[ "${RESULTS[1]}" == 'rkn|FAILED|'* ]] &&
    ! grep -qF 'incomplete-script-ran' "$OUT/rkn.txt" && ! compgen -G "$OUT/.bench-*" >/dev/null
) || die "Ошибка запуска CensorCheck TLAB или обработки сбоя загрузки."
(
  OUT="$(mktemp -d "$scratch/speed-ru-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  curl() {
    case "$*" in
      '-fsSL --connect-timeout 15 --max-time 60 https://bench.tlab.pw'|'-fsSL --connect-timeout 15 --max-time 60 https://speed.tlab.pw')
        cat <<'SH'
if grep -qa container=lxc /proc/1/environ; then virt=LXC; else virt=Dedicated; fi
printf 'Virt: %s\n' "$virt"
SH
        ;;
      *) return 1 ;;
    esac
  }
  grep() {
    if [[ "$*" == *'/proc/1/environ'* ]]; then
      printf 'grep: /proc/1/environ: Permission denied\n' >&2
      return 2
    fi
    command grep "$@"
  }
  export -f curl grep
  run_test_by_id speed-ru
  [[ "${RESULTS[0]}" == 'speed-ru|OK|'* ]] &&
    grep -qF 'Virt: Dedicated' "$OUT/speed-ru.txt" &&
    ! grep -qF 'Permission denied' "$OUT/speed-ru.txt" || exit 1
  run_test_by_id speed-world
  [[ "${RESULTS[2]}" == 'speed-world-fallback|OK|'* ]] &&
    grep -qF 'Virt: Dedicated' "$OUT/speed-world-fallback.txt" &&
    ! grep -qF 'Permission denied' "$OUT/speed-world-fallback.txt"
) || die "bench.tlab.pw / speed.tlab.pw: ошибка чтения /proc/1/environ попала в отчёт."
(
  OUT="$(mktemp -d "$scratch/geocheck-XXXXXX")" || exit 1
  MAKE_PNG=0
  # Подменяем только загрузку: проверяем окружение у sh.
  curl() {
    [[ "$*" == '-fsSL --connect-timeout 15 --max-time 60 https://geocheck.ing' ]] || return 1
    cat <<'SH'
[ "$*" = "--runtime binary" ] && [ "$CLICOLOR_FORCE" = 1 ] && [ "$COLORTERM" = truecolor ] || exit 1
printf '\033[1;38;2;177;156;255mGeoCheck %s\033[m\n' "$COLORFGBG"
SH
  }
  export -f curl
  for THEME in dark light; do
    palette='15;0'
    [[ "$THEME" == light ]] && palette='0;15'
    run_test_by_id geocheck > "$OUT/live"
    expected=$'\033[1;38;2;177;156;255mGeoCheck '"$palette"$'\033[0m'
    grep -qF "$expected" "$OUT/live" && grep -qF "$expected" "$OUT/geocheck.txt" || exit 1
  done
) || die "GeoCheck потерял цвета в терминале или логе."
(
  OUT="$(mktemp -d "$scratch/geocheck-split-XXXXXX")" || exit 1
  MAKE_PNG=0
  RESULTS=()
  REPORT_LOGS=(sysinfo.txt)
  cmd='printf "  geocheck sample\n\n"; for s in A B C; do printf "SECTION_%s\n" "$s"; for i in $(seq 1 50); do printf "  row %s %s\n" "$s" "$i"; done; printf "\n"; done'
  run_geocheck 'GeoCheck — геолокация IP' 10 "$cmd" > "$OUT/live"
  [[ "${RESULTS[0]}" == 'geocheck|OK|'* ]] || exit 1
  [[ "${GEOCHECK_LOGS[*]}" == 'geocheck-1.txt geocheck-2.txt geocheck-3.txt' ]] || exit 2
  [[ ! -e "$OUT/geocheck.txt" && ! -e "$OUT/.geocheck-full.txt" ]] || exit 3
  for p in 1 2 3; do
    log="$OUT/geocheck-$p.txt"
    tail -1 "$log" | grep -qF "часть $p/3" || exit 4
    ! grep -qF 'GeoCheck —' "$log" || exit 4
    grep -qF '[scriptest] OK · ' "$log" || exit 5
    ! grep -qF '====' "$log" || exit 6
  done
  grep -qF SECTION_A "$OUT/geocheck-1.txt" && ! grep -qF SECTION_B "$OUT/geocheck-1.txt" || exit 7
  grep -qF SECTION_B "$OUT/geocheck-2.txt" && ! grep -qF SECTION_A "$OUT/geocheck-2.txt" && ! grep -qF SECTION_C "$OUT/geocheck-2.txt" || exit 8
  grep -qF SECTION_C "$OUT/geocheck-3.txt" && ! grep -qF SECTION_B "$OUT/geocheck-3.txt" || exit 9
  [[ " ${REPORT_LOGS[*]} " == *' geocheck-1.txt '* && " ${REPORT_LOGS[*]} " == *' geocheck-3.txt '* ]] || exit 10
) || die "GeoCheck не разделился на 2-3 скриншота."
(
  OUT="$(mktemp -d "$scratch/geo-sparse-XXXXXX")" || exit 1
  seq 150 | sed '5s/.*//;145s/.*//' > "$OUT/raw"
  write_geocheck_parts "$OUT/raw" OK 00:01
  for f in "$OUT"/geocheck-*.txt; do
    [[ $(wc -l < "$f") == 52 ]] || exit 1
  done
) || die "Далёкие пустые строки нарушили разбиение GeoCheck."
grep -qF $'\033[38;5;208mORANGE\033[0m' "$OUT/speed-test-fallback.txt" ||
  die "Цвет 256-палитры не сохранился."
grep -qF $'\033[38;2;10;20;30mTRUE\033[0m' "$OUT/speed-test-fallback.txt" ||
  die "Truecolor не сохранился."
grep -qF $'\033[48;2;40;40;80mBG\033[0m' "$OUT/speed-test-fallback.txt" ||
  die "Фон truecolor не сохранился."
grep -qF $'\033[32mGREEN\033[0m' "$OUT/speed-test-fallback.txt" ||
  die "Базовый цвет не сохранился."
grep -qF 'ORANGE' "$OUT/speed-test-fallback.txt" || die "Текст после truecolor потерялся."
printf 'BAD1\nBAD2\n\033[2K\033[1A\033[2K\033[1A\033[2KREPORT_OK\n' | sanitize_stream > "$scratch/sanitized.txt"
grep -qF 'REPORT_OK' "$scratch/sanitized.txt" &&
  ! grep -qF 'BAD' "$scratch/sanitized.txt" ||
  die "Стёртый скриптом баннер остался в логе."
printf 'old\rNEW\n' | sanitize_stream > "$scratch/sanitized.txt"
grep -qF 'NEW' "$scratch/sanitized.txt" &&
  ! grep -qF 'old' "$scratch/sanitized.txt" ||
  die "Предыдущий CR-кадр остался в логе."
printf 'old\rKEEP1\033[K\nKEEP2\033[0K\n' | sanitize_stream > "$scratch/sanitized.txt"
grep -qxF 'KEEP1' "$scratch/sanitized.txt" && grep -qxF 'KEEP2' "$scratch/sanitized.txt" ||
  die "Стирание до конца строки ESC[K удалило текст."
printf '\033[36mURL\033(B\033[m\n' | sanitize_stream > "$scratch/sanitized.txt"
grep -qxF $'\033[36mURL\033[0m' "$scratch/sanitized.txt" ||
  die "Последовательность ESC(B из tput sgr0 оставила мусор в логе."
printf '\033[41;37;1mBADGE\033[0m\n' | sanitize_stream > "$scratch/sanitized.txt"
grep -qF $'\033[41;37;1mBADGE\033[0m' "$scratch/sanitized.txt" ||
  die "Стандартный фон не сохранился для палитры темы."
timeout 5 bash -c 'source ./scriptest.sh; printf "DROP\n\033[999999999AOK_FAST\nA\033[K\bB\n\033[32mA\033[0m\bC\n" | sanitize_stream' > "$scratch/sanitized.txt" ||
  die "sanitize_stream завис на большом CSI A."
[[ "$(cat "$scratch/sanitized.txt")" == $'OK_FAST\nB\n\033[32m\033[0mC' ]] ||
  die "sanitize_stream неверно обработал CSI A или backspace через буфер/SGR."
[[ "$(status_from_rc 143 "$scratch/sanitized.txt")" == TIMEOUT ]] ||
  die "Код 143 (BusyBox timeout) не распознан как TIMEOUT."
# Режим анонимности: скрывает публичные IPv4/IPv6 (в т.ч. цветные), но не трогает время, версии и DNS.
(
  HIDE_IP=1
  masked="$(printf 'IP: 95.214.52.224 part 95.214.52.*\n\033[36m2001:db8::1\033[0m full 2001:0db8:85a3:0000:0000:8a2e:0370:7334\nkeep 00:01:24 1.1.1.1 8.8.8.8 127.0.0.1 v0.5.4 foo::bar\n' | sanitize_stream)"
  ! grep -qE '95\.214\.52|2001:db8|2001:0db8' <<< "$masked" &&
    grep -qF '***.***.***.***' <<< "$masked" &&
    grep -qF $'\033[36m****::****\033[0m' <<< "$masked" &&
    grep -qF 'keep 00:01:24 1.1.1.1 8.8.8.8 127.0.0.1 v0.5.4 foo::bar' <<< "$masked" || exit 1
  OUT="$scratch/anon-out"
  curl() { die "При HIDE_IP=1 setup_workdir не должен дёргать внешний IP."; }
  setup_workdir >/dev/null
  sed -E $'s/\033\\[[0-9;]*m//g' "$OUT/sysinfo.txt" | grep -qF 'IP       : ***.***.***.***'
) || die "Режим анонимности (HIDE_IP) не скрыл IP или испортил обычные данные."
printf '%s\n' 'if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then' |
  sed 's/-t 1 \&\& //' | grep -qF 'if [[ -z "${NO_COLOR:-}" ]]; then' ||
  die "ipregion: принудительный цвет не применяется."
if compgen -G "$OUT/.bench-*" >/dev/null; then die "Временные файлы теста не удалены."; fi
[ ! -e "$scratch/bench-probe" ] || die "Тест оставил временный файл вне своей папки."

ensure_renderer && [[ -x "$RENDER_BIN" ]] || die "Не удалось подготовить рендерер."
(
  OUT="$(mktemp -d "$scratch/disk-XXXXXX")" || exit 1
  SYSINFO_FILE="$OUT/sysinfo.txt"
  echo 'test system' > "$SYSINFO_FILE"
  REPORT_LOGS=(sysinfo.txt)
  REPORT_IMAGES=()
  RESULTS=()
  parse_flags --only disk --theme light
  choose_tests
  df() { printf 'Filesystem\n/dev/test 2000000 100000 1900000 5%% /\n'; }
  fio() {
    [[ "$PWD" == */.bench-disk-*/run && "$*" == *--filename=disk.bin*--size=256M*--direct=1*--rw=write*--rw=read*--rw=randrw* ]] || return 1
    touch disk.bin
    awk 'BEGIN {
      OFS=";"; $1=3; $5=0
      $3="seqwrite"; $48=262144; print
      $3="seqread"; $48=0; $7=524288; print
      $3="mixed"; $8=50100; $49=40200; print
    }'
  }
  export -f df fio
  run_test_by_id "${SELECTED[0]}"
  make_verdict
  [[ "$TESTS_OK" == 1 ]] && valid_png "$OUT/disk.png" &&
    grep -qF '50.1k / 40.2k IOPS 4K' "$OUT/summary.txt" &&
    grep -qF '512.00 MiB/s / 256.00 MiB/s' "$OUT/summary.txt" &&
    ! compgen -G "$OUT/.bench-*" >/dev/null || exit 1
  MAKE_PNG=0
  fio() { echo '3;fio-3.36;seqread;0;0;0;524288'; }
  run_test_by_id disk
  [[ "${RESULTS[1]}" == 'disk|FAILED|'* ]] || exit 1
  df() { printf 'Filesystem\n/dev/test 2000000 1900000 100000 95%% /\n'; }
  fio() { touch "$SMOKE_DIR/fio-ran"; }
  run_test_by_id disk
  [[ "${RESULTS[2]}" == 'disk|FAILED|'* && ! -e "$scratch/fio-ran" ]]
) || die "Ошибка теста диска, проверки свободного места или сводки."
(
  OUT="$(mktemp -d "$scratch/fast-XXXXXX")" || exit 1
  SYSINFO_FILE="$OUT/sysinfo.txt"
  echo 'test system' > "$SYSINFO_FILE"
  REPORT_LOGS=(sysinfo.txt)
  REPORT_IMAGES=()
  RESULTS=()
  SELECTED=(sysbench steal ram net-quality)
  sysbench() {
    case "$*" in
      cpu*) echo 'events per second: 2500.00' ;;
      *memory-oper=read*) printf '42.00 MiB transferred (8523.00 MiB/sec)\n\nGeneral statistics:\n    total time: 3.0001s\n' ;;
      *memory-oper=write*) printf '42.00 MiB transferred (7422.00 MiB/sec)\n\nGeneral statistics:\n    total time: 3.0001s\n' ;;
      *) return 1 ;;
    esac
  }
  ping() {
    [[ "$*" != *sin-speed* ]] || return 2
    printf '64 bytes from test time=4.0 ms\n64 bytes from test time=6.0 ms\n2 packets transmitted, 2 received\n'
  }
  curl() { return 1; }
  head() {
    if [[ "$*" == '-n 1 /proc/stat' ]]; then
      sample=$(( ${sample:-0}+1 ))
      echo "cpu $((sample*98)) 0 0 0 0 0 0 $((sample*2)) 0 0"
    else command head "$@"; fi
  }
  export -f sysbench ping curl head
  render_pngs sysinfo.txt
  for id in "${SELECTED[@]}"; do run_test_by_id "$id"; done
  make_verdict
  [[ "$TESTS_OK" == 3 && "${TEST_STATUSES[net-quality]}" == PARTIAL ]] || exit 1
  grep -qF 'CPU Steal: 2.00%' "$OUT/steal.txt" || exit 1
  grep -qF 'мин. rtt 5.00 мс' "$OUT/net-quality.txt" &&
    grep -qF 'джиттер 2.00 мс · потери 0.0% · узлов 13/14' "$OUT/net-quality.txt" || exit 1
  grep -qF 'Чтение 8523 МиБ/с' "$OUT/summary.txt" || exit 1
  grep -qF 'категорий: 2/4' "$OUT/summary.txt" || exit 1
  make_summary
  mkdir "$scratch/zip-fast" || exit 1
  mv "$OUT" "$scratch/zip-fast/out" || exit 1
  OUT="$scratch/zip-fast/out"
  # TESTS_OK=3 из 4 (net-quality PARTIAL) -> крестик ✗; проверяем также зелёный ✓ при успехе.
  zip_out="$(make_zip)" || exit 1
  grep -qF "Скрипт завершен с ошибкой через " <<< "$zip_out" &&
    grep -qF "Файл со скриншотами лежит в $scratch/zip-fast/report.zip ✗" <<< "$zip_out" &&
    ! grep -qF 'scp ' <<< "$zip_out" || exit 1
  [[ "$(unzip -Z1 "$scratch/zip-fast/report.zip")" == $'summary.png\nsysinfo.png\nsysbench.png\nsteal.png\nram.png\nnet-quality.png' ]]
) || die "Быстрая проверка, метрики или сводка в ZIP неверны."
(
  OUT="$(mktemp -d "$scratch/grades-XXXXXX")" || exit 1
  SYSINFO_FILE="$OUT/sysinfo.txt"
  echo 'test system' > "$SYSINFO_FILE"
  MAKE_PNG=0
  SELECTED=(yabs ipcheck speed-world rkn)
  RESULTS=('yabs|OK|00:00:20' 'ipcheck|OK|00:00:09' 'speed-world|FAILED|00:00:01' 'speed-world-fallback|OK|00:00:05' 'rkn|OK|00:00:12')
  printf 'CPU      : AMD EPYC 9654 96-Core Processor (2 vCPU)\nRAM      : 4 GB\nDisk /   : 80G\nOS       : Ubuntu 24.04\nTCP CC   : bbr\n' > "$SYSINFO_FILE"
  printf 'Status: Yes Block Yes\nDNSBL database: Blacklisted 2\n[scriptest] OK · 00:00:09\n' > "$OUT/ipcheck-v4.txt"
  printf 'no speed data\n' > "$OUT/speed-world-fallback.txt"
  printf '\033[32mOK:26\033[0m  \033[31mBLOCKED:2\033[0m  \033[33mPARTIAL:1\033[0m  Total:29\n' > "$OUT/rkn.txt"
  cat > "$OUT/yabs.txt" <<'LOG'
Block Size | 4k            (IOPS) | 64k           (IOPS)
Read       | 405.41 MB/s (101.3k) | 407.96 MB/s   (6.3k)
Write      | 406.48 MB/s (101.6k) | 410.11 MB/s   (6.4k)
Block Size | 512k          (IOPS) | 1m            (IOPS)
Read       | 380.21 MB/s    (742) | 394.55 MB/s    (385)
Test       | London, UK (10G) | 1.61 Gbits/sec | 900 Mbits/sec | 77.5 ms
Geekbench 4 Benchmark Test:
Single Core     | 4499
Multi Core      | 13590
LOG
  make_verdict
  [[ "$TESTS_OK" == 4 && ! -e "$OUT/summary.png" ]] || exit 1
  grep -qF '101.3k / 101.6k IOPS' "$OUT/summary.txt" &&
    grep -qF '↓ 900.0  ↑ 1610.0' "$OUT/summary.txt" &&
    grep -qF 'пройдено 2 из 3' "$OUT/summary.txt" &&
    grep -qF 'GB4 4499 / 13590' "$OUT/summary.txt" &&
    grep -qF 'AMD EPYC 9654 (2 vCPU) · 4 GB · 80G' "$OUT/summary.txt" &&
    grep -qF '26/29 доступно' "$OUT/summary.txt" &&
    grep -qF '2 блок' "$OUT/summary.txt" || exit 1
  RESULTS=('yabs|FAILED|00:00:20' 'ipcheck|SKIPPED|—' 'speed-world|FAILED|00:00:01')
  collect_results
  write_verdict | grep -qF 'Недостаточно данных' || exit 1
  # Проверка: Geekbench 5 + совпадение Limited (IPv4) и Block (IPv6) + независимый DNSBL.
  RESULTS=('yabs|OK|00:00:10' 'ipcheck|OK|00:00:05')
  SELECTED=(yabs ipcheck)
  cat > "$OUT/yabs.txt" <<'LOG'
Geekbench 5 Benchmark Test:
Single Core     | 1800
Multi Core      | 5400
LOG
  printf 'Service: Netflix Spotify\nStatus: Limited Yes\nDNSBL database: Blacklisted 2\n[scriptest] OK · 00:00:02\n' > "$OUT/ipcheck-v4.txt"
  printf 'Service: Netflix Spotify\nStatus: Block Yes\nDNSBL database: Blacklisted 0\n[scriptest] OK · 00:00:03\n' > "$OUT/ipcheck-v6.txt"
  collect_results
  verdict_gb5="$(write_verdict)"
  grep -qF 'GB5 1800 / 5400' <<< "$verdict_gb5" &&
    grep -qF 'блокировки: Netflix' <<< "$verdict_gb5" &&
    grep -qF 'ограничено: Netflix' <<< "$verdict_gb5" &&
    grep -qF 'DNSBL: 2' <<< "$verdict_gb5"
) || die "Оценки по YABS, IPQuality или недоступным данным неверны."
(
  # Проверяем bench_steal при отрицательной дельте total (Linux NO_HZ), upload >900 Мбит/с,
  # upload с таймаутом curl (код 28 на каналах <165 Мбит/с) и TCP-fallback при 0.001 0.001.
  head() {
    if [[ "$*" == '-n 1 /proc/stat' ]]; then
      sample=$(( ${sample:-0}+1 ))
      if (( sample == 3 )); then
        # total=299 < 306 у sample=2: без обрезки отрицательной дельты idle тест падает.
        echo "cpu 202 0 0 90 0 0 0 7 0 0"
      else
        echo "cpu $((sample*100)) 0 0 $((sample*50)) 0 0 0 $((sample*3)) 0 0"
      fi
    else command head "$@"; fi
  }
  export -f head
  out_steal="$(bench_steal)" || exit 1
  grep -qF 'CPU Steal:' <<< "$out_steal" || exit 1
  ping() {
    printf '64 bytes from test time=5.0 ms\n64 bytes from test time=5.5 ms\n2 packets transmitted, 2 received\n'
  }
  curl() {
    case "$*" in
      *"__up"*) sleep 0.2; printf '200 16777216 0.02 0.01' ;;
      *)        sleep 0.2; printf '200 25000000 0.02\n' ;;
    esac
  }
  export -f ping curl
  out_nq="$(bench_quality)" || exit 1
  ul_mbps="$(sed -E $'s/\033\\[[0-9;]*m//g' <<< "$out_nq" | awk '/(отдача|ОТДАЧА)/ && match($0, /[0-9]+ (Мбит|мбит)\/с/) { print substr($0, RSTART, RLENGTH)+0; exit }')"
  (( ul_mbps > 900 )) || exit 1
  # Медленный канал (<165 Мбит/с): POST обрывается по --max-time (код 28, http_code=000).
  curl() {
    case "$*" in
      *"__up"*) sleep 0.2; printf '000 3000000 0.02 0.01'; return 28 ;;
      *)        sleep 0.2; printf '200 2500000 0.02\n' ;;
    esac
  }
  export -f curl
  out_slow="$(bench_quality)" || exit 1
  ul_slow="$(sed -E $'s/\033\\[[0-9;]*m//g' <<< "$out_slow" | awk '/(отдача|ОТДАЧА)/ && match($0, /[0-9]+ (Мбит|мбит)\/с/) { print substr($0, RSTART, RLENGTH)+0; exit }')"
  (( ul_slow > 50 )) || exit 1
  # TCP-fallback при закрытом ICMP и старом curl (<7.61: 0.001 0.001).
  ping() { return 1; }
  curl() {
    case "$*" in
      *"time_namelookup"*) printf '0.001 0.001' ;;
      *) return 1 ;;
    esac
  }
  export -f ping curl
  out_tcp="$(bench_quality)" || exit 1
  grep -qF 'icmp/tcp' <<< "$out_tcp"
) || die "bench_steal (NO_HZ) или режимы upload/TCP-fallback в bench_quality не сработали."
(
  # Проверяем dnf_install: живой вывод лога, ретрай по IPv4 и причина ошибки при сбое.
  PKG=dnf; SUDO=""
  fake="$scratch/fakednf"
  mkdir -p "$fake" || exit 1
  cat > "$fake/dnf" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$SMOKE_DIR/dnf-calls"
case " $* " in
  *" --setopt=ip_resolve=4 "*) printf 'Installed: zip\n'; exit 0 ;;
  *) printf 'Error: Failed to download metadata\n' >&2; exit 1 ;;
esac
SH
  chmod +x "$fake/dnf" || exit 1
  out="$(PATH="$fake:$PATH" dnf_install "test zip" zip)" || exit 1
  [[ "$out" == *'Failed to download metadata'* && "$out" == *'Installed: zip'* ]] &&
    grep -qF -- '--setopt=timeout=15' "$scratch/dnf-calls" &&
    grep -qF -- '--setopt=ip_resolve=4' "$scratch/dnf-calls" || exit 1
  cat > "$fake/dnf" <<'SH'
#!/bin/sh
printf 'Error: No match for argument: zip\n' >&2
exit 1
SH
  ! PATH="$fake:$PATH" dnf_install "test zip" zip > "$scratch/dnf-fail.out" &&
    grep -qF 'No match for argument: zip' "$scratch/dnf-fail.out" &&
    [[ "$PKG_ERR" == *'No match for argument: zip'* ]]
) || die "dnf_install не вывел лог, не повторил по IPv4 или потерял ошибку."
(
  # Проверяем pkg_run с SUDO (живой вывод через подоболочку + код возврата) и run_job без timeout.
  fake="$scratch/fakesudo"
  mkdir -p "$fake" || exit 1
  cat > "$fake/sudo" <<'SH'
#!/bin/sh
printf 'SUDO_LINE_1\n'
sleep 0.2
exec "$@"
SH
  chmod +x "$fake/sudo" || exit 1
  SUDO="$fake/sudo"
  out="$(pkg_run "sudo test" 10 sh -c 'printf "SUDO_LINE_2\n"')" || exit 1
  [[ "$out" == *'SUDO_LINE_1'* && "$out" == *'SUDO_LINE_2'* ]] || exit 1
  OUT="$(mktemp -d "$scratch/notmo-XXXXXX")" || exit 1
  STDBUF_OK=0
  command() { [[ "$1" == -v && "$2" == timeout ]] && return 1; builtin command "$@"; }
  : > "$OUT/notmo.txt"
  run_job notmo 'Без timeout' 5 'echo NOTMO_OK' "$OUT/notmo.txt" &&
    grep -qxF NOTMO_OK "$OUT/notmo.txt"
) || die "pkg_run с SUDO или run_job без timeout не сработали."
# Ctrl+C внутри main(): cleanup_all должен удалить пустой лог прерванного теста.
cat > "$scratch/main-int.sh" <<'SH'
source ./scriptest.sh
sysctl_read() { echo bbr; }
install_deps() { :; }
curl() { echo 203.0.113.1; }
run_test_by_id() { run_test sysbench 'sysbench' 30 'echo $$ > "$SMOKE_DIR/main-ready"; exec sleep 30'; }
main --no-png --only sysbench --workdir "$SMOKE_DIR/main-int-out"
SH
(
  for ((i=0; i<400; i++)); do [[ ! -s "$scratch/main-ready" ]] || break; sleep .05; done
  printf '\003'
  sleep 1
) | timeout 20 script -qec 'bash "$TMPDIR/main-int.sh"' /dev/null > "$scratch/main-int.log"
[[ $? == 130 && -s "$scratch/main-ready" && ! -e "$scratch/main-int-out/sysbench.txt" ]] ||
  die "Ctrl+C через main() оставил пустой лог теста."
if [[ -n "${GITHUB_ACTIONS:-}" && -z "${SCRIPTEST_RENDER:-}" && -z "$RENDER_DIR" ]]; then
  die "CI не скачал рендерер."
fi
printf 'same\n' > "$scratch/same.txt"
render_image "$scratch/same.txt" "$scratch/same.png" || die "Рендерер не нарисовал контрольный PNG."
(
  # BusyBox-режим make_zip: без unzip -Z1 и без ln -T.
  parent="$(mktemp -d "$scratch/bbzip-XXXXXX")" || exit 1
  OUT="$parent/out"
  mkdir -p "$OUT" || exit 1
  cp "$scratch/same.png" "$OUT/sysinfo.png" || exit 1
  echo log > "$OUT/sysinfo.txt"
  REPORT_IMAGES=(sysinfo.png)
  REPORT_LOGS=(sysinfo.txt)
  OUT_CREATED=1
  fake="$scratch/fakebb"
  mkdir -p "$fake" || exit 1
  real_unzip="$(command -v unzip)"
  real_ln="$(command -v ln)"
  cat > "$fake/unzip" <<SH
#!/bin/sh
for a in "\$@"; do [ "\$a" = -Z1 ] && exit 2; done
exec "$real_unzip" "\$@"
SH
  cat > "$fake/ln" <<SH
#!/bin/sh
for a in "\$@"; do [ "\$a" = -T ] && exit 2; done
exec "$real_ln" "\$@"
SH
  chmod +x "$fake/unzip" "$fake/ln" || exit 1
  zip_bb="$(PATH="$fake:$PATH" make_zip)" && [ -f "$parent/report.zip" ] && [ ! -e "$OUT" ] &&
    grep -qF 'Скрипт успешно завершен через ' <<< "$zip_bb" && grep -qF '✓' <<< "$zip_bb"
) || die "make_zip не сработал в режиме BusyBox (без unzip -Z1 и ln -T)."
(
  render_image() { cp "$scratch/same.png" "$2"; }
  ! check_renderer
) || die "Одинаковые PNG без текста прошли проверку."
export REAL_RENDER="$RENDER_BIN"
export RENDER_COUNT="$scratch/render-count"
RENDER_BIN="$scratch/render"
cat > "$RENDER_BIN" <<'SH'
#!/bin/bash
n=0
if [ -f "$RENDER_COUNT" ]; then read -r n < "$RENDER_COUNT"; fi
n=$(( ${n:-0} + 1 )); echo "$n" > "$RENDER_COUNT"
if [ -n "${RENDER_FAIL_FIRST:-}" ] && [ "$n" -le "$RENDER_FAIL_FIRST" ]; then exit 1; fi
if [ -n "${RENDER_FAIL_FILE:-}" ] && [[ "$*" == *"$RENDER_FAIL_FILE"* ]]; then exit 1; fi
exec "$REAL_RENDER" "$@"
SH
chmod +x "$RENDER_BIN"
export RENDER_TIMEOUT=10
# Ретрай: первая попытка рендера падает, вторая должна спасти скриншот.
export RENDER_FAIL_FIRST=1
render_pngs sysinfo.txt
[ -s "$OUT/sysinfo.png" ] || die "Ретрай не спас первую попытку рендера."
grep -qxF "scriptest v$VERSION" "$SYSINFO_FILE" || die "Рендер изменил исходный лог."
cp "$OUT/sysinfo.png" "$scratch/sysinfo.png" || exit 1
VERSION=0.0.0-other render_pngs sysinfo.txt
[ -s "$OUT/sysinfo.png" ] && ! cmp -s "$scratch/sysinfo.png" "$OUT/sysinfo.png" ||
  die "Подпись версии не попала в PNG."
unset RENDER_FAIL_FIRST
THEME=light render_pngs sysinfo.txt
[ -s "$OUT/sysinfo.png" ] && ! cmp -s "$scratch/sysinfo.png" "$OUT/sysinfo.png" ||
  die "Светлая тема не меняет PNG."
THEME=dark
printf 'OS       : Other\n' > "$OUT/font-probe.txt"
render_pngs font-probe.txt
[ -s "$OUT/font-probe.png" ] && ! cmp -s "$scratch/sysinfo.png" "$OUT/font-probe.png" ||
  die "Рендерер не нарисовал текст: PNG с разным текстом совпадают."
rm -f -- "$OUT/font-probe.txt" "$OUT/font-probe.png"
# Стабильная неудача: битый PNG не должен попасть в отчёт, исходник - остаться.
export RENDER_FAIL_FILE=sysinfo.png
render_pngs sysinfo.txt
[ ! -e "$OUT/sysinfo.png" ] || die "Битый PNG попал в отчёт."
[ -s "$OUT/sysinfo.txt" ] || die "После неудачи рендера потерян исходник."
unset RENDER_FAIL_FILE
REPORT_IMAGES=()
# SIGKILL: не пробуем заново и не добавляем в ZIP недописанный PNG.
(
  render_image() {
    printf 'attempt\n' >> "$scratch/kill-attempts"
    printf 'partial PNG' > "$2"
    return 137
  }
  render_pngs sysinfo.txt
  [[ "$(cat "$scratch/kill-attempts")" == attempt && ! -e "$OUT/sysinfo.png" &&
     -s "$OUT/sysinfo.txt" && ${#REPORT_IMAGES[@]} -eq 0 ]]
) || die "Рендер повторился после SIGKILL или испортил отчёт."
render_pngs speed-test.txt speed-test-fallback.txt deadline.txt
for id in speed-test speed-test-fallback deadline; do
  signature="$(od -An -tx1 -N8 "$OUT/$id.png" | tr -d ' \n')"
  [ "$signature" = 89504e470d0a1a0a ] || die "Не создан PNG для $id."
done

make_summary
grep -Fq 'speed-test-fallback.png' "$OUT/summary.md" || die "Скриншот отсутствует в сводке."
echo previous > "$scratch/report.zip"
if make_zip; then die "Неполный ZIP вернул успех."; fi
[ "$(cat "$scratch/report.zip")" = previous ] || die "Старый архив изменён."
[ -e "$OUT" ] || die "При неполном отчёте исходники не должны удаляться."
[ "$(unzip -Z1 "$scratch/report-2.zip" | sort)" = "$(printf '%s\n' speed-test.png speed-test-fallback.png deadline.png | sort)" ] ||
  die "Архив содержит неверный набор файлов."
unzip -tq "$scratch/report-2.zip" || exit 1
(
  OUT="$(mktemp -d "$scratch/mismatch-XXXXXX")" || exit 1
  cp "$scratch/sysinfo.png" "$OUT/wrong.png" || exit 1
  echo log > "$OUT/sample.txt"
  REPORT_IMAGES=(wrong.png)
  REPORT_LOGS=(sample.txt)
  ! make_zip && [[ -s "$OUT/sample.txt" ]]
) || die "ZIP с другим именем PNG привёл к удалению лога."
mv -- "$scratch/sysinfo.png" "$OUT/sysinfo.png" || exit 1
REPORT_IMAGES+=(sysinfo.png)
mkdir "$scratch/report-4.zip" || exit 1
ln -s report-4.zip "$scratch/report-5.zip" || exit 1
make_zip && [ -f "$scratch/report-6.zip" ] && [ ! -e "$OUT" ] &&
  [ ! -e "$scratch/report-4.zip/.images.zip" ] ||
  die "После полного ZIP осталась рабочая папка."
cp "$REAL_RENDER" "$scratch/render-bin" || die "Не удалось скопировать рендерер."
render_dir="$RENDER_DIR"
cleanup_renderer
[[ -z "$render_dir" || ! -e "$render_dir" ]] || die "Временная папка рендерера осталась."

(
  install_deps() { :; }
  setup_workdir() { :; }
  ensure_renderer() { :; }
  render_pngs() { :; }
  run_test_by_id() { :; }
  make_verdict() { :; }
  make_summary() { :; }
  make_zip() { return 1; }
  main --only sysbench </dev/null
)
[[ $? == 1 ]] || die "Ошибка сборки ZIP потерялась при выходе."
(
  install_deps() { :; }
  setup_workdir() {
    SYSINFO_FILE="$OUT/sysinfo.txt"
    echo sample > "$SYSINFO_FILE"
    REPORT_LOGS=(sysinfo.txt)
  }
  run_test_by_id() { RESULTS+=("$1|FAILED|00:00:01"); }
  OUT="$(mktemp -d "$scratch/strict-XXXXXX")" || exit 1
  (main --only sysbench --no-png </dev/null) || exit 1
  (main --only sysbench --no-png --strict </dev/null)
  [[ $? == 1 && -s "$OUT/summary.md" && ! -e "$OUT/summary.png" ]]
) || die "--strict должен вернуть 1 после сохранения отчёта."

# Неинтерактивный режим (--non-interactive / --batch) и сериализованный вывод (--json / --json-out).
(
  ! (main --non-interactive </dev/null 2>/dev/null) || exit 1
  ! (main --json </dev/null >/dev/null 2>&1) || exit 1
  ! (main --only sysbench --json-out "$scratch" </dev/null 2>/dev/null) || exit 1
) || die "--non-interactive / --json / --json-out должны валидировать аргументы."
cat > "$scratch/noninteractive-tty.sh" <<'SH'
source ./scriptest.sh
offer_bbr() { echo "BBR_PROMPT_CALLED" > "$SMOKE_DIR/bbr-called"; return 1; }
install_deps() { :; }
curl() { echo 203.0.113.42; }
run_test_by_id() {
  local log="$OUT/$1.txt"
  printf 'events per second: 4200.50\n' > "$log"
  REPORT_LOGS+=("$1.txt")
  RESULTS+=("$1|OK|00:00:02")
  TESTS_ELAPSED=$((TESTS_ELAPSED + 2))
}
main --non-interactive --no-png --only sysbench --workdir "$SMOKE_DIR/ni-out" --json-out "$SMOKE_DIR/ni.json"
SH
timeout 20 script -qec 'bash "$TMPDIR/noninteractive-tty.sh"' /dev/null > "$scratch/ni-tty.log" ||
  die "--non-interactive завершился с ошибкой в TTY."
[[ ! -e "$scratch/bbr-called" && -s "$scratch/ni.json" ]] ||
  die "--non-interactive вызвал BBR-вопрос или не создал --json-out."
(
  # Чистый JSON в stdout (--json): stdout должен парситься как валидный JSON без мусора,
  # а временная папка — удаляться после выхода; --strict + провал теста всё равно печатает JSON и возвращает 1.
  json_cwd="$scratch/json-cwd"
  mkdir -p "$json_cwd" || exit 1
  cat > "$scratch/json-run.sh" <<SH
source "$PWD/scriptest.sh"
SH
  cat >> "$scratch/json-run.sh" <<'SH'
install_deps() { :; }
curl() { echo 203.0.113.77; }
run_test_by_id() {
  local id="$1" log="$OUT/$1.txt"
  case "$id" in
    sysbench)
      printf 'events per second: 5123.45\n' > "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:04"); TESTS_ELAPSED=$((TESTS_ELAPSED + 4)) ;;
    steal)
      printf '  CPU Steal: 0.25%% · max 0.50%% · норма\n' > "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:05"); TESTS_ELAPSED=$((TESTS_ELAPSED + 5)) ;;
    ram)
      printf '  ▍ read    18250.50 MiB/s\n  ▍ write   14100.25 MiB/s\n' > "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:03"); TESTS_ELAPSED=$((TESTS_ELAPSED + 3)) ;;
    disk)
      printf '  ▍ read        1250.50 MiB/s                  52000 IOPS\n' > "$log"
      printf '  ▍ write        980.25 MiB/s                  48000 IOPS\n' >> "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:06"); TESTS_ELAPSED=$((TESTS_ELAPSED + 6)) ;;
    net-quality)
      printf '  ▍ загрузка   940 мбит/с\n  ▍ отдача     910 мбит/с\n  ▍ буферблоат  +4 мс\n' > "$log"
      printf '  мин. rtt 1.50 мс (Cloudflare) · джиттер 0.30 мс · потери 0.0%% · узлов 14/14\n' >> "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:10"); TESTS_ELAPSED=$((TESTS_ELAPSED + 10)) ;;
    rkn)
      printf 'OK:10  BLOCKED:2  PARTIAL:1  Total:13\n' > "$log"
      REPORT_LOGS+=("$id.txt"); RESULTS+=("$id|OK|00:00:02"); TESTS_ELAPSED=$((TESTS_ELAPSED + 2)) ;;
    *)
      REPORT_LOGS+=("$id.txt"); : > "$log"; RESULTS+=("$id|FAILED|00:00:01"); TESTS_ELAPSED=$((TESTS_ELAPSED + 1)) ;;
  esac
  render_pngs "$id.txt"
}
main "$@"
SH
  # Строгий парсер JSON для проверок: python3 (CI/Linux) или go (минимальные образы без python3).
  if command -v python3 >/dev/null 2>&1; then
    jget() {
      python3 - "$1" "$2" <<'PY'
import json, sys
v = json.load(open(sys.argv[1], encoding="utf-8"))
for p in sys.argv[2].split("."):
    if p == "#": v = len(v)
    elif isinstance(v, list): v = v[int(p)]
    else: v = v[p]
if v is None: print("null")
elif isinstance(v, bool): print("true" if v else "false")
elif isinstance(v, float) and v.is_integer(): print(int(v))
else: print(v)
PY
    }
  elif command -v go >/dev/null 2>&1; then
    cat > "$scratch/jget.go" <<'GO'
package main
import ("encoding/json"; "fmt"; "os"; "strconv"; "strings")
func main() {
  b, err := os.ReadFile(os.Args[1])
  if err != nil { os.Exit(1) }
  var v any
  if err := json.Unmarshal(b, &v); err != nil { os.Exit(1) }
  for _, p := range strings.Split(os.Args[2], ".") {
    switch cur := v.(type) {
    case map[string]any:
      var ok bool; v, ok = cur[p]; if !ok { os.Exit(1) }
    case []any:
      if p == "#" { v = float64(len(cur)); continue }
      i, err := strconv.Atoi(p); if err != nil || i < 0 || i >= len(cur) { os.Exit(1) }
      v = cur[i]
    default: os.Exit(1)
    }
  }
  switch x := v.(type) {
  case nil: fmt.Println("null")
  case bool: fmt.Println(x)
  case float64: fmt.Println(strconv.FormatFloat(x, 'f', -1, 64))
  case string: fmt.Println(x)
  default: os.Exit(1)
  }
}
GO
    go build -o "$scratch/jget" "$scratch/jget.go" || exit 1
    jget() { "$scratch/jget" "$1" "$2"; }
  else
    die "Нужен python3 или go для проверки JSON."
  fi

  ( cd "$json_cwd" && bash "$scratch/json-run.sh" --json --hide-ip --only sysbench,steal,ram,disk,net-quality,rkn --json-out "$scratch/full.json" > "$scratch/stdout.json" 2> "$scratch/stderr.log" ) || exit 1
  cmp -s "$scratch/stdout.json" "$scratch/full.json" || exit 1
  [[ -z "$(ls -A "$json_cwd")" ]] || exit 1
  grep -qF '[scriptest]' "$scratch/stderr.log" || exit 1
  ! grep -qF '203.0.113.77' "$scratch/stdout.json" || exit 1

  f="$scratch/stdout.json"
  [[ "$(jget "$f" schema_version)" == 1 ]] || exit 1
  [[ "$(jget "$f" version)" == "$VERSION" ]] || exit 1
  [[ "$(jget "$f" ok)" == true ]] || exit 1
  [[ "$(jget "$f" tests_ok)" == 6 && "$(jget "$f" tests_total)" == 6 ]] || exit 1
  [[ "$(jget "$f" tests_duration_sec)" == 30 ]] || exit 1
  [[ "$(jget "$f" system.ip)" == '***.***.***.***' ]] || exit 1
  [[ "$(jget "$f" verdict.overall.grade)" == A ]] || exit 1
  [[ "$(jget "$f" verdict.categories.cpu.grade)" == 'A+' ]] || exit 1
  [[ "$(jget "$f" verdict.categories.disk.grade)" == B ]] || exit 1
  [[ "$(jget "$f" verdict.categories.net.grade)" == A ]] || exit 1
  [[ "$(jget "$f" metrics.cpu.sysbench_eps)" == 5123.45 ]] || exit 1
  [[ "$(jget "$f" metrics.cpu.steal_avg_pct)" == 0.25 ]] || exit 1
  [[ "$(jget "$f" metrics.cpu.steal_peak_pct)" == 0.5 ]] || exit 1
  [[ "$(jget "$f" metrics.ram.read_mibs)" == 18250.5 ]] || exit 1
  [[ "$(jget "$f" metrics.ram.write_mibs)" == 14100.25 ]] || exit 1
  [[ "$(jget "$f" metrics.disk.read_iops_4k)" == 52000 ]] || exit 1
  [[ "$(jget "$f" metrics.disk.write_iops_4k)" == 48000 ]] || exit 1
  [[ "$(jget "$f" metrics.disk.read_seq)" == '1250.50 MiB/s' ]] || exit 1
  [[ "$(jget "$f" metrics.net.download_mbps)" == 940 ]] || exit 1
  [[ "$(jget "$f" metrics.net.upload_mbps)" == 910 ]] || exit 1
  [[ "$(jget "$f" metrics.net.bufferbloat_ms)" == 4 ]] || exit 1
  [[ "$(jget "$f" metrics.net.min_rtt_ms)" == 1.5 ]] || exit 1
  [[ "$(jget "$f" metrics.net.min_rtt_node)" == Cloudflare ]] || exit 1
  [[ "$(jget "$f" metrics.net.probes_ok)" == 14 ]] || exit 1
  [[ "$(jget "$f" metrics.rkn.ok)" == 10 && "$(jget "$f" metrics.rkn.blocked)" == 2 && "$(jget "$f" metrics.rkn.partial)" == 1 && "$(jget "$f" metrics.rkn.total)" == 13 ]] || exit 1
  [[ "$(jget "$f" tests.#)" == 6 && "$(jget "$f" tests.0.duration_sec)" == 4 ]] || exit 1
  [[ "$(jget "$f" artifacts.workdir)" == null && "$(jget "$f" artifacts.archive)" == null && "$(jget "$f" artifacts.logs.#)" == 0 ]] || exit 1

  [[ "$(jget "$scratch/ni.json" ok)" == true ]] || exit 1
  [[ "$(jget "$scratch/ni.json" system.ip)" == 203.0.113.42 ]] || exit 1
  [[ "$(jget "$scratch/ni.json" artifacts.workdir)" != null ]] || exit 1
  grep -qF '"summary.md"' "$scratch/ni.json" || exit 1

  # --json + --strict при ошибке теста: код 1 и валидный JSON с ok=false.
  rc=0
  ( cd "$json_cwd" && bash "$scratch/json-run.sh" --json --strict --only sysbench,dpi > "$scratch/fail.json" 2>/dev/null ) || rc=$?
  [[ "$rc" == 1 ]] || exit 1
  [[ "$(jget "$scratch/fail.json" ok)" == false ]] || exit 1
  [[ "$(jget "$scratch/fail.json" tests_ok)" == 1 && "$(jget "$scratch/fail.json" tests_total)" == 2 ]] || exit 1
  [[ "$(jget "$scratch/fail.json" tests.1.id)" == dpi && "$(jget "$scratch/fail.json" tests.1.status)" == FAILED ]] || exit 1

  # --json-out вместе с PNG+ZIP: после упаковки архива и очистки $OUT JSON содержит archive и метрики.
  zip_cwd="$scratch/json-zip-cwd"
  mkdir -p "$zip_cwd" || exit 1
  ( cd "$zip_cwd" && SCRIPTEST_RENDER="$scratch/render-bin" bash "$scratch/json-run.sh" --non-interactive --only sysbench --json-out "$scratch/with-zip.json" >/dev/null 2>&1 ) || exit 1
  [[ "$(jget "$scratch/with-zip.json" ok)" == true ]] || exit 1
  [[ "$(jget "$scratch/with-zip.json" metrics.cpu.sysbench_eps)" == 5123.45 ]] || exit 1
  [[ "$(jget "$scratch/with-zip.json" artifacts.workdir)" == null ]] || exit 1
  [[ "$(jget "$scratch/with-zip.json" artifacts.archive)" == "$zip_cwd/report.zip" && -f "$zip_cwd/report.zip" ]] || exit 1
  grep -qF '"summary.png"' "$scratch/with-zip.json" && grep -qF '"sysbench.png"' "$scratch/with-zip.json" || exit 1

  # Проверка экранирования спецсимволов (кавычки, бэкслеш, таб) в JSON.
  OUT="$scratch/esc-out"
  mkdir -p "$OUT" || exit 1
  SYSINFO_FILE="$OUT/sysinfo.txt"
  printf '  Hostname : host"name\\1\tbox\n' > "$SYSINFO_FILE"
  SELECTED=(sysbench)
  TEST_STATUSES=([sysbench]=OK)
  TESTS_OK=1; TESTS_ELAPSED=1
  write_verdict json > "$scratch/esc.json" || exit 1
  [[ "$(jget "$scratch/esc.json" system.hostname)" == $'host"name\\1\tbox' ]]
) || die "Некорректный JSON-вывод (--json / --json-out)."

SUDO="" # Следующие проверки используют функции-заглушки вместо системных команд.
BBR_CONF="$scratch/bbr.conf"
printf 'cubic\n'    > "$scratch/cc"
printf 'fq_codel\n' > "$scratch/qdisc"
sysctl_read() {
  case "$1" in
    net.ipv4.tcp_congestion_control)           cat "$scratch/cc" ;;
    net.core.default_qdisc)                    cat "$scratch/qdisc" ;;
    net.ipv4.tcp_available_congestion_control) printf '%s\n' 'reno cubic bbr' ;;
    net.ipv6.conf.default.disable_ipv6)        printf '%s\n' 0 ;;
    *) return 1 ;;
  esac
}
sysctl_write() {
  printf '%s\n' "$1" >> "$scratch/sysctl-writes"
  case "$1" in
    net.ipv4.tcp_congestion_control=*) printf '%s\n' "${1#*=}" > "$scratch/cc" ;;
    net.core.default_qdisc=*)          printf '%s\n' "${1#*=}" > "$scratch/qdisc" ;;
  esac
}
systemctl() { printf '%s\n' "$*" >> "$scratch/systemctl-calls"; }
modprobe_load() { return 0; }
default_iface() { return 0; }

offer_bbr <<< n
[ ! -e "$BBR_CONF" ] || die "BBR включён без согласия."
offer_bbr <<< y
grep -qxF 'net.ipv4.tcp_congestion_control=bbr' "$BBR_CONF" || die "BBR не записан в sysctl.d."
grep -qxF 'net.core.default_qdisc=cake' "$BBR_CONF" || die "Cake не записан в sysctl.d."
[ "$(cat "$scratch/cc")" = bbr ] && [ "$(cat "$scratch/qdisc")" = cake ] ||
  die "BBR/Cake не применились."
disable_bbr || die "BBR не выключился."
[ ! -e "$BBR_CONF" ] || die "Конфиг BBR не удалён."
[ "$(cat "$scratch/cc")" = cubic ] && [ "$(cat "$scratch/qdisc")" = fq_codel ] ||
  die "Прежние настройки TCP не вернулись."
(
  BBR_CONF="$scratch/missing/bbr.conf"
  ! enable_bbr && [[ "$(cat "$scratch/cc")" == cubic && "$(cat "$scratch/qdisc")" == fq_codel ]]
) || die "После ошибки сохранения BBR остались изменённые настройки."
(
  sysctl_write() { return 1; }
  ! enable_bbr && [[ ! -e "$BBR_CONF" && "$(cat "$scratch/qdisc")" == fq_codel ]]
) || die "После отказа ядра включить BBR остался конфиг или изменилась очередь."
if SSH_CONNECTION='2001:db8::1 999 2001:db8::2 22' disable_ipv6 <<< y; then
  die "IPv6 отключён внутри IPv6 SSH-сессии."
fi
if SSH_CONNECTION='' SSH_CLIENT='2001:db8::1 999 22' disable_ipv6 <<< y; then
  die "IPv6 отключён внутри IPv6 SSH-сессии (SSH_CLIENT)."
fi
SSH_CONNECTION='192.0.2.1 999 192.0.2.2 22' disable_ipv6 <<< y || die "IPv6 не отключён."
grep -qxF 'net.ipv6.conf.all.disable_ipv6=1' "$scratch/sysctl-writes" || die "Не изменены текущие интерфейсы."
