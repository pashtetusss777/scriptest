#!/usr/bin/env bash
# ============================================================================
#  scriptest — мульти-тест VPS / VDS / Dedicated серверов
#
#  Запуск:
#    bash <(curl -sL https://raw.githubusercontent.com/pashtetusss777/scriptest/main/scriptest.sh)
#
#  Лицензия: MIT
# ============================================================================
set -u
VERSION="0.5.8"

# ----------------------------------------------------------------------------
# Внешний вид
# ----------------------------------------------------------------------------
if [ -t 1 ]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'; C_OK=$'\033[32m'; C_ERR=$'\033[31m'; C_INFO=$'\033[36m'; C_WHITE=$'\033[97m'
else
  C_RESET=''; C_BOLD=''; C_DIM=''; C_OK=''; C_ERR=''; C_INFO=''; C_WHITE=''
fi

info()  { printf '%s\n' "${C_BOLD}[scriptest]${C_RESET} $*"; }
ok()    { printf '%s\n' "${C_BOLD}[scriptest]${C_RESET} ${C_OK}OK${C_RESET} $*"; }
err()   { printf '%s\n' "${C_BOLD}[scriptest]${C_RESET} ${C_ERR}ERROR${C_RESET} $*" >&2; }
warn()  { printf '%s\n' "${C_BOLD}[scriptest]${C_RESET} ${C_INFO}WARN${C_RESET} $*"; }
die()   { err "$*"; exit 1; }
clear_screen() {
  (( NON_INTERACTIVE || JSON_STDOUT )) && return 0
  if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then
    clear 2>/dev/null || true
    printf '\033[3J\033[2J\033[H'
  fi
}

# ----------------------------------------------------------------------------
# Один процесс выводит и строки теста, и таймер, чтобы они не затирали друг друга.
# ----------------------------------------------------------------------------
show_live() {
  local pid="$1" label="$2" frames n cols i=0 start=$SECONDS elapsed dots
  local line pending="" batch done=0 tty=0
  [ -t 1 ] && tty=1
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf-8*|*UTF8*|*utf8*) frames="⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏" ;;
    *)                             frames="|/-\\" ;;
  esac
  n=${#frames}
  cols="${COLUMNS:-}"
  [ -n "$cols" ] || cols="$(tput cols 2>/dev/null || printf 80)"
  case "$cols" in ''|*[!0-9]*) cols=80 ;; esac
  # Оставляем место под спиннер, таймер и «тест выполняется…», чтобы строка
  # не переносилась: иначе \r не сотрёт её хвост.
  if (( cols > 40 )); then label="${label:0:$((cols - 34))}"; else label=""; fi
  while :; do
    # Читаем с текущей позиции в обычном файле. После выхода теста дочитываем
    # хвост, даже если его потомок всё ещё держит stdout открытым.
    kill -0 "$pid" 2>/dev/null || done=1
    # Старые timeout без -k не добивают процесс, который игнорирует TERM.
    if (( ! done && SECONDS - start > $3 + 15 )); then
      kill -KILL -- "-$pid" 2>/dev/null || true
    fi
    batch=""
    while IFS= read -r line; do
      batch+="$pending$line"$'\n'
      pending=""
    done
    pending+="$line"
    if (( done )); then batch+="$pending"; fi
    if (( tty )); then printf '\r\033[2K'; fi
    if [[ -n "$batch" ]]; then
      printf '%s' "$batch" | sanitize_stream
      if (( tty )); then printf '%s' "$C_RESET"; fi
    fi
    (( done )) && return 0
    if (( tty )); then
      elapsed=$((SECONDS - start))
      case $((i % 4)) in
        0) dots="   " ;; 1) dots=".  " ;; 2) dots=".. " ;; 3) dots="..." ;;
      esac
      printf '  %b%s%b %b%s%b  %b%02d:%02d%b  %bтест выполняется%s%b' \
        "${C_WHITE}${C_BOLD}" "${frames:i%n:1}" "${C_RESET}" \
        "${C_BOLD}" "$label" "${C_RESET}" \
        "${C_DIM}" "$((elapsed / 60))" "$((elapsed % 60))" "${C_RESET}" \
        "${C_DIM}" "$dots" "${C_RESET}"
      i=$((i + 1))
    fi
    sleep 0.15
  done
}

# ----------------------------------------------------------------------------
# Настройки по умолчанию (меняются флагами)
# ----------------------------------------------------------------------------
THEME="dark"           # dark | light
HIDE_IP=0              # 1 — скрывать IP-адреса в выводе, логах и PNG
MAKE_PNG=1
MAKE_ZIP=1
STRICT=0
NON_INTERACTIVE=0
JSON_STDOUT=0
JSON_OUT=""
JSON_VERDICT=""
JSON_TMP_OUT=""
QUICK_TESTS="sysbench,steal,ram,net-quality"
TELEGRAM_TESTS="sysbench,ipcheck,ipregion,speed-ru,speed-world,steal,rkn,disk"
TEST_NO=0
TEST_TOTAL=0
ONLY=""                # список id через запятую
SKIP=""                # список id через запятую
OUT=""                 # рабочая папка (задаётся позже)
OUT_CREATED=0
RENDER_BIN=""
RENDER_DIR=""
ACTIVE_LOG=""
ZIP_TMP_DIR=""
RUN_ELAPSED=""
declare -a REPORT_LOGS=() REPORT_IMAGES=() SELECTED=()
TESTS_OK=0

# ----------------------------------------------------------------------------
# Тесты: id|name — description|timeout
# ----------------------------------------------------------------------------
TESTS=(
  "sysbench|sysbench — тест процессора|180"
  "ipcheck|IP Check Place — блокировки IP зарубежными сервисами|360"
  "ipregion|IP Region — регион по IP|120"
  "dpi|CensorCheck — блок по DPI (серверы РФ)|360"
  "insta|Instagram — проверка аудио|300"
  "speed-ru|bench.tlab.pw — скорость к РФ-провайдерам|1500"
  "speed-world|bench.sh — скорость к зарубежным провайдерам|1500"
  "yabs|YABS — диск, сеть iperf3, GeekBench|1800"
  "geocheck|GeoCheck — геолокация IP|300"
  "steal|CPU Steal — время ожидания процессора у гипервизора|15"
  "ram|RAM — чтение и запись памяти|30"
  "net-quality|Network Quality — скорость, пинг, джиттер и потери|120"
  "rkn|censorcheck.tlab.pw — проверка блокировок РКН и ТСПУ|300"
  "disk|Disk — скорость чтения и записи, 4K IOPS|120"
)

# test_field <id> title|tmo — достать поле теста из TESTS
test_field() {
  local t rest
  for t in "${TESTS[@]}"; do
    [ "${t%%|*}" = "$1" ] || continue
    rest="${t#*|}"
    case "$2" in
      title) printf '%s' "${rest%%|*}" ;;
      tmo)   printf '%s' "${rest#*|}" ;;
    esac
    return 0
  done
  return 1
}

# ----------------------------------------------------------------------------
# Флаги
# ----------------------------------------------------------------------------
usage() {
  cat <<EOF
scriptest v$VERSION — мульти-тест VPS / VDS / Dedicated

Использование:
  scriptest.sh [опции]

Опции:
  -a, --all              все основные тесты без быстрых
  -f, --quick            быстрая проверка: $QUICK_TESTS
      --telegram         Telegram-тесты: $TELEGRAM_TESTS
  -o, --only <ids>       только выбранные тесты (через запятую), например: --only sysbench,yabs
  -s, --skip <ids>       пропустить указанные тесты
  -l, --list             показать список тестов и выйти
  -t, --theme <name>     тема скриншотов: dark (по умолчанию) | light
      --hide-ip          режим анонимности: скрыть IP-адреса в логах и PNG
      --non-interactive  без меню, вопросов (BBR/sudo) и очистки экрана (алиас: --batch)
      --json             чистый JSON-отчёт в stdout (логи в stderr, без PNG/ZIP и вопросов)
      --json-out <file>  сохранить JSON-отчёт в файл ('-' — эквивалент --json)
      --no-png           не генерировать скриншоты
      --no-zip           не собирать zip-архив
      --workdir <dir>    рабочая папка для результатов
      --strict           код 1 при ошибке, неполном или пропущенном тесте
      --banner           показать баннер и выйти
  -h, --help             эта справка
  -v, --version          версия

В терминале перед первым прогоном скрипт предложит включить BBR, если он ещё не активен.
EOF
}

parse_flags() {
  # Для флагов с аргументом: без значения при set -u падает "$2": unbound variable.
  need_arg() {
    [ $# -ge 2 ] || { err "Для $1 нужен аргумент."; usage; exit 1; }
  }
  while [ $# -gt 0 ]; do
    case "$1" in
      -a|--all)     ONLY="__all__"; shift ;;
      -f|--quick)   ONLY="$QUICK_TESTS"; shift ;;
      --telegram)   ONLY="$TELEGRAM_TESTS"; shift ;;
      --strict)     STRICT=1; shift ;;
      --banner)     print_banner; exit 0 ;;
      -o|--only)    need_arg "$@"; ONLY="$2"; shift 2 ;;
      -s|--skip)    need_arg "$@"; SKIP="$2"; shift 2 ;;
      -l|--list)    list_tests; exit 0 ;;
      -t|--theme)   need_arg "$@"; THEME="$2"; shift 2 ;;
      --hide-ip|--anon) HIDE_IP=1; shift ;;
      --non-interactive|--batch) NON_INTERACTIVE=1; shift ;;
      --json)       JSON_STDOUT=1; NON_INTERACTIVE=1; MAKE_PNG=0; MAKE_ZIP=0; shift ;;
      --json-out)
        need_arg "$@"
        [ -n "$2" ] || { err "Для $1 нужен путь к файлу."; usage; exit 1; }
        if [[ "$2" == "-" ]]; then
          JSON_STDOUT=1; NON_INTERACTIVE=1; MAKE_PNG=0; MAKE_ZIP=0; JSON_OUT=""
        else
          JSON_OUT="$2"
        fi
        shift 2 ;;
      --no-png)     MAKE_PNG=0; shift ;;
      --no-zip)     MAKE_ZIP=0; shift ;;
      --workdir)    need_arg "$@"; OUT="$2"; shift 2 ;;
      -h|--help)    usage; exit 0 ;;
      -v|--version) echo "scriptest v$VERSION"; exit 0 ;;
      *)            err "Неизвестный флаг: $1"; usage; exit 1 ;;
    esac
  done
}

list_tests() {
  local i=1 t id title tmo
  printf '%s\n' "Доступные тесты:"
  for t in "${TESTS[@]}"; do
    IFS='|' read -r id title tmo <<< "$t"
    printf '  %2d) %-12s %s\n' "$i" "$id" "$title"
    i=$((i+1))
  done
  printf '\n  --all: основные тесты без быстрых\n  --quick: %s\n  --telegram: %s\n' "$QUICK_TESTS" "$TELEGRAM_TESTS"
}

# ----------------------------------------------------------------------------
# Права / окружение
# ----------------------------------------------------------------------------
SUDO=""
setup_privileges() {
  if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
  elif command -v sudo >/dev/null 2>&1; then
    SUDO="sudo"
  else
    warn "Запущено не от root, и sudo не найден. Установка пакетов и настройка BBR/IPv6 будут недоступны."
  fi
}

# sysctl часто лежит в /usr/sbin, которого нет в PATH обычного пользователя,
# а в минимальных образах его может не быть вовсе. Читаем /proc напрямую,
# пишем через sysctl, а если его нет — тоже через /proc.
sysctl_read() {
  cat "/proc/sys/${1//./\/}" 2>/dev/null
}

sysctl_write() {
  local key="${1%%=*}" value="${1#*=}"
  if command -v sysctl >/dev/null 2>&1; then
    $SUDO sysctl -w "$1" >/dev/null 2>&1 && return 0
  fi
  printf '%s\n' "$value" | $SUDO tee "/proc/sys/${key//./\/}" >/dev/null 2>&1
}

modprobe_load() {
  local m
  if command -v modprobe >/dev/null 2>&1; then
    $SUDO modprobe "$1" >/dev/null 2>&1 && return 0
  fi
  for m in /sbin/modprobe /usr/sbin/modprobe; do
    [ -x "$m" ] && $SUDO "$m" "$1" >/dev/null 2>&1 && return 0
  done
  return 1
}

default_iface() {
  local bin="" dev=""
  if command -v ip >/dev/null 2>&1; then bin="ip"
  elif [ -x /usr/sbin/ip ]; then bin="/usr/sbin/ip"
  elif [ -x /sbin/ip ]; then bin="/sbin/ip"
  fi
  [ -n "$bin" ] || return 0
  dev="$("$bin" route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')"
  if [ -z "$dev" ]; then
    dev="$("$bin" -6 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')"
  fi
  [ -z "$dev" ] || printf '%s\n' "$dev"
}

set_qdisc() {
  local dev="$1" q="$2" bin=""
  [ -n "$dev" ] || return 0
  if command -v tc >/dev/null 2>&1; then bin="tc"
  elif [ -x /usr/sbin/tc ]; then bin="/usr/sbin/tc"
  elif [ -x /sbin/tc ]; then bin="/sbin/tc"
  fi
  [ -n "$bin" ] || return 0
  if [[ "$q" == pfifo_fast ]]; then
    # pfifo_fast нельзя задать через replace: возвращается удалением корневой очереди.
    $SUDO "$bin" qdisc del dev "$dev" root >/dev/null 2>&1 || true
    return 0
  fi
  $SUDO "$bin" qdisc replace dev "$dev" root "$q" >/dev/null 2>&1 ||
    warn "Не удалось переключить очередь $dev на $q. Изменено только значение по умолчанию."
}

# BBR + Cake: файл в /etc/sysctl.d применяет systemd-sysctl при каждой загрузке.
BBR_CONF="/etc/sysctl.d/99-scriptest-bbr.conf"

# Значение до включения BBR хранится в первой строке конфига комментарием.
bbr_previous() {
  local key="$1" fallback="$2" value
  value="$($SUDO sed -n "s/^# scriptest: было .*${key}=\([^ ]*\).*/\1/p" "$BBR_CONF" 2>/dev/null | head -1)"
  [ -n "$value" ] || value="$fallback"
  printf '%s\n' "$value"
}

enable_bbr() {
  local cc qdisc note avail target=cake tmp=""
  if ! cc="$(sysctl_read net.ipv4.tcp_congestion_control)" || [ -z "$cc" ]; then
    warn "Не удалось прочитать текущий алгоритм TCP."
    return 1
  fi
  qdisc="$(sysctl_read net.core.default_qdisc)"
  [ -n "$qdisc" ] || { warn "Не удалось прочитать текущую очередь пакетов."; return 1; }

  # BBR и cake обычно модули: без modprobe sysctl их не увидит.
  modprobe_load tcp_bbr || true
  modprobe_load sch_cake || true

  avail="$(sysctl_read net.ipv4.tcp_available_congestion_control)"
  if [ -n "$avail" ] && [[ " $avail " != *" bbr "* ]]; then
    warn "BBR недоступен в этом ядре — настройки не меняю."
    return 1
  fi

  # Исходные значения запоминаем один раз, чтобы повторный запуск их не затёр.
  note="$($SUDO grep -m1 '^# scriptest: было ' "$BBR_CONF" 2>/dev/null || true)"
  [ -n "$note" ] || note="# scriptest: было cc=${cc:-?} qdisc=${qdisc:-?}"

  # До проверки обоих sysctl не трогаем текущий интерфейс и прежний конфиг.
  if ! sysctl_write net.ipv4.tcp_congestion_control=bbr ||
     [ "$(sysctl_read net.ipv4.tcp_congestion_control)" != bbr ]; then
    if [ "$(sysctl_read net.ipv4.tcp_congestion_control)" != "$cc" ]; then
      sysctl_write "net.ipv4.tcp_congestion_control=$cc" || warn "Не удалось вернуть $cc."
    fi
    warn "BBR не включился: проверь поддержку ядра и права."
    return 1
  fi
  if ! sysctl_write net.core.default_qdisc=cake || [ "$(sysctl_read net.core.default_qdisc)" != cake ]; then
    target=fq_codel
    sysctl_write net.core.default_qdisc=fq_codel || true
  fi
  if [ "$(sysctl_read net.core.default_qdisc)" != "$target" ] ||
     ! tmp="$($SUDO mktemp "$BBR_CONF.XXXXXX")" ||
     ! printf '%s\nnet.core.default_qdisc=%s\nnet.ipv4.tcp_congestion_control=bbr\n' "$note" "$target" |
       $SUDO tee "$tmp" >/dev/null ||
     ! $SUDO chmod 644 "$tmp" || [ -d "$BBR_CONF" ] || ! $SUDO mv -f -- "$tmp" "$BBR_CONF"; then
    [ -z "${tmp:-}" ] || $SUDO rm -f -- "$tmp"
    sysctl_write "net.core.default_qdisc=$qdisc" || warn "Не удалось вернуть $qdisc."
    sysctl_write "net.ipv4.tcp_congestion_control=$cc" || warn "Не удалось вернуть $cc."
    warn "Не удалось применить и сохранить BBR + $target."
    return 1
  fi
  # Параметры уже применены. Перезапуск sysctl затронул бы и чужие конфиги.
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl enable systemd-sysctl >/dev/null 2>&1 || true
  elif command -v rc-update >/dev/null 2>&1; then
    $SUDO rc-update add sysctl default >/dev/null 2>&1 || true
  fi
  [[ "$target" == cake ]] || warn "Cake недоступен в этом ядре — оставил $target."
  set_qdisc "$(default_iface)" "$target"
  ok "BBR + $target применены и записаны в $BBR_CONF."
}

disable_bbr() {
  local cc qdisc avail now_cc now_qd old_cc old_qd
  old_cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
  old_qd="$(sysctl_read net.core.default_qdisc)"
  [[ -n "$old_cc" && -n "$old_qd" ]] || { warn "Не удалось прочитать текущие настройки TCP."; return 1; }
  cc="$(bbr_previous cc cubic)"
  qdisc="$(bbr_previous qdisc fq_codel)"

  # Если запомненного алгоритма нет в ядре, берём первый доступный.
  avail="$(sysctl_read net.ipv4.tcp_available_congestion_control)"
  if [ -n "$avail" ] && [[ " $avail " != *" $cc "* ]]; then
    cc="${avail%% *}"
  fi

  sysctl_write "net.ipv4.tcp_congestion_control=$cc" || true
  sysctl_write "net.core.default_qdisc=$qdisc" || true

  now_cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
  now_qd="$(sysctl_read net.core.default_qdisc)"
  if [ "$now_cc" = "$cc" ] && [ "$now_qd" = "$qdisc" ] && $SUDO rm -f "$BBR_CONF"; then
    set_qdisc "$(default_iface)" "$qdisc"
    ok "Вернул прежние настройки TCP: $cc / $qdisc."
    return 0
  fi
  sysctl_write "net.ipv4.tcp_congestion_control=$old_cc" || warn "Не удалось вернуть $old_cc."
  sysctl_write "net.core.default_qdisc=$old_qd" || warn "Не удалось вернуть $old_qd."
  warn "Не удалось выключить BBR. Конфиг оставлен в $BBR_CONF."
  return 1
}

disable_ipv6() {
  local peer address previous ssh_who=""
  IFS=' ' read -r peer _ address _ <<< "${SSH_CONNECTION:-${SSH_CLIENT:-}}"
  if [[ -z "$peer" ]]; then
    ssh_who="$(who -m 2>/dev/null || true)"
    [ -n "$ssh_who" ] || ssh_who="$(who -m <&1 2>/dev/null || true)"
  fi
  if [[ "$peer" == *:* || "$address" == *:* || "$ssh_who" == *\(*:*:*\)* ]]; then
    warn "Нельзя отключить IPv6 из обнаруженной IPv6 SSH-сессии."
    return 1
  fi
  warn "Отключение IPv6 может оборвать соединения. Продолжай только при доступе по IPv4 или через консоль."
  confirm "Отключить IPv6 до перезагрузки?" || return 1
  if ! previous="$(sysctl_read net.ipv6.conf.default.disable_ipv6)" ||
     ! sysctl_write net.ipv6.conf.default.disable_ipv6=1; then
    warn "Не удалось отключить IPv6."
    return 1
  fi
  if ! sysctl_write net.ipv6.conf.all.disable_ipv6=1; then
    sysctl_write "net.ipv6.conf.default.disable_ipv6=$previous" ||
      warn "Не удалось вернуть настройку IPv6 по умолчанию."
    warn "Не удалось отключить IPv6 на текущих интерфейсах."
    return 1
  fi
  ok "IPv6 отключён до перезагрузки."
}

# ----------------------------------------------------------------------------
# Пакеты
# ----------------------------------------------------------------------------
detect_pkg() {
  if command -v apt-get >/dev/null 2>&1; then PKG="apt"
  elif command -v dnf >/dev/null 2>&1; then PKG="dnf"
  elif command -v yum >/dev/null 2>&1; then PKG="yum"
  elif command -v pacman >/dev/null 2>&1; then PKG="pacman"
  elif command -v zypper >/dev/null 2>&1; then PKG="zypper"
  elif command -v apk >/dev/null 2>&1; then PKG="apk"
  else PKG=""
  fi
}

PKG_ERR=""

pkg_kill() {
  local sig="$1" p="$2" child=""
  if [ -n "$SUDO" ]; then
    child="$(ps -eo pid=,ppid= 2>/dev/null | awk -v p="$p" '$2 == p { print $1; exit }')"
    [ -n "$child" ] && $SUDO kill "-$sig" "$child" 2>/dev/null || true
  fi
  kill "-$sig" "$p" 2>/dev/null || true
}

pkg_run() {
  local label="$1" limit="$2"; shift 2
  local log rc=0 pid start=$SECONDS elapsed i=0 frames n tty=0 cols
  local line pending="" batch done=0
  local -a cmd=("$@")
  PKG_ERR=""
  log="$(mktemp)" || return 1
  : > "$log" || { rm -f -- "$log"; return 1; }
  if [ -z "$SUDO" ] && stdbuf_ok; then
    cmd=(stdbuf -oL -eL "${cmd[@]}")
  fi
  if command -v timeout >/dev/null 2>&1; then
    local -a tcmd=(timeout)
    if timeout_has_k; then tcmd+=(-k 10); fi
    if timeout_has_fg; then tcmd+=(--foreground); fi
    cmd=("${tcmd[@]}" "$limit" "${cmd[@]}")
  fi
  # Ставим sudo снаружи timeout, чтобы timeout от root мог убить apt/dnf.
  if [ -n "$SUDO" ]; then
    if (( NON_INTERACTIVE )); then
      cmd=("$SUDO" -n "${cmd[@]}")
    else
      cmd=("$SUDO" "${cmd[@]}")
    fi
  fi
  [ -t 1 ] && tty=1
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf-8*|*UTF8*|*utf8*) frames="⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏" ;;
    *)                             frames="|/-\\" ;;
  esac
  n=${#frames}
  cols="${COLUMNS:-}"
  [ -n "$cols" ] || cols="$(tput cols 2>/dev/null || printf 80)"
  case "$cols" in ''|*[!0-9]*) cols=80 ;; esac
  if (( cols > 24 )); then label="${label:0:$((cols - 16))}"; else label=""; fi
  # Запускаем в подоболочке без exec, чтобы $pid принадлежал текущему пользователю:
  # kill -0 на setuid-sudo от не-root падает с EPERM (в т.ч. при hidepid=2).
  (
    sub_rc=0
    "${cmd[@]}" </dev/null >"$log" 2>&1 || sub_rc=$?
    exit "$sub_rc"
  ) &
  pid=$!
  trap 'pkg_kill TERM "$pid"; sleep 0.2; pkg_kill KILL "$pid"; rm -f -- "$log"; [ -t 1 ] && printf "\r\033[2K"; exit 130' INT TERM
  {
    while :; do
      kill -0 "$pid" 2>/dev/null || done=1
      if (( ! done && SECONDS - start > limit + 15 )); then
        pkg_kill KILL "$pid"
      fi
      batch=""
      while IFS= read -r line; do
        batch+="$pending$line"$'\n'
        pending=""
      done
      pending+="$line"
      if (( done )); then batch+="$pending"; fi
      if (( tty )); then printf '\r\033[2K'; fi
      if [[ -n "$batch" ]]; then
        printf '%s' "$batch" | sanitize_stream
        if (( tty )); then printf '%s' "$C_RESET"; fi
      fi
      (( done )) && break
      if (( tty )); then
        elapsed=$((SECONDS - start))
        printf '  %b%s%b %s  %b%02d:%02d%b' \
          "${C_WHITE}${C_BOLD}" "${frames:i%n:1}" "${C_RESET}" \
          "$label" "${C_DIM}" "$((elapsed / 60))" "$((elapsed % 60))" "${C_RESET}"
        i=$((i + 1))
      fi
      sleep 0.15
    done
  } < "$log"
  wait "$pid" || rc=$?
  trap - INT TERM
  if (( tty )); then printf '\r\033[2K'; fi
  if (( rc != 0 )); then
    PKG_ERR="$(awk '{gsub(/\033\[[0-9;]*m/, "")} NF {last=$0} END {print last}' "$log" 2>/dev/null || true)"
    if (( rc == 124 || rc == 137 || rc == 143 )) && [ -z "$PKG_ERR" ]; then PKG_ERR="таймаут (${limit}с)"; fi
  fi
  rm -f -- "$log"
  return "$rc"
}

dnf_install() {
  local label="$1"; shift
  local -a opts=(-y --setopt=timeout=15 --setopt=skip_if_unavailable=true)
  # На AlmaLinux/Rocky/RHEL 9–10 epel-cisco-openh264 часто недоступен и тормозит dnf.
  if grep -qs '^\[epel-cisco-openh264\]' /etc/yum.repos.d/*.repo 2>/dev/null; then
    opts+=(--disablerepo=epel-cisco-openh264)
  fi
  if pkg_run "$label" 120 "$PKG" install "${opts[@]}" "$@"; then
    return 0
  fi
  # На VPS с битым IPv6 зеркала dnf зависают до таймаута — повторяем по IPv4.
  if [[ "$PKG" == dnf ]]; then
    warn "Сбой $PKG — повторяю по IPv4..."
    pkg_run "$label (IPv4)" 120 "$PKG" install "${opts[@]}" --setopt=ip_resolve=4 "$@" && return 0
  fi
  return 1
}

install_deps() {
  local cmd pkg id need_sysbench=0 os_id=""
  local -a commands=(curl timeout) need=() install=()
  (( MAKE_PNG && MAKE_ZIP )) && commands+=(zip unzip)
  for id in "${SELECTED[@]}"; do
    case "$id" in
      sysbench|ram) command -v sysbench >/dev/null || need_sysbench=1 ;;
      disk) commands+=(fio) ;;
      net-quality) commands+=(ping) ;;
      geocheck) commands+=(tar) ;;
      rkn) commands+=(wget nslookup nc openssl python3 ss) ;;
      ipcheck|ipregion|dpi|insta|speed-*|yabs) commands+=(wget jq bc nc dig ip) ;;
    esac
  done
  for cmd in "${commands[@]}"; do
    if command -v "$cmd" >/dev/null 2>&1; then
      # BusyBox unzip не поддерживает -Z1: на Alpine доставляем Info-ZIP unzip.
      if [[ "$cmd" == unzip ]] && ! unzip -hh 2>&1 | grep -q -- '-Z'; then :; else continue; fi
    fi
    pkg="$cmd"
    case "$cmd:$PKG" in
      timeout:*) pkg=coreutils ;;
      ping:apt) pkg=iputils-ping ;; ping:*) pkg=iputils ;;
      nc:dnf|nc:yum) pkg=nmap-ncat ;; nc:pacman) pkg=openbsd-netcat ;; nc:*) pkg=netcat-openbsd ;;
      dig:apt|nslookup:apt) pkg=dnsutils ;; dig:pacman|nslookup:pacman) pkg=bind ;;
      dig:apk|nslookup:apk) pkg=bind-tools ;; dig:*|nslookup:*) pkg=bind-utils ;;
      ip:dnf|ip:yum|ss:dnf|ss:yum) pkg=iproute ;; ip:*|ss:*) pkg=iproute2 ;;
      python3:pacman) pkg=python ;;
    esac
    [[ " ${need[*]:-} " == *" $pkg "* ]] || need+=("$pkg")
  done
  [[ "$PKG" == pacman ]] && need_sysbench=0
  (( ${#need[@]} || need_sysbench )) || return 0
  case "$PKG" in
    apt|dnf|yum|pacman|zypper|apk) ;;
    *) warn "Пакетный менеджер не определён."; return 0 ;;
  esac
  if [ -n "$SUDO" ]; then
    if (( NON_INTERACTIVE )); then
      if ! $SUDO -nv 2>/dev/null; then
        warn "Нет беспарольного sudo — пропускаю установку пакетов."
        return 0
      fi
    elif ! $SUDO -v; then
      warn "Не удалось получить права sudo — пропускаю установку пакетов."
      return 0
    fi
  fi
  case "$PKG" in
    apt) install=(apt-get install -y)
      info "Обновляю индекс пакетов ($PKG)..."
      pkg_run "Обновляю индекс apt" 120 apt-get update -y ||
        warn "Не удалось обновить индекс apt${PKG_ERR:+: $PKG_ERR}." ;;
    dnf|yum) ;;
    pacman)
      # Избегаем частичного обновления (-Sy без -u), если локальная база уже есть.
      if compgen -G '/var/lib/pacman/sync/*.db' >/dev/null 2>&1; then
        install=(pacman -S --noconfirm --needed)
      else
        install=(pacman -Sy --noconfirm --needed)
      fi
      ;;
    zypper) install=(zypper --non-interactive install) ;;
    apk) install=(apk add --no-cache) ;;
  esac
  if (( ${#need[@]} )); then
    info "Устанавливаю зависимости ($PKG): ${need[*]}"
    if [[ "$PKG" == dnf || "$PKG" == yum ]]; then
      dnf_install "Устанавливаю ($PKG): ${need[*]}" "${need[@]}" ||
        warn "Не удалось установить ${need[*]} через $PKG${PKG_ERR:+: $PKG_ERR}."
    else
      pkg_run "Устанавливаю ($PKG): ${need[*]}" 180 "${install[@]}" "${need[@]}" ||
        warn "Не удалось установить часть пакетов через $PKG${PKG_ERR:+: $PKG_ERR}."
    fi
  fi
  if (( need_sysbench )); then
    if [ -n "$SUDO" ]; then
      if (( NON_INTERACTIVE )); then
        $SUDO -nv 2>/dev/null || true
      else
        $SUDO -nv 2>/dev/null || $SUDO -v || true
      fi
    fi
    if [[ "$PKG" == dnf || "$PKG" == yum ]]; then
      os_id="$(. /etc/os-release 2>/dev/null && printf '%s' "${ID:-}")"
      if [[ "$os_id" != fedora ]] && ! rpm -q epel-release >/dev/null 2>&1; then
        info "Подключаю репозиторий EPEL ($PKG) для sysbench..."
        dnf_install "Подключаю EPEL ($PKG)" epel-release ||
          warn "Не удалось подключить EPEL${PKG_ERR:+: $PKG_ERR}."
      fi
      info "Устанавливаю зависимость ($PKG): sysbench"
      dnf_install "Устанавливаю ($PKG): sysbench" sysbench ||
        warn "Не удалось установить sysbench${PKG_ERR:+: $PKG_ERR}."
    else
      info "Устанавливаю зависимость ($PKG): sysbench"
      pkg_run "Устанавливаю ($PKG): sysbench" 180 "${install[@]}" sysbench ||
        warn "Не удалось установить sysbench${PKG_ERR:+: $PKG_ERR}."
    fi
  fi
}

# ----------------------------------------------------------------------------
# Рендерер PNG: один бинарник со встроенным JetBrains Mono
# ----------------------------------------------------------------------------
cleanup_renderer() {
  [ -z "$RENDER_DIR" ] || rm -rf -- "$RENDER_DIR"
  RENDER_DIR=""
  RENDER_BIN=""
}

cleanup_all() {
  [ -z "${ACTIVE_LOG:-}" ] || rm -f -- "$ACTIVE_LOG"
  [ -z "${ZIP_TMP_DIR:-}" ] || rm -rf -- "$ZIP_TMP_DIR"
  [ -z "${JSON_TMP_OUT:-}" ] || rm -rf -- "$JSON_TMP_OUT"
  ACTIVE_LOG=""
  ZIP_TMP_DIR=""
  JSON_TMP_OUT=""
  cleanup_renderer
}

ensure_renderer() {
  (( MAKE_PNG )) || return 0
  if [ -n "$RENDER_BIN" ] && [ -x "$RENDER_BIN" ]; then
    if [ -z "${SCRIPTEST_RENDER:-}" ] || [ "$RENDER_BIN" = "$SCRIPTEST_RENDER" ]; then
      return 0
    fi
  fi
  # Для разработки и CI можно указать уже собранный бинарник.
  if [ -n "${SCRIPTEST_RENDER:-}" ] && [ -x "$SCRIPTEST_RENDER" ]; then
    RENDER_BIN="$SCRIPTEST_RENDER"
    if check_renderer; then ok "Рендерер: $RENDER_BIN"; return 0; fi
    RENDER_BIN=""
    warn "Локальный рендерер не прошёл проверку."
    return 1
  fi
  local os arch asset hash url digest
  os="$(uname -s)"; arch="$(uname -m)"
  case "$os/$arch" in
    Linux/x86_64)
      asset=scriptest-render-linux-amd64
      hash=d13bc37fdf2d2386a3aaca28011f5e232155e5c9757487c7adfe5562154fbdae ;;
    Linux/aarch64|Linux/arm64)
      asset=scriptest-render-linux-arm64
      hash=c51ba29c1a8c61206d7d9535b04322986d8dfeac43f9d0912f65626b727d67d5 ;;
    *) warn "Нет рендерера для $os/$arch. Оставлю текстовые логи."; return 1 ;;
  esac
  RENDER_DIR="$(mktemp -d)" || return 1
  url="https://github.com/pashtetusss777/scriptest/releases/download/renderer-v10/$asset"
  info "Готовлю рендерер ($os/$arch)..."
  if ! curl -fsSL --retry 1 --max-time 120 "$url" -o "$RENDER_DIR/render"; then
    cleanup_renderer
    warn "Не удалось скачать рендерер. Оставлю текстовые логи."
    return 1
  fi
  digest="$(sha256sum < "$RENDER_DIR/render")" || { cleanup_renderer; return 1; }
  if [[ "${digest%% *}" != "$hash" ]]; then
    cleanup_renderer
    warn "Не совпала контрольная сумма рендерера."
    return 1
  fi
  chmod +x "$RENDER_DIR/render" || { cleanup_renderer; return 1; }
  RENDER_BIN="$RENDER_DIR/render"
  if ! check_renderer; then
    cleanup_renderer
    warn "Рендерер не прошёл проверку. Оставлю текстовые логи."
    return 1
  fi
  ok "Рендерер готов (JetBrains Mono внутри)"
}

# ----------------------------------------------------------------------------
# Результаты: папка, метаданные
# ----------------------------------------------------------------------------
SYSINFO_FILE=""

os_name() {
  local name
  name="$(. /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-}")"
  if [ -n "$name" ]; then printf '%s\n' "$name"; else uname -s; fi
}

setup_workdir() {
  JSON_TMP_OUT=""
  if [ -z "$OUT" ]; then
    if (( JSON_STDOUT )); then
      OUT="$(mktemp -d "$PWD/.scriptest-json-XXXXXX" 2>/dev/null || mktemp -d "${TMPDIR:-/tmp}/scriptest-json-XXXXXX")" ||
        die "Не удалось создать временную папку отчёта."
      OUT_CREATED=1
      JSON_TMP_OUT="$OUT"
    else
      OUT="$(mktemp -d "$PWD/scriptest-$(date +%Y%m%d-%H%M%S)-XXXXXX")" ||
        die "Не удалось создать папку отчёта."
      OUT_CREATED=1
    fi
  else
    mkdir -p -- "$OUT" || die "Не удалось создать папку: $OUT"
    OUT="$(cd -- "$OUT" && pwd -P)" || die "Не удалось открыть папку отчёта."
    (shopt -s dotglob nullglob; files=("$OUT"/*); ((${#files[@]} == 0))) ||
      die "Укажи пустую папку для отчёта: $OUT"
  fi
  [ -n "${JSON_TMP_OUT:-}" ] || info "Результаты: $OUT"

  # sysinfo.txt — шапка для summary и скриншотов
  SYSINFO_FILE="$OUT/sysinfo.txt"
  REPORT_LOGS=(sysinfo.txt)
  local os_pretty cpu_model cores ram_gb disk ip virt kernel
  os_pretty="$(os_name)"
  cpu_model="$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2 | sed 's/^ *//' || true)"
  [ -n "$cpu_model" ] || cpu_model="$(uname -m)"
  cores="$(nproc 2>/dev/null || echo '?')"
  ram_gb="$(LC_ALL=C awk '$1 == "MemTotal:" { printf "%.1f", $2 / 1048576; exit }' /proc/meminfo 2>/dev/null)"
  if [ -n "$ram_gb" ]; then
    ram_gb="${ram_gb%.0}"
  elif command -v free >/dev/null 2>&1; then
    ram_gb="$(free -b 2>/dev/null | LC_ALL=C awk '/Mem:/{printf "%.1f", $2 / 1073741824; exit}')"
    ram_gb="${ram_gb%.0}"
  fi
  [ -n "$ram_gb" ] || ram_gb="?"
  disk="$(df -Ph / 2>/dev/null | awk 'NR==2{print $2}')"
  [ -n "$disk" ] || disk="?"
  if (( HIDE_IP )); then
    ip="***.***.***.***"
  else
    ip="$(curl -4 -fs --connect-timeout 3 --max-time 5 https://ifconfig.me 2>/dev/null ||
          curl -4 -fs --connect-timeout 3 --max-time 5 https://api.ipify.org 2>/dev/null ||
          curl -fs --connect-timeout 3 --max-time 5 https://ifconfig.me 2>/dev/null || echo 'unknown')"
  fi
  kernel="$(uname -r)"
  virt="$(systemd-detect-virt 2>/dev/null)" || true
  [ -n "$virt" ] || virt="?"

  local host tcp_cc date_utc arch_tag
  host="$(hostname 2>/dev/null || echo '?')"
  tcp_cc="$(sysctl_read net.ipv4.tcp_congestion_control || echo '?')"
  date_utc="$(date -u '+%Y-%m-%d %H:%M UTC')"
  arch_tag="$(uname -m 2>/dev/null || echo '?') · $(uname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')"

  write_sysinfo "$host" "$ip" "$os_pretty" "$kernel" "$virt" "$cpu_model ($cores vCPU)" "${ram_gb} GB" "$disk" "$tcp_cc" "$date_utc" "$arch_tag" \
    > "$SYSINFO_FILE" || die "Не удалось записать $SYSINFO_FILE"

  cat "$SYSINFO_FILE"
}

write_sysinfo() {
  local host="$1" ip="$2" os_pretty="$3" kernel="$4" virt="$5" cpu="$6" ram="$7" disk="$8" tcp_cc="$9" date_utc="${10}" arch_tag="${11}"
  LC_ALL=C awk \
    -v ver="$VERSION" -v theme="${THEME:-dark}" \
    -v host="$host" -v ip="$ip" -v os="$os_pretty" -v kern="$kernel" -v virt="$virt" \
    -v cpu="$cpu" -v ram="$ram" -v disk="$disk" -v tcp="$tcp_cc" -v dt="$date_utc" -v arch="$arch_tag" '
    function c(s, k) { return k != "" ? "\033[" k "m" s "\033[0m" : s }
    function rep(ch, n,   s, j) { s=""; for(j=0;j<n;j++) s=s ch; return s }
    function vislen(s,   t) {
      t = s; gsub(/\033\[[0-9;]*m/, "", t); gsub(/[\200-\277]/, "", t); return length(t)
    }
    function row(ico, ic, key, val, vc) {
      printf "  %s %s %s\n", c(ico, ic), c(sprintf("%-8s :", key), dim), c(val, vc)
    }
    BEGIN {
      W = 68
      if (theme == "light") {
        acc="1;38;2;73;86;177"; hi="1;38;2;31;35;40"; txt="38;2;31;35;40"; dim="38;2;108;116;130"
        rule="38;2;204;208;218"; cyan="38;2;14;116;144"; okC="38;2;22;138;66"
        viol="38;2;109;40;217"; teal="38;2;15;118;110"; warn="38;2;176;92;14"
      } else {
        acc="1;38;2;147;169;255"; hi="1;38;2;236;240;246"; txt="38;2;214;218;226"; dim="38;2;140;150;172"
        rule="38;2;64;70;86"; cyan="38;2;86;206;232"; okC="38;2;92;224;125"
        viol="38;2;196;156;255"; teal="38;2;86;220;186"; warn="38;2;242;190;76"
      }
      print "scriptest v" ver
      hdrL = c("[scriptest]", acc) " " c("//", dim) " " c("система", hi)
      hdrR = c(arch, dim)
      gap = W - vislen(hdrL) - vislen(hdrR); if (gap < 2) gap = 2
      print "  " hdrL rep(" ", gap) hdrR
      print "  " c(rep("━", 14), acc) c(rep("─", W - 14), rule)
      print ""
      row("🖥", acc,  "Hostname", host, hi)
      row("🌐", cyan, "IP",       ip,   hi)
      row("🐧", okC,  "OS",       os,   txt)
      row("⚙",  viol, "Kernel",   kern, txt)
      row("📦", teal, "Virt",     virt, txt)
      row("🔲", cyan, "CPU",      cpu,  hi)
      row("📟", viol, "RAM",      ram,  hi)
      row("💾", warn, "Disk /",   disk, hi)
      row("📡", okC,  "TCP CC",   tcp,  txt)
      row("🕒", dim,  "Date",     dt,   dim)
    }'
}

# ----------------------------------------------------------------------------
# Запуск тестов
# ----------------------------------------------------------------------------
declare -a RESULTS=()
declare -A TEST_STATUSES=()
TESTS_ELAPSED=0

# Оставляем в потоке ANSI-цвета (включая truecolor и фоны — рендерер их
# понимает) и стили. Выбрасываем курсорные CSI, OSC и прочие C0: они ломают
# конвертацию в PNG и не несут информации для отчёта.
sanitize_stream() {
  # C0-символы (кроме \n, \t и ESC=033) убирает tr: не полагаемся на то,
  # понимает ли awk \r, \010 и прочие escape в регулярках (у mawk с этим беда).
  tr -d '\000-\006\013\014\016-\032\034-\037\177' |
  awk -v hide_ip="${HIDE_IP:-0}" '
  BEGIN {
    esc = sprintf("%c", 27); cr = sprintf("%c", 13); bs = sprintf("%c", 8)
    nb = 0; cur = ""
  }
  function mask_ipv4(s,   out, tok, head, full, pre, post, a, ok, j, n) {
    out = ""
    while (match(s, /[0-9]+\.[0-9]+\.[0-9]+\.([0-9]+|\*)/)) {
      tok = substr(s, RSTART, RLENGTH)
      head = substr(s, 1, RSTART - 1)
      full = out head
      pre = (length(full) > 0 ? substr(full, length(full), 1) : "")
      post = substr(s, RSTART + RLENGTH, 1)
      ok = (pre !~ /[0-9.]/ && post !~ /[0-9.]/)
      if (ok && tok != "127.0.0.1" && tok != "1.1.1.1" && tok != "8.8.8.8" && tok != "8.8.4.4" && tok != "9.9.9.9") {
        n = split(tok, a, ".")
        if (n == 4) {
          for (j = 1; j <= 3; j++) if (length(a[j]) > 3 || a[j] + 0 > 255) ok = 0
          if (a[4] != "*" && (length(a[4]) > 3 || a[4] + 0 > 255)) ok = 0
        } else ok = 0
      } else ok = 0
      out = full (ok ? "***.***.***.***" : tok)
      s = substr(s, RSTART + RLENGTH)
    }
    return out s
  }
  function mask_ipv6(s,   out, tok, head, full, pre, post, a, n, j, ok, colons, hasHex) {
    out = ""
    while (match(s, /[0-9a-fA-F:]+(\*)?/)) {
      tok = substr(s, RSTART, RLENGTH)
      head = substr(s, 1, RSTART - 1)
      full = out head
      pre = (length(full) > 0 ? substr(full, length(full), 1) : "")
      if (pre == "m" && full ~ /\033\[[0-9;]*m$/) pre = ""
      post = substr(s, RSTART + RLENGTH, 1)
      ok = 0
      if (index(tok, ":") > 0 && pre !~ /[0-9a-zA-Z.:]/ && post !~ /[0-9a-zA-Z.:]/ && tok != "::1" && tok != "::") {
        hasHex = (tok ~ /[0-9a-fA-F]/)
        colons = gsub(/:/, ":", tok)
        if (hasHex && (index(tok, "::") > 0 || colons >= 3)) {
          n = split(tok, a, ":")
          ok = 1
          for (j = 1; j <= n; j++) {
            if (length(a[j]) > 4 && a[j] != "*") ok = 0
          }
        }
      }
      out = full (ok ? "****::****" : tok)
      s = substr(s, RSTART + RLENGTH)
    }
    return out s
  }
  # Удаляет один видимый UTF-8 символ в конце строки, сохраняя хвостовые SGR-коды.
  function drop_char(s,   tail, i, b) {
    tail = ""
    while (match(s, /\033\[[0-9;]*m$/)) {
      tail = substr(s, RSTART) tail
      s = substr(s, 1, RSTART - 1)
    }
    i = length(s)
    while (i > 0) { b = substr(s, i, 1); if (b < "\200" || b > "\277") break; i-- }
    if (i > 0) i--
    return substr(s, 1, i) tail
  }
  # Текст в текущую строку; backspace удаляет предыдущий символ (с учётом UTF-8 и SGR).
  function put(s,   p) {
    # CR возвращает курсор в начало строки: остаётся только последний кадр.
    while ((p = index(s, cr)) > 0) { cur = ""; s = substr(s, p + 1) }
    while ((p = index(s, bs)) > 0) {
      if (p > 1) {
        s = drop_char(substr(s, 1, p - 1)) substr(s, p + 1)
      } else {
        cur = drop_char(cur)
        s = substr(s, 2)
      }
    }
    cur = cur s
  }
  # Скрипты рисуют баннеры/прогресс, а затем стирают их курсором вверх.
  # Без этого реклама IPQuality остаётся в логе и портит скриншот.
  function cursor_up(n) {
    if (n <= 0) return
    if (cur != "") { cur = ""; n-- }
    nb -= n
    if (nb < 0) nb = 0
  }
  {
    line = $0
    # Завершающие CR — перевод строки, а не новый кадр.
    while (substr(line, length(line), 1) == cr) line = substr(line, 1, length(line) - 1)
    while (line != "") {
      e = index(line, esc)
      if (!e) { put(line); break }
      if (e > 1) put(substr(line, 1, e - 1))
      rest = substr(line, e + 1)
      kind = substr(rest, 1, 1)
      if (kind == "[") {
        body = substr(rest, 2); L = length(body); k = 1
        while (k <= L) { ch = substr(body, k, 1); if (ch >= "@" && ch <= "~") break; k++ }
        if (k > L) break
        params = substr(body, 1, k - 1); final = substr(body, k, 1)
        line = substr(body, k + 1)
        if (final == "m") {
          if (params == "") params = "0"
          if (params ~ /^[0-9;]+$/ && length(params) <= 60) put(esc "[" params "m")
          else put(esc "[0m")
        } else if (final == "A") {
          cursor_up(params == "" ? 1 : params + 0)
        } else if (final == "K") {
          if (params == "1" || params == "2") cur = ""
        }
        # прочие CSI (курсоры, режимы, очистка экрана) выбрасываем
      } else if (kind == "]") {
        # OSC (заголовок окна и т.п.): глотаем до BEL или ESC-\
        rest = substr(rest, 2)
        bel = index(rest, "\007"); st = index(rest, esc "\\")
        if (bel && (!st || bel < st)) line = substr(rest, bel + 1)
        else if (st) line = substr(rest, st + 2)
        else line = ""
      } else if (kind ~ /^[()*+]$/) {
        # Обозначение кодировки (например ESC ( B из tput sgr0): 3 байта.
        line = substr(rest, 3)
      } else {
        line = substr(rest, 2)
      }
    }
    buf[++nb] = cur
    cur = ""
  }
  END {
    for (i = 1; i <= nb; i++) {
      gsub(/\007/, "", buf[i])
      if (hide_ip) buf[i] = mask_ipv6(mask_ipv4(buf[i]))
      print buf[i]
    }
  }'
}

format_duration() {
  local seconds="$1"
  printf '%02d:%02d:%02d' "$((seconds / 3600))" "$((seconds / 60 % 60))" "$((seconds % 60))"
}

# GNU timeout умеет -k и --foreground, а busybox — не всегда: проверяем отдельно,
# чтобы на Alpine каждый тест не падал мгновенно.
T_K=""
T_FG=""
timeout_has_k() {
  if [ -z "$T_K" ]; then
    if timeout -k 1 1 true 2>/dev/null; then T_K=1; else T_K=0; fi
  fi
  [ "$T_K" = 1 ]
}
timeout_has_fg() {
  if [ -z "$T_FG" ]; then
    if timeout --foreground 1 true 2>/dev/null; then T_FG=1; else T_FG=0; fi
  fi
  [ "$T_FG" = 1 ]
}
timeout_run() {
  local k="$1" limit="$2"; shift 2
  if timeout_has_k; then timeout -k "$k" "$limit" "$@"; else timeout "$limit" "$@"; fi
}

# rust-coreutils stdbuf ставит в LD_PRELOAD несуществующий libstdbuf.so: ld.so
# ругается на каждую команду теста, и ошибки попадают в лог и PNG. Проверяем.
STDBUF_OK=""
stdbuf_ok() {
  if [ -z "$STDBUF_OK" ]; then
    local err=""
    STDBUF_OK=0
    if command -v stdbuf >/dev/null 2>&1; then
      err="$(stdbuf -oL true 2>&1 >/dev/null)" || err=bad
      [ -n "$err" ] || STDBUF_OK=1
    fi
  fi
  [ "$STDBUF_OK" = 1 ]
}

# run_job <id> <label> <timeout> <cmd> <log>
# Запускает тест в отдельной группе, показывает живой вывод и дописывает
# очищенный вывод в лог. Код возврата — код теста (125 — сбой запуска/лога).
run_job() {
  local id="$1" label="$2" tmo="$3" cmd="$4" log="$5"
  (
    work="$(mktemp -d "$OUT/.bench-$id-XXXXXX")" || exit 125
    trap 'rm -rf -- "$work"' EXIT
    mkdir -p "$work/run" || exit 125
    cd -- "$work/run" || exit 125
    local runner=''
    trap '[[ -z "$runner" ]] || kill -KILL -- "-$runner" 2>/dev/null; wait 2>/dev/null; if [ -t 1 ]; then printf "\r\033[2K\033[0m"; fi; exit 130' INT TERM
    set -m
    # timeout у GNU уводит ребёнка в свою группу (setpgid): --foreground держит
    # его в группе раннера, иначе kill по группе после Ctrl+C его не достанет.
    # Запускаем сам бинарник: фон с функцией-обёрткой сломал бы группу раннера.
    local -a timeout_cmd=()
    if command -v timeout >/dev/null 2>&1; then
      timeout_cmd=(timeout)
      if timeout_has_k; then timeout_cmd+=(-k 15); fi
      if timeout_has_fg; then timeout_cmd+=(--foreground); fi
      timeout_cmd+=("$tmo")
    fi
    if stdbuf_ok; then timeout_cmd+=(stdbuf -oL -eL); fi
    : > "$work/raw" || exit 125
    TMPDIR="$work/run" ${timeout_cmd[@]+"${timeout_cmd[@]}"} bash -o pipefail -c "$cmd" </dev/null > "$work/raw" 2>&1 &
    runner=$!
    set +m
    show_live "$runner" "$label" "$tmo" < "$work/raw"
    wait "$runner"; rc=$?
    # Добиваем оставшихся фоновых потомков независимо от кода выхода.
    kill -KILL -- "-$runner" 2>/dev/null || true
    runner=''
    sanitize_stream < "$work/raw" >> "$log" || exit 125
    exit "$rc"
  )
}

# status_from_rc <rc> <log>
status_from_rc() {
  local rc="$1" log="$2"
  # GNU timeout возвращает 124/137, BusyBox timeout (Alpine) — 143.
  if (( rc == 124 || rc == 137 || rc == 143 )); then printf 'TIMEOUT'
  elif (( rc >= 128 )); then printf 'KILLED'
  elif (( rc != 0 )) || ! awk '{gsub(/\033\[[0-9;]*m/, ""); if (/[^[:space:]]/) {seen=1; exit}} END {exit !seen}' "$log"; then printf 'FAILED'
  else printf 'OK'; fi
}

announce_result() {
  local id="$1" rc="$2" status="$3" duration="$4"
  case "$status" in
    TIMEOUT) warn "Тест '$id' прерван по таймауту ($duration)." ;;
    PARTIAL) warn "Тест '$id' выполнен частично ($duration)." ;;
    KILLED)  warn "Тест '$id' убит сигналом SIG$((rc - 128)) ($duration)." ;;
    FAILED)
      if (( rc != 0 )); then warn "Тест '$id' завершился с ошибкой (код $rc, $duration)."
      else warn "Тест '$id' не выдал результатов ($duration)."; fi ;;
    OK) ok "Тест '$id' завершён ($duration)." ;;
  esac
}

# run_test <id> <title> <timeout> <command>
run_test() {
  local id="$1" title="$2" tmo="$3" cmd="$4"
  local log="$OUT/$id.txt" start duration status rc

  ACTIVE_LOG="$log"
  : > "$log" || die "Не удалось подготовить $log"
  info ">> $title (лимит $(format_duration "$tmo"))"
  start=$SECONDS
  local label="$title"
  if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
    label="[$TEST_NO/$TEST_TOTAL] ${title%% — *}"
  fi
  run_job "$id" "$label" "$tmo" "$cmd" "$log"
  rc=$?
  if (( rc == 130 )); then rm -f -- "$log"; ACTIVE_LOG=""; exit 130; fi
  ACTIVE_LOG=""
  if (( rc == 125 )); then die "Не удалось запустить тест или сохранить вывод в $log"; fi
  local elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + elapsed))
  duration="$(format_duration "$elapsed")"
  status="$(status_from_rc "$rc" "$log")"
  if [[ "$id" == net-quality && "$rc" == 3 ]]; then status=PARTIAL; fi
  announce_result "$id" "$rc" "$status" "$duration"
  printf '\n[scriptest] %s · %s\n' "$status" "$duration" >> "$log" ||
    die "Не удалось дописать $log"
  [[ " ${REPORT_LOGS[*]:-} " == *" $id.txt "* ]] || REPORT_LOGS+=("$id.txt")
  RESULTS+=("$id|$status|$duration")
  render_pngs "$id.txt"
}

# IP Check Place (IPQuality) спамит рекламой и прогресс-баром в stderr: глушим
# его и запускаем отдельно для IPv4 и IPv6, чтобы получить два чистых скриншота.
run_ipcheck() {
  local title="$1" tmo="$2" start=$SECONDS
  local -a logs=() statuses=()
  local -a fams=(v4 v6) flags=(-4 -6) names=(IPv4 IPv6)
  local idx fam flag name log label rc part_start part_elapsed pdur pstatus
  local status duration total_elapsed rem bad_rc=0

  info ">> $title (лимит $(format_duration "$tmo"))"
  for idx in 0 1; do
    fam="${fams[$idx]}"; flag="${flags[$idx]}"; name="${names[$idx]}"
    rem=$(( tmo - (SECONDS - start) ))
    if (( rem < 1 )); then
      warn "IP Check Place: на $name не осталось времени — пропускаю."
      break
    fi
    log="$OUT/ipcheck-$fam.txt"
    ACTIVE_LOG="$log"
    : > "$log" || die "Не удалось подготовить $log"
    label="${title%% — *} — $name"
    if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
      label="[$TEST_NO/$TEST_TOTAL] $label"
    fi
    part_start=$SECONDS
    # Код 60 у curl означает ошибку TLS, у IPQuality — отсутствие IPv6.
    run_job "ipcheck-$fam" "$label" "$rem" \
      "curl -fsSL --connect-timeout 15 --max-time 60 https://ip.check.place > ipcheck.sh || exit 1; bash ipcheck.sh -p -l en $flag 2>/dev/null" "$log"
    rc=$?
    if (( rc == 130 )); then rm -f -- "$log"; ACTIVE_LOG=""; exit 130; fi
    ACTIVE_LOG=""
    if (( rc == 125 )); then die "Не удалось запустить тест или сохранить вывод в $log"; fi
    part_elapsed=$((SECONDS - part_start))
    pdur="$(format_duration "$part_elapsed")"
    if (( rc == 40 || rc == 60 )) || grep -qF "$name is not available!" "$log"; then
      warn "IP Check Place: $name недоступен — скриншот пропущен."
      rm -f -- "$log"
      continue
    fi
    # IPQuality возвращает 1 после успешного отчёта, если проверка не прошла.
    if (( rc == 1 )) && grep -qF 'Thanks for running xy scripts!' "$log"; then
      rc=0
    fi
    if (( rc == 0 )) && ! grep -qF 'IP QUALITY CHECK REPORT' "$log"; then
      rc=1
    fi
    pstatus="$(status_from_rc "$rc" "$log")"
    if [[ "$pstatus" == TIMEOUT ]]; then bad_rc=$rc
    elif [[ "$pstatus" == KILLED && "$bad_rc" -lt 128 ]]; then bad_rc=$rc
    elif [[ "$pstatus" != OK && "$bad_rc" -eq 0 ]]; then bad_rc=$rc; fi
    printf '\n[scriptest] %s · %s\n' "$pstatus" "$pdur" >> "$log" ||
      die "Не удалось дописать $log"
    logs+=("ipcheck-$fam.txt")
    statuses+=("$pstatus")
  done

  total_elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + total_elapsed))
  duration="$(format_duration "$total_elapsed")"
  status=FAILED
  if (( ${#statuses[@]} > 0 )); then
    status=OK
    for pstatus in "${statuses[@]}"; do
      case "$pstatus" in
        OK) ;;
        TIMEOUT) status=TIMEOUT ;;
        KILLED) [[ "$status" == TIMEOUT ]] || status=KILLED ;;
        *) [[ "$status" == TIMEOUT || "$status" == KILLED ]] || status=FAILED ;;
      esac
    done
  fi
  if (( rem < 1 )); then
    [[ "$status" == OK ]] && status=PARTIAL
    (( ${#statuses[@]} )) || status=TIMEOUT
  elif [[ "$status" != OK && " ${statuses[*]:-} " == *" OK "* ]]; then
    status=PARTIAL
  fi
  announce_result ipcheck "$bad_rc" "$status" "$duration"
  RESULTS+=("ipcheck|$status|$duration")
  for log in ${logs[@]+"${logs[@]}"}; do
    [[ " ${REPORT_LOGS[*]:-} " == *" $log "* ]] || REPORT_LOGS+=("$log")
  done
  if (( ${#logs[@]} > 0 )); then render_pngs "${logs[@]}"; fi
}

# GeoCheck печатает длинный отчёт: режем его на 2-3 скриншота по пустым
# строкам между смысловыми блоками, чтобы не рвать таблицы посередине.
write_geocheck_parts() {
  local src="$1" status="$2" duration="$3" part=""
  local -a lines=() cuts=() logs=()
  local total parts p i b target best bestdist lo hi start end n log blanks base
  mapfile -t lines < "$src" || true
  total=${#lines[@]}
  parts=1
  if (( total >= 60 )); then
    parts=$(( (total + 59) / 60 ))
    (( parts < 2 )) && parts=2
    (( parts > 3 )) && parts=3
  fi
  if (( parts > 1 )); then
    blanks="$(grep -n '^[[:space:]]*$' "$src" | cut -d: -f1)"
    for ((p=1; p<parts; p++)); do
      target=$(( total * p / parts ))
      # Не отрезаем почти пустую страницу ради далёкого разделителя.
      lo=$(( target - total / (4 * parts) ))
      hi=$(( target + total / (4 * parts) ))
      (( lo < 1 )) && lo=1
      (( hi > total - 1 )) && hi=$(( total - 1 ))
      best=0
      bestdist=999999
      for b in $blanks; do
        if (( b >= lo && b <= hi )); then
          if (( b > target )); then n=$(( b - target )); else n=$(( target - b )); fi
          if (( n < bestdist )); then bestdist=$n; best=$b; fi
        fi
      done
      if (( best == 0 )); then
        if (( target < lo )); then best=$lo; elif (( target > hi )); then best=$hi; else best=$target; fi
      fi
      cuts+=("$best")
    done
  fi
  start=1
  for ((p=1; p<=parts; p++)); do
    if (( p == parts )); then end=$total; else end=${cuts[p-1]}; fi
    if (( parts == 1 )); then
      base="geocheck.txt"
    else
      base="geocheck-$p.txt"
      part=" · часть $p/$parts"
    fi
    log="$OUT/$base"
    : > "$log" || die "Не удалось подготовить $log"
    if (( end >= start )); then
      for ((i=start; i<=end; i++)); do
        printf '%s\n' "${lines[i-1]}"
      done >> "$log" || die "Не удалось записать $log"
    fi
    printf '\n[scriptest] %s · %s%s\n' "$status" "$duration" "$part" >> "$log" ||
      die "Не удалось дописать $log"
    logs+=("$base")
    start=$(( end + 1 ))
  done
  rm -f -- "$src"
  GEOCHECK_LOGS=("${logs[@]}")
}

run_geocheck() {
  local title="$1" tmo="$2" cmd="$3"
  local full="$OUT/.geocheck-full.txt" start duration status rc elapsed label log
  ACTIVE_LOG="$full"
  : > "$full" || die "Не удалось подготовить $full"
  info ">> $title (лимит $(format_duration "$tmo"))"
  start=$SECONDS
  label="$title"
  if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
    label="[$TEST_NO/$TEST_TOTAL] ${title%% — *}"
  fi
  run_job geocheck "$label" "$tmo" "$cmd" "$full"
  rc=$?
  if (( rc == 130 )); then rm -f -- "$full"; ACTIVE_LOG=""; exit 130; fi
  if (( rc == 125 )); then rm -f -- "$full"; ACTIVE_LOG=""; die "Не удалось запустить тест или сохранить вывод в $full"; fi
  elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + elapsed))
  duration="$(format_duration "$elapsed")"
  status="$(status_from_rc "$rc" "$full")"
  announce_result geocheck "$rc" "$status" "$duration"
  write_geocheck_parts "$full" "$status" "$duration"
  ACTIVE_LOG=""
  for log in ${GEOCHECK_LOGS[@]+"${GEOCHECK_LOGS[@]}"}; do
    [[ " ${REPORT_LOGS[*]:-} " == *" $log "* ]] || REPORT_LOGS+=("$log")
  done
  RESULTS+=("geocheck|$status|$duration")
  render_pngs "${GEOCHECK_LOGS[@]}"
}

# run_speed <id> <title> <timeout> <primary_cmd> <fallback_cmd>
run_speed() {
  local id="$1" title="$2" tmo="$3" primary="$4" fallback="$5"
  run_test "$id" "$title" "$tmo" "$primary"

  if [[ "${RESULTS[${#RESULTS[@]}-1]}" != "$id|OK|"* ]]; then
    warn "Первичный скрипт для '$id' не дал результата — пробую фоллбек."
    run_test "$id-fallback" "Резервный тест — ${title#* — }" "$tmo" "$fallback"
  fi
}

# Эти функции выполняются внутри run_job в отдельной группе процессов.
bench_steal() {
  export LC_ALL=C
  local i theme="${THEME:-dark}"
  {
    for ((i=0; i<=5; i++)); do
      head -n 1 /proc/stat || return 1
      (( i == 5 )) || sleep 1
    done
  } | awk -v theme="$theme" '
    function c(s, k) { return k != "" ? "\033[" k "m" s "\033[0m" : s }
    function vislen(s,   t) {
      t = s; gsub(/\033\[[0-9;]*m/, "", t); gsub(/[\200-\277]/, "", t); return length(t)
    }
    function viscut(s, maxw,   i, L, n, ch, cut) {
      if (vislen(s) <= maxw) return s
      if (maxw <= 1) return "…"
      L = length(s); n = 0; cut = 0
      for (i = 1; i <= L; i++) {
        ch = substr(s, i, 1)
        if (ch < "\200" || ch > "\277") { if (n == maxw - 1) break; n++ }
        cut = i
      }
      return substr(s, 1, cut) "…"
    }
    function rep(ch, n,   s, j) { s=""; for(j=0;j<n;j++) s=s ch; return s }
    function padR(s, w,   d) { d = w - vislen(s); return d > 0 ? s rep(" ", d) : s }
    function padL(s, w,   d) { d = w - vislen(s); return d > 0 ? rep(" ", d) s : s }
    function low(x, a, b, c0, d, e) { return x<=a?6:x<=b?5:x<=c0?4:x<=d?3:x<=e?2:1 }
    function pips(g,   j, out, col) {
      col = (g ? ink[g] : dim); out = ""
      for (j = 1; j <= 6; j++) out = out (j <= g ? c("▪", col) : c("▫", trk))
      return out
    }
    function sColor(pct) { return pct <= 1 ? okC : pct <= 3 ? warnC : badC }
    function bar(pct, scale, len,   fill, j, out, t, r, g, b, col) {
      fill = (scale > 0 ? int((pct / scale) * len + 0.5) : 0)
      if (fill > len) fill = len
      if (pct > 0 && fill == 0) fill = 1
      out = ""
      for (j = 1; j <= len; j++) {
        if (j <= fill) {
          t = (len > 1 ? (j - 1) / (len - 1) : 0)
          if (pct <= 1) {
            r = int(g1r + (g2r - g1r) * t + 0.5)
            g = int(g1g + (g2g - g1g) * t + 0.5)
            b = int(g1b + (g2b - g1b) * t + 0.5)
            col = "38;2;" r ";" g ";" b
          } else if (pct <= 3) {
            r = int(w1r + (w2r - w1r) * t + 0.5)
            g = int(w1g + (w2g - w1g) * t + 0.5)
            b = int(w1b + (w2b - w1b) * t + 0.5)
            col = "38;2;" r ";" g ";" b
          } else {
            r = int(b1r + (b2r - b1r) * t + 0.5)
            g = int(b1g + (b2g - b1g) * t + 0.5)
            b = int(b1b + (b2b - b1b) * t + 0.5)
            col = "38;2;" r ";" g ";" b
          }
          out = out c("▓", col)
        } else {
          out = out c("░", trk)
        }
      }
      return out
    }
    function spark(   j, v, lvl, out) {
      out = ""
      for (j = 1; j <= ns; j++) {
        v = spct[j]
        if (v <= 0.05) lvl = 1
        else if (v <= 0.3) lvl = 2
        else if (v <= 0.8) lvl = 3
        else if (v <= 1.5) lvl = 4
        else if (v <= 3.0) lvl = 5
        else if (v <= 6.0) lvl = 6
        else if (v <= 12.0) lvl = 7
        else lvl = 8
        out = out c(spk[lvl], sColor(v))
      }
      return out
    }
    BEGIN {
      W = 82
      split("▁ ▂ ▃ ▄ ▅ ▆ ▇ █", spk, " ")
      split("F D C B A A+", letter, " ")
      if (theme == "light") {
        acc="1;38;2;73;86;177"; hi="1;38;2;31;35;40"; dim="38;2;108;116;130"
        rule="38;2;204;208;218"; trk="38;2;166;172;186"; cyan="38;2;14;116;144"
        okC="38;2;22;138;66"; warnC="38;2;176;92;14"; badC="38;2;198;36;48"
        ink[6]="38;2;109;40;217"; ink[5]="38;2;22;128;60";  ink[4]="38;2;94;126;28"
        ink[3]="38;2;176;92;14";  ink[2]="38;2;194;65;12";  ink[1]="38;2;185;28;28"
        g1r=14;g1g=148;g1b=116; g2r=22;g2g=163;g2b=74
        w1r=202;w1g=138;w1b=4;  w2r=217;w2g=119;w2b=6
        b1r=220;b1g=78;b1b=38;  b2r=185;b2g=28;b2b=28
      } else {
        acc="1;38;2;147;169;255"; hi="1;38;2;236;240;246"; dim="38;2;140;150;172"
        rule="38;2;64;70;86"; trk="38;2;68;76;94"; cyan="38;2;96;210;224"
        okC="38;2;92;224;125"; warnC="38;2;242;190;76"; badC="38;2;255;107;122"
        ink[6]="38;2;204;164;255"; ink[5]="38;2;92;224;125";  ink[4]="38;2;176;224;84"
        ink[3]="38;2;242;190;76";  ink[2]="38;2;255;138;91";  ink[1]="38;2;255;107;122"
        g1r=56;g1g=189;g1b=248; g2r=74;g2g=222;g2b=128
        w1r=245;w1g=198;w1b=82; w2r=245;w2g=142;w2b=38
        b1r=255;b1g=138;b1b=91; b2r=248;b2g=82;b2b=104
      }
    }
    $1 != "cpu" || NF < 9 { exit 1 }
    {
      # Поля guest уже учтены в user/nice.
      total = 0; for (i = 2; i <= 9; i++) total += $i
      idle = $5; iow = $6; st = $9
      busy = total - idle - iow - st
      if (NR > 1) {
        ds = st - pSt; di = idle - pIdle; dw = iow - pIow; db = busy - pBusy
        if (ds < 0) exit 1
        if (di < 0) di = 0; if (dw < 0) dw = 0; if (db < 0) db = 0
        dt = ds + di + dw + db
        if (dt <= 0) exit 1
        ns++
        spct[ns] = 100 * ds / dt
        bpct[ns] = 100 * db / dt
        wpct[ns] = 100 * dw / dt
        ipct[ns] = 100 * di / dt
        if (ns == 1 || spct[ns] < minSt) minSt = spct[ns]
        if (spct[ns] > peak) peak = spct[ns]
        totTicks += dt; totSt += ds; totBusy += db; totIow += dw; totIdle += di
      }
      pSt = st; pIdle = idle; pIow = iow; pBusy = busy
    }
    END {
      if (NR != 6 || !totTicks || ns != 5) exit 1
      avg = 100 * totSt / totTicks
      busyAvg = 100 * totBusy / totTicks
      iowAvg = 100 * totIow / totTicks
      idleAvg = 100 * totIdle / totTicks
      g = low(avg, 0.5, 1, 3, 5, 10)
      scale = (peak > 45 ? 100 : peak > 14 ? 50 : 15)

      # Фирменная безрамочная шапка scriptest.
      hdrL = c("[scriptest]", acc) " " c("//", dim) " " c("CPU STEAL", hi)
      hdrR = c("ОЦЕНКА ", dim) c(letter[g], "1;" ink[g]) "  " pips(g)
      gap = W - vislen(hdrL) - vislen(hdrR); if (gap < 2) gap = 2
      print "  " hdrL rep(" ", gap) hdrR
      print "  " c(rep("━", 16), acc) c(rep("─", W - 16), rule)
      print ""

      # Ключевые показатели с вертикальным рельсом ▍.
      avgNote = (avg <= 0.5 ? "отлично · гипервизор не мешает" : \
                 avg <= 1.0 ? "норма · признаков оверселла нет" : \
                 avg <= 3.0 ? "умеренное ожидание процессора" : \
                 avg <= 5.0 ? "заметная конкуренция на хосте" : "высокий риск оверселла CPU")
      peakNote = (peak <= 1.0 ? "ровная работа без всплесков" : \
                  peak <= 3.0 ? "небольшие кратковременные пики" : \
                  peak <= 8.0 ? "заметные всплески ожидания" : "сильные просадки по CPU")
      print "  " c("▍", ink[g]) " " padR(c("СРЕДНИЙ STEAL", dim), 14) " " \
        padL(c(sprintf("%.2f%%", avg), "1;" ink[g]), 7) "   " \
        bar(avg, scale, 22) "   " c(viscut(avgNote, 30), dim)
      print "  " c("▍", sColor(peak)) " " padR(c("ПИК (MAX)", dim), 14) " " \
        padL(c(sprintf("%.2f%%", peak), "1;" sColor(peak)), 7) "   " \
        bar(peak, scale, 22) "   " c(viscut(peakNote, 30), dim)
      print "  " c("▍", sColor(minSt)) " " padR(c("МИН / ДИНАМИКА", dim), 14) " " \
        padL(c(sprintf("%.2f%%", minSt), hi), 7) "   " \
        padR(spark(), 22) "   " c("5 замеров · шаг 1 с", dim)
      profTxt = sprintf("busy %.1f%% · iowait %.1f%% · steal %.1f%% · idle %.1f%%", busyAvg, iowAvg, avg, idleAvg)
      print "  " c("▍", cyan) " " padR(c("ПРОФИЛЬ CPU", dim), 14) " " \
        padL(c(sprintf("%.1f%%", busyAvg), hi), 7) "   " c(viscut(profTxt, W - 27), dim)

      print ""
      print "  " c(rep("─", W), rule)
      scaleHdr = sprintf("ШКАЛА STEAL (0–%d%%)", scale)
      print "  " c(padR("СЕК", 4) "  " padL("STEAL", 7) "   " padR(scaleHdr, 38) "   " \
        padL("BUSY", 7) "  " padL("IOWAIT", 7) "  " padL("IDLE", 7), dim)

      for (j = 1; j <= ns; j++) {
        sc = sColor(spct[j])
        wc = (wpct[j] >= 10 ? warnC : dim)
        print "  " c(padR(sprintf("%d с", j), 4), dim) "  " \
          padL(c(sprintf("%.2f%%", spct[j]), "1;" sc), 7) "   " \
          bar(spct[j], scale, 38) "   " \
          padL(c(sprintf("%.1f%%", bpct[j]), bpct[j]>=70 ? warnC : ""), 7) "  " \
          padL(c(sprintf("%.1f%%", wpct[j]), wc), 7) "  " \
          padL(c(sprintf("%.1f%%", ipct[j]), dim), 7)
      }

      print ""
      print "  " c(rep("─", W), rule)
      verdict = (avg <= 1 ? "гипервизор не ограничивает CPU" : avg <= 3 ? "лёгкая конкуренция за CPU" : "признаки оверселла на хосте")
      printf "  %s %s %s %s %s\n", c(sprintf("CPU Steal: %.2f%%", avg), "1;" ink[g]), \
        c("·", dim), c(sprintf("max %.2f%%", peak), hi), c("·", dim), \
        c(verdict " (класс " letter[g] ")", dim)
      print "  " c("/proc/stat · 5 интервалов по 1 с · норма ≤1% · >3% нагрузка соседей", dim)
    }'
}

bench_ram() {
  export LC_ALL=C
  local op theme="${THEME:-dark}" r_rate="" w_rate="" rate
  for op in read write; do
    rate="$(sysbench memory --threads=1 --memory-block-size=32M --memory-total-size=4096G \
      --time=3 --memory-oper="$op" run |
      awk '!ok && /MiB transferred/ && match($0, /[0-9.]+ MiB\/sec/) {
        printf "%.2f\n", substr($0, RSTART, RLENGTH) + 0; ok=1
      } END { if (!ok) exit 1 }')" || { echo "Не удалось измерить $op."; return 1; }
    if [[ "$op" == read ]]; then r_rate="$rate"; else w_rate="$rate"; fi
  done
  awk -v theme="$theme" -v rr="$r_rate" -v ww="$w_rate" '
    function c(s, k) { return k != "" ? "\033[" k "m" s "\033[0m" : s }
    function rep(ch, n,   s, j) { s=""; for(j=0;j<n;j++) s=s ch; return s }
    function bar(val, mx, r1, g1, b1, r2, g2, b2,   len, fill, j, t, r, g, b, out) {
      len = 28
      fill = (mx > 0 ? int((val / mx) * len + 0.5) : 0)
      if (fill > len) fill = len
      if (val > 0 && fill < 1) fill = 1
      out = ""
      for (j = 1; j <= len; j++) {
        if (j <= fill) {
          t = (len > 1 ? (j - 1) / (len - 1) : 0)
          r = int(r1 + (r2 - r1) * t + 0.5)
          g = int(g1 + (g2 - g1) * t + 0.5)
          b = int(b1 + (b2 - b1) * t + 0.5)
          out = out c("▓", "38;2;" r ";" g ";" b)
        } else {
          out = out c("░", trk)
        }
      }
      return out
    }
    BEGIN {
      rr += 0; ww += 0
      if (theme == "light") {
        acc="1;38;2;73;86;177"; hi="1;38;2;31;35;40"; dim="38;2;108;116;130"
        rule="38;2;204;208;218"; trk="38;2;166;172;186"
        rC="38;2;14;116;144"; wC="38;2;109;40;217"
        r1=14;g1=116;b1=144; r2=22;g2=163;b2=74
        u1=109;v1=40;w1=217; u2=14;v2=116;w2=144
      } else {
        acc="1;38;2;147;169;255"; hi="1;38;2;236;240;246"; dim="38;2;140;150;172"
        rule="38;2;64;70;86"; trk="38;2;68;76;94"
        rC="38;2;78;210;228"; wC="38;2;186;148;255"
        r1=56;g1=189;b1=248; r2=74;g2=222;b2=128
        u1=168;v1=85;w1=247; u2=56;v2=189;w2=248
      }
      mx = (rr > ww ? rr : ww)
      if (mx < 10000) mx = 10000
      print "  " c("[scriptest]", acc) " " c("//", dim) " " c("ПАМЯТЬ RAM", hi) rep(" ", 27) c("1 ПОТОК · 32 МиБ", dim)
      print "  " c(rep("━", 14), acc) c(rep("─", 54), rule)
      print ""
      printf "  %s  %-6s  %s   %s\n", c("▍", rC), "read",  c(sprintf("%9.2f MiB/s", rr), hi), bar(rr, mx, r1,g1,b1, r2,g2,b2)
      printf "  %s  %-6s  %s   %s\n", c("▍", wC), "write", c(sprintf("%9.2f MiB/s", ww), hi), bar(ww, mx, u1,v1,w1, u2,v2,w2)
      print ""
      print "  " c(rep("─", 68), rule)
      print "  " c("sysbench · 1 поток · блок 32 МиБ · до 3 с на операцию", dim)
    }'
}

bench_disk() {
  export LC_ALL=C
  # run_job удаляет рабочую папку вместе с файлом, в том числе при прерывании.
  if ! df -Pk . | awk 'NR==2 {ok=($4 >= 524288)} END {exit !ok}'; then
    echo 'Для теста диска нужно минимум 512 МиБ свободного места в папке отчёта.'
    return 1
  fi
  fio --output-format=terse --terse-version=3 --filename=disk.bin --size=256M \
    --ioengine=libaio --direct=1 --iodepth=32 \
    --name=seqwrite --rw=write --bs=1M --end_fsync=1 \
    --name=seqread --stonewall --rw=read --bs=1M \
    --name=mixed --stonewall --rw=randrw --rwmixread=50 --bs=4k --runtime=5 --time_based |
    awk -F';' -v theme="${THEME:-dark}" '
      # fio terse v3: KiB/s и IOPS чтения — поля 7/8, записи — 48/49.
      $1==3 && $5==0 {
        if ($3=="seqwrite") w=$48/1024
        if ($3=="seqread") r=$7/1024
        if ($3=="mixed") { ri=$8+0; wi=$49+0 }
      }
      END {
        if (r<=0 || w<=0 || ri<=0 || wi<=0) {
          print "fio не вернул все результаты. Проверьте поддержку прямого ввода-вывода (O_DIRECT)."
          exit 1
        }
        light=(theme=="light")
        acc=light?"73;86;177":"147;169;255"
        rc=light?"14;116;144":"78;210;228"
        wc=light?"109;40;217":"186;148;255"
        printf "  \033[1;38;2;%sm[scriptest]\033[0m // ДИСК                 fio · Direct I/O · QD32\n\n", acc
        print  "              Последовательно, 1 МиБ     Случайно, 4 КиБ · 50/50"
        printf "  \033[38;2;%sm▍ read \033[0m       %10.2f MiB/s              %9d IOPS\n", rc, r, ri
        printf "  \033[38;2;%sm▍ write\033[0m       %10.2f MiB/s              %9d IOPS\n", wc, w, wi
      }'
}

bench_quality() {
  export LC_ALL=C
  local theme="${THEME:-dark}" start=$SECONDS dir total replies=0 i idx
  local -a mirrors=(
    "CF|Cloudflare|cf-anycast|speed.cloudflare.com|https://speed.cloudflare.com/__down?bytes=25000000|https://speed.cloudflare.com/__up"
    "PL|Варшава|waw-vultr|waw-pl-ping.vultr.com|https://waw-pl-ping.vultr.com/vultr.com.100MB.bin|"
    "DE|Франкфурт|fra-vultr|fra-de-ping.vultr.com|https://fra-de-ping.vultr.com/vultr.com.100MB.bin|"
    "DE|Фалькенштайн|fsn-hetz|fsn1-speed.hetzner.com|https://fsn1-speed.hetzner.com/100MB.bin|"
    "NL|Амстердам|ams-vultr|ams-nl-ping.vultr.com|https://ams-nl-ping.vultr.com/vultr.com.100MB.bin|"
    "FI|Хельсинки|hel-hetz|hel1-speed.hetzner.com|https://hel1-speed.hetzner.com/100MB.bin|"
    "SE|Стокгольм|sto-vultr|sto-se-ping.vultr.com|https://sto-se-ping.vultr.com/vultr.com.100MB.bin|"
    "GB|Лондон|lon-vultr|lon-gb-ping.vultr.com|https://lon-gb-ping.vultr.com/vultr.com.100MB.bin|"
    "RU|СПб|spb-selectel|speedtest.selectel.ru|https://speedtest.selectel.ru/100MB|"
    "RU|Москва|msk-yandex|mirror.yandex.ru|https://mirror.yandex.ru/ubuntu/ls-lR.gz|"
    "US|Нью-Йорк|nyc-vultr|nj-us-ping.vultr.com|https://nj-us-ping.vultr.com/vultr.com.100MB.bin|"
    "US|Ашберн|ash-hetzner|ash-speed.hetzner.com|https://ash-speed.hetzner.com/100MB.bin|"
    "SG|Сингапур|sin-hetzner|sin-speed.hetzner.com|https://sin-speed.hetzner.com/100MB.bin|"
    "JP|Токио|tok-vultr|hnd-jp-ping.vultr.com|https://hnd-jp-ping.vultr.com/vultr.com.100MB.bin|"
  )
  total=${#mirrors[@]}
  dir="$(mktemp -d)" || return 1

  # Определяем поддерживаемые флаги ping один раз (GNU iputils vs BusyBox/Alpine).
  local -a ping_probe=() bloat_ping=()
  if ping -n -c 1 -i 0.25 -W 1 127.0.0.1 >/dev/null 2>&1; then
    ping_probe=(ping -n -c 10 -i 0.25 -W 2)
    bloat_ping=(ping -n -c 12 -i 0.25 -W 1)
  elif ping -n -c 1 -W 1 127.0.0.1 >/dev/null 2>&1; then
    ping_probe=(ping -n -c 5 -W 2)
    bloat_ping=(ping -n -c 4 -W 1)
  else
    ping_probe=(ping -c 5 -W 2)
    bloat_ping=(ping -c 4 -W 1)
  fi

  # Фаза 1: параллельный замер RTT, джиттера, потерь и выборки для спарклайна.
  for ((i=0; i<total; i++)); do
    (
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$i]}"
      raw="$("${ping_probe[@]}" "$host" 2>&1)" || true
      parsed="$(awk '
        /packets transmitted/ {sent=$1; got=$4}
        /bytes from/ && match($0, /time[=<][0-9.]+/) {
          t=substr($0, RSTART+5, RLENGTH-5)+0
          if (n) jitter += (t>last ? t-last : last-t)
          if (!n || t<mn) mn=t
          last=t; sum+=t; n++
          s = (s=="" ? sprintf("%.2f", t) : s "," sprintf("%.2f", t))
        }
        END {
          if (!sent || got<2 || n!=got || got>sent) exit 1
          printf "%.2f\t%.2f\t%.2f\t%.1f\t%s\ticmp\n", sum/n, mn, jitter/(n-1), 100*(sent-got)/sent, s
        }' <<< "$raw")" || parsed=""
      if [ -z "$parsed" ] && command -v curl >/dev/null 2>&1; then
        tlog=""; fails=0; tried=0
        for _ in 1 2 3 4 5 6; do
          tried=$((tried + 1))
          tc="$(curl -sS -o /dev/null --connect-timeout 2 --max-time 2 -w '%{time_namelookup} %{time_connect}' "https://$host/" 2>/dev/null || true)"
          if awk 'NF==2 && $2+0 > 0 && $2+0 >= $1+0 {exit 0} {exit 1}' <<< "$tc"; then
            tlog+="$tc"$'\n'; fails=0
          else
            fails=$((fails + 1))
            (( fails >= 2 )) && break
          fi
        done
        parsed="$(awk -v tried="$tried" '
          NF==2 && $2+0 > 0 && $2+0 >= $1+0 {
            t=($2-$1)*1000
            if (n) jitter += (t>last ? t-last : last-t)
            if (!n || t<mn) mn=t
            last=t; sum+=t; n++
            s = (s=="" ? sprintf("%.2f", t) : s "," sprintf("%.2f", t))
          }
          END {
            if (n<2) exit 1
            printf "%.2f\t%.2f\t%.2f\t%.1f\t%s\ttcp\n", sum/n, mn, jitter/(n-1), 100*(tried-n)/tried, s
          }' <<< "$tlog")" || parsed=""
      fi
      if [ -n "$parsed" ]; then
        printf 'OK\t%d\t%s\n' "$i" "$parsed" > "$dir/p-$i"
      else
        printf 'NA\t%d\n' "$i" > "$dir/p-$i"
      fi
    ) &
  done
  wait

  local -a ok_idx=() na_idx=() ok_avg=() ok_min=() ok_jit=() ok_loss=() ok_samp=() ok_meth=()
  local st r_idx r_avg r_min r_jit r_loss r_samp r_meth
  while IFS=$'\t' read -r st r_idx r_avg r_min r_jit r_loss r_samp r_meth; do
    if [[ "$st" == OK ]]; then
      ok_idx+=("$r_idx"); ok_avg+=("$r_avg"); ok_min+=("$r_min")
      ok_jit+=("$r_jit"); ok_loss+=("$r_loss"); ok_samp+=("$r_samp"); ok_meth+=("$r_meth")
    fi
  done < <(cat "$dir"/p-* 2>/dev/null | awk -F'\t' '$1=="OK"' | LC_ALL=C sort -t$'\t' -k3,3n)
  while IFS=$'\t' read -r st r_idx; do
    [[ "$st" == NA ]] && na_idx+=("$r_idx")
  done < <(cat "$dir"/p-* 2>/dev/null | awk -F'\t' '$1=="NA"')

  replies=${#ok_idx[@]}
  if (( replies == 0 )); then
    rm -rf -- "$dir"
    echo '  Нет ответов ни от одного узла. Проверь DNS, ICMP и доступ в сеть.'
    return 1
  fi

  # Выбираем до 10 узлов для замера скорости: ближайшие + ключевые регионы (CF, RU, US, SG/JP).
  local -a dl_order=()
  local k cc city tag host dl ul have_cf=0 have_ru=0 have_us=0 have_as=0
  for ((k=0; k<replies; k++)); do
    idx="${ok_idx[$k]}"
    IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
    if (( k < 5 )); then
      dl_order+=("$k")
      [[ "$tag" == cf-anycast ]] && have_cf=1
      [[ "$cc" == RU ]] && have_ru=1
      [[ "$cc" == US ]] && have_us=1
      [[ "$cc" == SG || "$cc" == JP ]] && have_as=1
    elif [[ "$tag" == cf-anycast && "$have_cf" -eq 0 ]]; then
      dl_order+=("$k"); have_cf=1
    elif [[ "$cc" == RU && "$have_ru" -eq 0 ]]; then
      dl_order+=("$k"); have_ru=1
    elif [[ "$cc" == US && "$have_us" -eq 0 ]]; then
      dl_order+=("$k"); have_us=1
    elif [[ ( "$cc" == SG || "$cc" == JP ) && "$have_as" -eq 0 ]]; then
      dl_order+=("$k"); have_as=1
    fi
  done
  for ((k=0; k<replies && ${#dl_order[@]}<10; k++)); do
    [[ " ${dl_order[*]} " == *" $k "* ]] || dl_order+=("$k")
  done

  # Фаза 2: многопоточный тест загрузки (4 потока HTTPS) + замер буферблоата под нагрузкой.
  local -a ok_dl=() ok_ul=() ok_err=()
  for ((k=0; k<replies; k++)); do ok_dl+=(""); ok_ul+=(""); ok_err+=(""); done
  local bloat="" bloat_done=0 bloat_host="" bloat_idle="" bloat_pid="" t0 t1 s dl_start=$SECONDS
  if command -v curl >/dev/null 2>&1; then
    for k in "${dl_order[@]}"; do
      (( SECONDS - dl_start >= 28 )) && break
      idx="${ok_idx[$k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      [ -n "$dl" ] || continue
      bloat_pid=""
      if (( ! bloat_done )) && [[ "${ok_meth[$k]}" == icmp ]]; then
        bloat_host="$host"; bloat_idle="${ok_avg[$k]}"
        "${bloat_ping[@]}" "$bloat_host" > "$dir/bloat.ping" 2>&1 &
        bloat_pid=$!
      fi
      read -r t0 _ < /proc/uptime
      local -a pids=()
      for s in 1 2 3 4; do
        curl -sSL -o /dev/null --connect-timeout 2 --max-time 2.5 \
          -w '%{http_code} %{size_download} %{time_starttransfer}\n' \
          "$dl" > "$dir/dl-$s" 2>/dev/null &
        pids+=($!)
      done
      wait "${pids[@]}" 2>/dev/null || true
      read -r t1 _ < /proc/uptime
      if [ -n "$bloat_pid" ]; then
        kill "$bloat_pid" 2>/dev/null || true
        wait "$bloat_pid" 2>/dev/null || true
      fi
      res="$(cat "$dir"/dl-1 "$dir"/dl-2 "$dir"/dl-3 "$dir"/dl-4 2>/dev/null | awk -v t0="$t0" -v t1="$t1" '
        {
          code=$1+0; bytes=$2+0; ttfb=$3+0
          if ((code==200 || code==206) && bytes>0) {
            tot += bytes
            if (ttfb>0 && (!mint || ttfb<mint)) mint=ttfb
          } else if (code>=400 && !err) {
            err = code
          }
        }
        END {
          if (tot >= 65536) {
            wall = t1 - t0
            eff = wall - mint
            if (eff < 0.05) eff = (wall > 0.05 ? wall : 0.05)
            printf "OK\t%.1f\n", (tot * 8.0) / (eff * 1000000.0)
          } else if (err) {
            printf "ERR\tHTTP %d\n", err
          }
        }')"
      rm -f -- "$dir"/dl-*
      if [[ "$res" == OK$'\t'* ]]; then
        ok_dl[$k]="${res#OK$'\t'}"
        if [ -n "$bloat_pid" ] && (( ! bloat_done )); then
          bloat="$(awk -v idle="$bloat_idle" '
            /bytes from/ && match($0, /time[=<][0-9.]+/) {
              sum += substr($0, RSTART+5, RLENGTH-5)+0; n++
            }
            END {
              if (n>=2) { d = sum/n - idle; if (d<0) d=0; printf "%.1f", d }
            }' "$dir/bloat.ping" 2>/dev/null || true)"
          [ -n "$bloat" ] && bloat_done=1
        fi
      elif [[ "$res" == ERR$'\t'* ]]; then
        ok_err[$k]="${res#ERR$'\t'}"
      fi
    done

    # Фаза 3: многопоточный тест отдачи на Cloudflare (4 потока × 16 МиБ, до 3.5 с).
    local cf_k=-1
    for ((k=0; k<replies; k++)); do
      idx="${ok_idx[$k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      if [[ -n "$ul" ]]; then cf_k=$k; break; fi
    done
    if (( cf_k >= 0 && SECONDS - dl_start < 40 )); then
      idx="${ok_idx[$cf_k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      if dd if=/dev/zero of="$dir/up.bin" bs=1048576 count=16 2>/dev/null; then
        read -r t0 _ < /proc/uptime
        local -a up_pids=()
        for s in 1 2 3 4; do
          {
            curl_rc=0
            out_u="$(curl -sS -o /dev/null --connect-timeout 2 --max-time 3.5 -X POST --data-binary "@$dir/up.bin" \
              -w '%{http_code} %{size_upload} %{time_appconnect} %{time_connect}' \
              "$ul" 2>/dev/null)" || curl_rc=$?
            printf '%s %d\n' "$out_u" "$curl_rc" > "$dir/ul-$s"
          } &
          up_pids+=($!)
        done
        wait "${up_pids[@]}" 2>/dev/null || true
        read -r t1 _ < /proc/uptime
        res="$(cat "$dir"/ul-1 "$dir"/ul-2 "$dir"/ul-3 "$dir"/ul-4 2>/dev/null | awk -v t0="$t0" -v t1="$t1" '
          {
            code=$1+0; bytes=$2+0; conn=($3+0 > 0 ? $3+0 : $4+0); crc=$5+0
            # Принимаем завершённый 2xx и активную передачу, оборванную по --max-time (код 28).
            if (bytes>0 && ((crc==0 && code>=200 && code<300) || (crc==28 && code==0 && conn>0))) {
              tot += bytes
              if (conn>0 && (!minc || conn<minc)) minc=conn
            }
          }
          END {
            if (tot >= 65536) {
              wall = t1 - t0
              eff = wall - minc
              if (eff < 0.05) eff = (wall > 0.05 ? wall : 0.05)
              printf "%.1f", (tot * 8.0) / (eff * 1000000.0)
            }
          }')"
        [ -n "$res" ] && ok_ul[$cf_k]="$res"
      fi
    fi
  fi

  # Передаём собранные данные в awk для отрисовки TUI-карточки.
  {
    for ((k=0; k<replies; k++)); do
      idx="${ok_idx[$k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      printf 'OK\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$cc" "$city" "$tag" "${ok_avg[$k]}" "${ok_min[$k]}" "${ok_jit[$k]}" \
        "${ok_loss[$k]}" "${ok_samp[$k]}" "${ok_meth[$k]}" "${ok_dl[$k]}" "${ok_ul[$k]}" "${ok_err[$k]}"
    done
    for idx in ${na_idx[@]+"${na_idx[@]}"}; do
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      printf 'NA\t%s\t%s\t%s\n' "$cc" "$city" "$tag"
    done
  } | awk -F'\t' -v theme="$theme" -v total="$total" -v bloat="$bloat" '
    function color(s, c) { return c != "" ? "\033[" c "m" s "\033[0m" : s }
    function vislen(s,   t) {
      t = s; gsub(/\033\[[0-9;]*m/, "", t); gsub(/[\200-\277]/, "", t); return length(t)
    }
    function viscut(s, maxw,   i, L, n, c, cut) {
      if (vislen(s) <= maxw) return s
      if (maxw <= 1) return "…"
      L = length(s); n = 0; cut = 0
      for (i = 1; i <= L; i++) {
        c = substr(s, i, 1)
        if (c < "\200" || c > "\277") { if (n == maxw - 1) break; n++ }
        cut = i
      }
      return substr(s, 1, cut) "…"
    }
    function rep(ch, n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s ch; return s }
    function padR(s, w,   d) { d = w - vislen(s); return d > 0 ? s rep(" ", d) : s }
    function padL(s, w,   d) { d = w - vislen(s); return d > 0 ? rep(" ", d) s : s }
    function high(x, a, b, c, d, e) { return x>=a?6:x>=b?5:x>=c?4:x>=d?3:x>=e?2:1 }
    function low(x, a, b, c, d, e)  { return x<=a?6:x<=b?5:x<=c?4:x<=d?3:x<=e?2:1 }
    function min(a, b) { return a < b ? a : b }
    function pips(g,   i, out, col) {
      col = (g ? ink[g] : dim)
      out = ""
      for (i = 1; i <= 6; i++) out = out (i <= g ? color("▪", col) : color("▫", track))
      return out
    }
    function bar(pct, mode,   len, filled, i, out, t, r, g, b) {
      len = 22
      if (pct < 0) pct = 0; if (pct > 1) pct = 1
      filled = int(pct * len + 0.5)
      if (pct > 0 && filled < 1) filled = 1
      out = ""
      for (i = 1; i <= len; i++) {
        if (i <= filled) {
          t = (len > 1 ? (i - 1) / (len - 1) : 0)
          if (mode == "dl") {
            r = int(r1dl + (r2dl - r1dl) * t + 0.5)
            g = int(g1dl + (g2dl - g1dl) * t + 0.5)
            b = int(b1dl + (b2dl - b1dl) * t + 0.5)
          } else if (mode == "ul") {
            r = int(r1ul + (r2ul - r1ul) * t + 0.5)
            g = int(g1ul + (g2ul - g1ul) * t + 0.5)
            b = int(b1ul + (b2ul - b1ul) * t + 0.5)
          } else {
            r = int(r1bl + (r2bl - r1bl) * t + 0.5)
            g = int(g1bl + (g2bl - g1bl) * t + 0.5)
            b = int(b1bl + (b2bl - b1bl) * t + 0.5)
          }
          out = out color("▓", "38;2;" r ";" g ";" b)
        } else {
          out = out color("░", track)
        }
      }
      return out
    }
    function spark(csv, mn,   n, a, i, d, lvl, out, ch, col) {
      n = split(csv, a, ",")
      out = ""
      for (i = 1; i <= 10; i++) {
        if (i > n) { out = out " "; continue }
        d = (a[i] + 0) - mn
        if (d < 0) d = 0
        if (d <= 0.5) lvl = 1
        else if (d <= 1.5) lvl = 2
        else if (d <= 3.5) lvl = 3
        else if (d <= 7.0) lvl = 4
        else if (d <= 14.0) lvl = 5
        else if (d <= 25.0) lvl = 6
        else if (d <= 45.0) lvl = 7
        else lvl = 8
        ch = spk[lvl]
        col = (d <= 2.5 ? okC : d <= 14.0 ? warnC : badC)
        out = out color(ch, col)
      }
      return out
    }
    function flagIcon(cc) {
      if (cc == "CF") return "☁"
      if (cc == "PL") return "🇵🇱"
      if (cc == "DE") return "🇩🇪"
      if (cc == "NL") return "🇳🇱"
      if (cc == "FI") return "🇫🇮"
      if (cc == "SE") return "🇸🇪"
      if (cc == "GB") return "🇬🇧"
      if (cc == "RU") return "🇷🇺"
      if (cc == "US") return "🇺🇸"
      if (cc == "SG") return "🇸🇬"
      if (cc == "JP") return "🇯🇵"
      return cc
    }
    function fmtMs(x) {
      if (x < 10) return sprintf("%.1f мс", x)
      return sprintf("%.0f мс", x)
    }
    function fmtJit(x) {
      if (x >= 100) return sprintf("%.0f мс", x)
      return sprintf("%.1f мс", x)
    }
    BEGIN {
      W = 82
      split("▁ ▂ ▃ ▄ ▅ ▆ ▇ █", spk, " ")
      split("F D C B A A+", letter, " ")
      if (theme == "light") {
        acc = "1;38;2;73;86;177"; rule = "38;2;204;208;218"; track = "38;2;166;172;186"
        dim = "38;2;108;116;130"; htitle = "1;38;2;31;35;40"; bright = "1;38;2;31;35;40"
        okC = "38;2;22;138;66"; warnC = "38;2;176;92;14"; badC = "38;2;198;36;48"
        cyanC = "1;38;2;14;116;144"; violC = "1;38;2;109;40;217"; skyC = "1;38;2;29;78;216"
        ink[6]="38;2;109;40;217"; ink[5]="38;2;22;128;60";  ink[4]="38;2;94;126;28"
        ink[3]="38;2;176;92;14";  ink[2]="38;2;194;65;12";  ink[1]="38;2;185;28;28"; ink[0]="38;2;78;94;118"
        r1dl=14; g1dl=116; b1dl=144; r2dl=22; g2dl=163; b2dl=74
        r1ul=109; g1ul=40; b1ul=217; r2ul=14; g2ul=116; b2ul=144
        r1bl=22; g1bl=163; b1bl=74;  r2bl=217; g2bl=119; b2bl=6
      } else {
        acc = "1;38;2;147;169;255"; rule = "38;2;64;70;86"; track = "38;2;68;76;94"
        dim = "38;2;140;150;172"; htitle = "1;38;2;236;240;246"; bright = "1;38;2;238;242;248"
        okC = "38;2;92;224;125"; warnC = "38;2;242;190;76"; badC = "38;2;255;107;122"
        cyanC = "1;38;2;96;210;224"; violC = "1;38;2;196;156;255"; skyC = "1;38;2;120;176;255"
        ink[6]="38;2;204;164;255"; ink[5]="38;2;92;224;125";  ink[4]="38;2;176;224;84"
        ink[3]="38;2;242;190;76";  ink[2]="38;2;255;138;91";  ink[1]="38;2;255;107;122"; ink[0]="38;2;130;154;196"
        r1dl=56; g1dl=189; b1dl=248; r2dl=74; g2dl=222; b2dl=128
        r1ul=168; g1ul=85; b1ul=247; r2ul=56; g2ul=189; b2ul=248
        r1bl=74; g1bl=222; b1bl=128; r2bl=245; g2bl=158; b2bl=11
      }
    }
    $1 == "OK" {
      n++
      cc[n]=$2; city[n]=$3; tag[n]=$4; avg[n]=$5+0; mn[n]=$6+0
      jit[n]=$7+0; loss[n]=$8+0; samp[n]=$9; meth[n]=$10
      dlv[n]=$11; ulv[n]=$12; errv[n]=$13
      if (meth[n] == "tcp") usedTcp = 1
      if (n == 1) { bestRtt = avg[n]; bestCity = city[n] }
      if (n <= 3 && jit[n] > repJit) repJit = jit[n]
      if (jit[n] > maxJit) maxJit = jit[n]
      if (loss[n] > maxLoss) { maxLoss = loss[n]; lossCity = city[n] }
      if (loss[n] >= 2) lossCount++
      if (dlv[n] != "" && dlv[n]+0 > bestDl) { bestDl = dlv[n]+0; bestDlCity = city[n] }
      if (ulv[n] != "" && ulv[n]+0 > bestUl) { bestUl = ulv[n]+0; bestUlTag = city[n] }
      if (errv[n] != "") errs[++ne] = tag[n] ": " errv[n]
    }
    $1 == "NA" {
      na++
      naCity[na] = $3
    }
    END {
      if (n < 3) repJit = maxJit
      qGrade = min(low(maxLoss, 0, 0, 0, 10, 20), low(repJit, 1, 3, 8, 15, 30))
      if (bestDl > 0) {
        spd = (bestUl > 0 ? min(bestDl, bestUl) : bestDl)
        sGrade = high(spd, 2000, 900, 500, 200, 50)
        netG = min(sGrade, qGrade)
      } else {
        netG = qGrade
      }

      # Фирменная безрамочная шапка scriptest (строчный стиль).
      hdrL = color("[scriptest]", acc) " " color("//", dim) " " color("качество сети", htitle)
      hdrR = color("оценка ", dim) color((netG ? letter[netG] : "—"), "1;" ink[netG]) "  " pips(netG)
      gap = W - vislen(hdrL) - vislen(hdrR)
      if (gap < 2) gap = 2
      print "  " hdrL rep(" ", gap) hdrR
      print "  " color(rep("━", 16), acc) color(rep("─", W - 16), rule)
      print ""

      # Блок ключевых показателей с левым цветовым рельсом ▍.
      scaleMbps = (bestDl > 2500 || bestUl > 2500 ? 10000 : bestDl > 1100 || bestUl > 1100 ? 2500 : 1000)
      if (bestDl > 0) {
        dlC = (bestDl >= 500 ? okC : bestDl >= 150 ? cyanC : warnC)
        print "  " color("▍", dlC) " " padR(color("загрузка", dim), 12) \
          padL(color(sprintf("%.0f мбит/с", bestDl), bright), 11) "   " \
          bar(bestDl / scaleMbps, "dl") "   " color(bestDlCity " · лучший узел", dim)
      } else {
        print "  " color("▍", dim) " " padR(color("загрузка", dim), 12) \
          padL(color("—", dim), 11) "   " bar(0, "dl") "   " color("не измерялась", dim)
      }
      if (bestUl > 0) {
        ulC = (bestUl >= 500 ? violC : bestUl >= 150 ? skyC : warnC)
        print "  " color("▍", ulC) " " padR(color("отдача", dim), 12) \
          padL(color(sprintf("%.0f мбит/с", bestUl), bright), 11) "   " \
          bar(bestUl / scaleMbps, "ul") "   " color(bestUlTag " · 4 потока", dim)
      }
      if (bloat != "") {
        bl = bloat + 0
        blG = low(bl, 15, 30, 60, 120, 250)
        blC = (bl <= 30 ? okC : bl <= 80 ? warnC : badC)
        blPct = (bl <= 150 ? bl / 150.0 : 1.0)
        if (blPct < 0.08) blPct = 0.08
        print "  " color("▍", blC) " " padR(color("буферблоат", dim), 12) \
          padL(color(sprintf("+%.0f мс", bl), "1;" blC), 11) "   " \
          bar(blPct, "bl") "   " color("класс " letter[blG] " · под нагрузкой", dim)
      }
      pingDesc = sprintf("%s · джиттер %.2f мс · потери %.1f%% · узлов %d/%d", bestCity, repJit, maxLoss, n, total)
      print "  " color("▍", bestRtt<=40 ? okC : bestRtt<=120 ? warnC : badC) " " padR(color("лучший пинг", dim), 12) \
        padL(color(fmtMs(bestRtt), bright), 11) "   " color(viscut(pingDesc, W - 28), dim)

      print ""
      print "  " color(rep("─", W), rule)
      print "  " color("   " padR("узел", 24) "  " padL("пинг", 8) "  " \
        padR("разброс", 10) "  " padL("джиттер", 7) "  " padL("потери", 6) "  " \
        padL("↓ мбит", 6) "  " padL("↑ мбит", 6), dim)

      for (i = 1; i <= n; i++) {
        nameMax = 23 - vislen(tag[i])
        cityTxt = (nameMax >= 4 ? viscut(city[i], nameMax) : viscut(city[i], 10))
        nodeCol = padR(color(cityTxt, bright) " " color(tag[i], dim), 24)
        rttCol = padL(color(fmtMs(avg[i]), avg[i]<=40?bright:avg[i]<=120?"":dim), 8)
        spkCol = spark(samp[i], mn[i])
        jitCol = padL(color(fmtJit(jit[i]), jit[i]<=3?okC:jit[i]<=15?warnC:badC), 7)
        lossCol = padL(color(sprintf("%.0f%%", loss[i]), loss[i]>0?badC:dim), 6)
        if (dlv[i] != "") {
          v = dlv[i] + 0
          dlCol = padL(color(sprintf("%.0f", v), v>=500?okC:v>=150?bright:warnC), 6)
        } else if (errv[i] != "") {
          dlCol = padL(color("err", badC), 6)
        } else {
          dlCol = padL(color("—", dim), 6)
        }
        if (ulv[i] != "") {
          v = ulv[i] + 0
          ulCol = padL(color(sprintf("%.0f", v), v>=500?okC:v>=150?bright:warnC), 6)
        } else {
          ulCol = padL(color("·", dim), 6)
        }
        print "  " flagIcon(cc[i]) " " nodeCol "  " rttCol "  " spkCol "  " jitCol "  " lossCol "  " dlCol "  " ulCol
      }

      if (na > 0) {
        naStr = ""
        for (i = 1; i <= na && i <= 4; i++) naStr = naStr (naStr ? ", " : "") naCity[i]
        if (na > 4) naStr = naStr " (+" (na - 4) ")"
        print "  " color("недоступны: " naStr, dim)
      }

      print ""
      print "  " color(rep("─", W), rule)
      for (i = 1; i <= ne && i <= 2; i++) {
        print "  " color("! " errs[i], warnC)
      }
      if (lossCount > 0) {
        print "  " color(sprintf("! потери ≥2%% на %d узл. (макс. %.0f%% · %s)", lossCount, maxLoss, lossCity), warnC)
      }
      print "  " sprintf("мин. rtt %.2f мс (%s) · джиттер %.2f мс · потери %.1f%% · узлов %d/%d", \
          bestRtt, bestCity, repJit, maxLoss, n, total)
      print "  " color((usedTcp ? "icmp/tcp" : "icmp 10 пак.") " · 4 потока https · разброс = отклонение от мин. rtt", dim)
    }'
  local awk_rc=$?
  rm -rf -- "$dir"
  (( awk_rc == 0 )) || return "$awk_rc"
  (( replies == total )) || return 3
}

run_test_by_id() {
  local id="$1" title tmo required=""
  title="$(test_field "$id" title)"
  tmo="$(test_field "$id" tmo)"
  case "$id" in
    sysbench|ram) required=sysbench ;;
    disk) required=fio ;;
    net-quality) required=ping ;;
  esac
  if [[ -n "$required" ]] && ! command -v "$required" >/dev/null; then
    warn "$title: пропускаю, нет $required."
    RESULTS+=("$id|SKIPPED|—")
    return 0
  fi
  case "$id" in
    ipcheck)     run_ipcheck "$title" "$tmo" ;;
    # ipregion включает цвета только если stdout — терминал. В логе его нет,
    # поэтому убираем проверку -t 1 прямо в скачиваемом скрипте (NO_COLOR работает).
    ipregion)
      run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://github.com/vernette/ipregion/raw/master/ipregion.sh > ipregion.sh && sed 's/-t 1 \&\& //' ipregion.sh | bash -s --"
      grep -qF $'\033[' "$OUT/$id.txt" ||
        warn "В логе ipregion нет ANSI-цветов — замена '-t 1' могла перестать работать."
      ;;
    dpi)         run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://github.com/vernette/censorcheck/raw/master/censorcheck.sh > dpi.sh && bash dpi.sh --mode dpi" ;;
    insta)       run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://bench.openode.xyz/checker_inst.sh > insta.sh && bash insta.sh" ;;
    speed-ru|speed-world)
      # bench.tlab.pw и speed.tlab.pw ищут Docker/LXC через grep по /proc/1/*
      # без 2>/dev/null (в контейнерах и без root в лог попадает Permission denied)
      # и вызывают clear без проверки TERM.
      local tlab_sed='s#(grep -qa (docker|lxc) /proc/1/cgroup|grep -qa container=lxc /proc/1/environ)(;|$)#\1 2>/dev/null\3#g'
      if [[ "$id" == speed-ru ]]; then
        run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://bench.tlab.pw > speed.sh && sed -E '$tlab_sed' speed.sh > speed.patched && TERM=xterm bash speed.patched"
      else
        run_speed "$id" "$title" "$tmo" \
          "curl -fsSL --connect-timeout 15 --max-time 60 https://bench.sh > speed.sh && TERM=xterm bash speed.sh" \
          "curl -fsSL --connect-timeout 15 --max-time 60 https://speed.tlab.pw > speed.sh && sed -E '$tlab_sed' speed.sh > speed.patched && TERM=xterm bash speed.patched"
      fi
      ;;
    yabs)
      # Geekbench 4 не имеет Linux ARM64-сборки — передаём -4 только на x86_64.
      local yabs_args=""
      [[ "$(uname -m)" == x86_64 ]] && yabs_args="-4"
      run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://yabs.sh > yabs.sh && bash yabs.sh $yabs_args"
      ;;
    geocheck)
      # GeoCheck отключает цвета при записи в файл. В контейнер его лаунчер
      # не передаёт переменные палитры, поэтому запускаем официальный бинарник.
      local palette='15;0'
      [[ "$THEME" == light ]] && palette='0;15'
      run_geocheck "$title" "$tmo" \
        "curl -fsSL --connect-timeout 15 --max-time 60 https://geocheck.ing > geo.sh && CLICOLOR_FORCE=1 COLORTERM=truecolor COLORFGBG='$palette' sh geo.sh --runtime binary"
      ;;
    sysbench)    run_test "$id" "$title" "$tmo" "LC_ALL=C sysbench cpu --threads=1 run" ;;
    steal)       run_test "$id" "$title" "$tmo" "THEME='$THEME'; $(declare -f bench_steal); bench_steal" ;;
    ram)         run_test "$id" "$title" "$tmo" "THEME='$THEME'; $(declare -f bench_ram); bench_ram" ;;
    disk)        run_test "$id" "$title" "$tmo" "THEME='$THEME'; $(declare -f bench_disk); bench_disk" ;;
    net-quality) run_test "$id" "$title" "$tmo" "THEME='$THEME'; $(declare -f bench_quality); bench_quality" ;;
    rkn)         run_test "$id" "$title" "$tmo" "curl -fsSL --connect-timeout 15 --max-time 60 https://censorcheck.tlab.pw > censorcheck.sh && TERM=xterm bash censorcheck.sh" ;;
    *) warn "Неизвестный тест: $id" ;;
  esac
}

select_tests() {
  local -a ids=()
  local t id
  if [ -n "$ONLY" ] && [ "$ONLY" != "__all__" ]; then
    IFS=',' read -r -a ids <<< "$ONLY"
  else
    for t in "${TESTS[@]}"; do
      id="${t%%|*}"
      [[ "$id" == disk ]] && continue  # В основном наборе диск уже проверяет YABS.
      [[ ",$QUICK_TESTS," == *",$id,"* ]] || ids+=("$id")
    done
  fi

  local -a result=()
  for id in "${ids[@]}"; do
    if [ -n "$SKIP" ] && [[ ",$SKIP," == *",$id,"* ]]; then continue; fi
    # без дублей: повтор в --only ломает пары «лог/PNG» и очистку отчёта
    [[ " ${result[*]:-} " == *" $id "* ]] || result+=("$id")
  done
  SELECTED=(${result[@]+"${result[@]}"})
}

# ----------------------------------------------------------------------------
# Скриншоты
# ----------------------------------------------------------------------------
valid_png() {
  [[ -s "$1" && "$(od -An -tx1 -N8 "$1" | tr -d ' \n')" == 89504e470d0a1a0a &&
     "$(tail -c 12 "$1" | od -An -tx1 | tr -d ' \n')" == 0000000049454e44ae426082 ]]
}

check_renderer() {
  # Шрифт встроен в рендерер: рамка с разным текстом не должна совпадать.
  local dir probe a b
  dir="$(mktemp -d)" || return 1
  for probe in AAA WWW; do
    if ! printf '%s\n' "$probe" > "$dir/probe.txt" ||
       ! render_image "$dir/probe.txt" "$dir/$probe.png" >/dev/null 2>&1 ||
       ! valid_png "$dir/$probe.png"; then
      rm -rf -- "$dir"
      return 1
    fi
  done
  a="$(sha256sum < "$dir/AAA.png")" && b="$(sha256sum < "$dir/WWW.png")"
  rm -rf -- "$dir"
  [[ -n "$a" && -n "$b" && "$a" != "$b" ]]
}

render_image() {
  local input="$1" output="$2" available
  [ -x "$RENDER_BIN" ] || return 1
  if [ "$(uname -s)" = Linux ]; then
    available="$(awk '
      $1 == "MemAvailable:" { avail=$2; have=1; exit }
      $1 == "MemFree:" || $1 == "Buffers:" || $1 == "Cached:" { fallback+=$2 }
      END { if (have) print avail; else if (fallback) print fallback }
    ' /proc/meminfo 2>/dev/null)"
    if [[ ! "$available" =~ ^[0-9]+$ ]] || (( available < 65536 )); then
      printf '%s\n' 'Мало доступной памяти для рендера или её не удалось определить.' >&2
      return 75
    fi
  fi
  timeout_run 5 "${RENDER_TIMEOUT:-60}" "$RENDER_BIN" \
    --theme "$THEME" --version "$VERSION" --output "$output" < "$input"
}

render_pngs() {
  [ "$MAKE_PNG" -eq 1 ] || return 0
  [ -n "$RENDER_BIN" ] && [ -x "$RENDER_BIN" ] || { warn "Рендерер недоступен — пропускаю PNG."; return 0; }

  local name f image message attempt rc ok_png
  for name in "$@"; do
    f="$OUT/$name"
    [ -s "$f" ] || continue
    image="${f%.txt}.png"
    info "Готовлю PNG: ${image##*/}"
    ok_png=0
    for attempt in 1 2 3; do
      rc=0
      message="$(render_image "$f" "$image" 2>&1)" || rc=$?
      if (( rc == 0 )) && valid_png "$image"; then
        ok_png=1
        break
      fi
      rm -f -- "$image"
      case "$message" in
        *"out of memory"*|*"cannot allocate memory"*|*"Cannot allocate memory"*) break ;;
      esac
      if (( rc == 137 || rc == 75 || rc == 124 || rc == 130 || rc == 143 )); then break; fi
      if (( attempt < 3 )); then sleep 1; fi
    done
    if (( ! ok_png )); then
      warn "PNG для ${f##*/} не создан, исходник оставлен${message:+: ${message%%$'\n'*}}."
      continue
    fi
    ok "Скриншот: $image"
    REPORT_IMAGES+=("${image##*/}")
  done
}

# ----------------------------------------------------------------------------
# Отчёт и ZIP
# ----------------------------------------------------------------------------
# Один результат на выбранный тест. Успешный резерв заменяет неудачную попытку
# в счётчике и --strict, обе попытки остаются в логах и Markdown.
collect_results() {
  local r id st duration
  TEST_STATUSES=()
  for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
    IFS='|' read -r id st duration <<< "$r"
    TEST_STATUSES[${id%-fallback}]="$st"
  done
  TESTS_OK=0
  for st in ${TEST_STATUSES[@]+"${TEST_STATUSES[@]}"}; do
    if [[ "$st" == OK ]]; then TESTS_OK=$((TESTS_OK+1)); fi
  done
}

# Пороговые оценки — ориентир по этому прогону. Отсутствующие измерения
# остаются N/A. Логи разбираются как данные, без выполнения их содержимого.
write_verdict() {
  local out_fmt="${1:-text}" id st file
  local -a logs=() issues=()
  if [[ -n "${SYSINFO_FILE:-}" && -f "$SYSINFO_FILE" ]]; then logs+=("$SYSINFO_FILE"); fi
  for id in ${SELECTED[@]+"${SELECTED[@]}"}; do
    st="${TEST_STATUSES[$id]:-SKIPPED}"
    [[ "$st" == OK ]] || issues+=("$id: $st")
    [[ "$st" == OK || "$st" == PARTIAL ]] || continue
    case "$id" in
      ipcheck)
        for file in "$OUT"/ipcheck-v{4,6}.txt; do
          if [[ -f "$file" ]] && tail -n 1 "$file" | grep -qF '[scriptest] OK '; then logs+=("$file"); fi
        done ;;
      geocheck)
        for file in "$OUT"/geocheck*.txt; do [[ -f "$file" ]] && logs+=("$file"); done ;;
      speed-world) if [[ -f "$OUT/$id-fallback.txt" ]]; then logs+=("$OUT/$id-fallback.txt"); else logs+=("$OUT/$id.txt"); fi ;;
      *) [[ -f "$OUT/$id.txt" ]] && logs+=("$OUT/$id.txt") ;;
    esac
  done
  (( ${#logs[@]} > 0 )) || logs=(/dev/null)
  local IFS=';'
  LC_ALL=C awk -v out_fmt="$out_fmt" -v done="$TESTS_OK/${#SELECTED[@]}" -v elapsed="$(format_duration "$TESTS_ELAPSED")" \
    -v issues="${issues[*]:-}" -v theme="$THEME" '
    function jinit(   k) {
      for (k = 1; k < 32; k++) jesc[sprintf("%c", k)] = sprintf("\\u%04x", k)
      jesc[sprintf("%c", 8)]  = "\\b"
      jesc[sprintf("%c", 9)]  = "\\t"
      jesc[sprintf("%c", 10)] = "\\n"
      jesc[sprintf("%c", 12)] = "\\f"
      jesc[sprintf("%c", 13)] = "\\r"
      jesc["\\"] = "\\\\"
      jesc["\""] = "\\\""
    }
    function jstr(s,   k, L, ch, out) {
      out = ""; L = length(s)
      for (k = 1; k <= L; k++) {
        ch = substr(s, k, 1)
        out = out (ch in jesc ? jesc[ch] : ch)
      }
      return "\"" out "\""
    }
    function jopt(s) { return s != "" ? jstr(s) : "null" }
    function jnum(v, ok, fmt) { return ok ? sprintf(fmt, v + 0) : "null" }
    function jarr(arr, cnt,   k, out) {
      if (cnt <= 0) return "[]"
      out = "["
      for (k = 1; k <= cnt; k++) out = out (k > 1 ? ", " : "") jstr(arr[k])
      return out "]"
    }
    function jgrade(g) {
      return g > 0 ? "{ \"grade\": " jstr(letter[g]) ", \"score\": " sprintf("%d", g) " }" : "{ \"grade\": null, \"score\": null }"
    }
    function color(s, c) { return c != "" ? "\033[" c "m" s "\033[0m" : s }
    function grade(n) { return n ? color(letter[n], "1;" ink[n]) : color("—", dim) }
    function min(a, b) { return a < b ? a : b }
    function high(x, a, b, c, d, e) { return x>=a?6:x>=b?5:x>=c?4:x>=d?3:x>=e?2:1 }
    function low(x, a, b, c, d, e)  { return x<=a?6:x<=b?5:x<=c?4:x<=d?3:x<=e?2:1 }
    function rate(x) { return (x+0)*(x~/[Gg]/?1000:x~/[Kk]/?0.001:1) }
    function vislen(s,   t) {
      t = s; gsub(/\033\[[0-9;]*m/, "", t); gsub(/[\200-\277]/, "", t); return length(t)
    }
    function viscut(s, maxw,   i, L, n, c, cut) {
      if (vislen(s) <= maxw) return s
      if (maxw <= 1) return "…"
      L = length(s); n = 0; cut = 0
      for (i = 1; i <= L; i++) {
        c = substr(s, i, 1)
        if (c < "\200" || c > "\277") { if (n == maxw - 1) break; n++ }
        cut = i
      }
      return substr(s, 1, cut) "…"
    }
    function rep(ch, n,   s, i) { s = ""; for (i = 0; i < n; i++) s = s ch; return s }
    function padR(s, w,   d) { d = w - vislen(s); return d > 0 ? s rep(" ", d) : s }
    function fmtIops(x) { return x >= 10000 ? sprintf("%.1fk", x / 1000) : sprintf("%.0f", x) }
    function pips(g,   i, out, col) {
      col = (g ? ink[g] : dim)
      out = ""
      for (i = 1; i <= 6; i++) out = out (i <= g ? color("▪", col) : color("▫", track))
      return out
    }
    function catMini(name, g) {
      return padR(color(name, dim), 6) padR(grade(g), 3) " " pips(g)
    }
    function render3d(pat, faceC, shadC,   i, L, ch, out) {
      out = ""; L = length(pat)
      for (i = 1; i <= L; i++) {
        ch = substr(pat, i, 1)
        if (ch == "#")      out = out color("█", faceC)
        else if (ch == "<") out = out color("╔", shadC)
        else if (ch == ">") out = out color("╗", shadC)
        else if (ch == "{") out = out color("╚", shadC)
        else if (ch == "}") out = out color("╝", shadC)
        else if (ch == "=") out = out color("═", shadC)
        else if (ch == "|") out = out color("║", shadC)
        else                out = out " "
      }
      return out
    }
    function emblem(g,   i, rows, t, rr, gg, bb, faceC, shadC, art, padW, rCol) {
      # Фирменный 3D-шрифт scriptest (█ + ╔╗╚╝═║), как в баннере.
      g3d[6]=" #####>   #> ,##<==##> ###>,#######| {#<},##<==##|  {} ,##|  ##|     ,{=}  {=}     "
      g3d[5]=" #####> ,##<==##>,#######|,##<==##|,##|  ##|,{=}  {=}"
      g3d[4]="######> ,##<==##>,######<},##<==##>,######<},{=====} "
      g3d[3]=" ######>,##<====},##|     ,##|     ,{######>, {=====}"
      g3d[2]="######> ,##<==##>,##|  ##|,##|  ##|,######<},{=====} "
      g3d[1]="#######>,##<====},#####>  ,##<==}  ,##|     ,{=}     "
      g3d[0]=" #####> ,##<==##>,{==###<},  ##<=} ,  ##>   ,  {=}   "
      split(g3d[g], rows, ",")
      padW = (g == 6 ? 13 : 10)
      # Правая колонка: заголовок, подзаголовок и 2×2 мини-индикаторы категорий.
      rh[1] = color(baseTitle, "1;" ink[g]) (count ? color(sprintf("  ·  %.2f / 6", sum / count), dim) : "")
      rh[2] = color(viscut(subLine, W - padW - 4), subC)
      rh[3] = ""
      rh[4] = catMini("CPU", cpu) "      " catMini("ДИСК", disk)
      rh[5] = catMini("СЕТЬ", net) "      " catMini("IP", ip)
      rh[6] = (count && weakG <= 3 && weakG < overall ? color("тянет вниз: ", dim) color(weakName " " letter[weakG], "1;" ink[weakG]) : \
               count && weakG < overall ? color("ниже остальных: ", dim) color(weakName " " letter[weakG], "1;" ink[weakG]) : \
               count ? color("ровный профиль по оценённым категориям", dim) : color("N/A не учитывается в итоге", dim))
      for (i = 1; i <= 6; i++) {
        t = (i - 1) / 5.0
        rr = int(gr1[g] + (gr2[g] - gr1[g]) * t + 0.5)
        gg = int(gg1[g] + (gg2[g] - gg1[g]) * t + 0.5)
        bb = int(gb1[g] + (gb2[g] - gb1[g]) * t + 0.5)
        faceC = "38;2;" rr ";" gg ";" bb
        shadC = "38;2;" shR[g] ";" shG[g] ";" shB[g]
        art = padR(render3d(rows[i], faceC, shadC), padW)
        print "  " art "   " rh[i]
      }
    }
    function railRow(label, g, main, sub1, sub2,   rc, gstr) {
      rc = (g > 0 ? ink[g] : g == -2 ? okC : g == -3 ? warnC : rule)
      gstr = (g < 0 ? "    " : padR(grade(g), 4))
      print "  " color("▍", rc) " " padR(color(label, dim), 6) gstr (main != "" ? main : color("Нет измерений", dim))
      if (sub1 != "") print "  " color("▍", track) " " rep(" ", 10) color(viscut(sub1, W - 14), dim)
      if (sub2 != "") print "  " color("▍", track) " " rep(" ", 10) color(viscut(sub2, W - 14), dim)
    }
    function addPos(s) { if (s != "") pos[++npos] = s }
    function addNeg(s) { if (s != "") neg[++nneg] = s }
    BEGIN {
      W = 82
      split("F D C B A A+", letter, " ")
      if (theme == "light") {
        acc = "1;38;2;73;86;177"; rule = "38;2;204;208;218"; track = "38;2;166;172;186"
        dim = "38;2;108;116;130"; subC = "38;2;74;82;98"; htitle = "1;38;2;31;35;40"
        okC = "38;2;22;138;66"; badC = "38;2;198;36;48"; warnC = "38;2;176;92;14"
        ink[6]="38;2;109;40;217"; ink[5]="38;2;22;128;60";  ink[4]="38;2;94;126;28"
        ink[3]="38;2;176;92;14";  ink[2]="38;2;194;65;12";  ink[1]="38;2;185;28;28"; ink[0]="38;2;78;94;118"
        gr1[6]=124;gg1[6]=58; gb1[6]=237; gr2[6]=79; gg2[6]=70; gb2[6]=229; shR[6]=186;shG[6]=164;shB[6]=236
        gr1[5]=22; gg1[5]=152;gb1[5]=72;  gr2[5]=14; gg2[5]=116;gb2[5]=110; shR[5]=146;shG[5]=204;shB[5]=174
        gr1[4]=108;gg1[4]=134;gb1[4]=24;  gr2[4]=64; gg2[4]=124;gb2[4]=78;  shR[4]=174;shG[4]=196;shB[4]=148
        gr1[3]=206;gg1[3]=120;gb1[3]=18;  gr2[3]=162;gg2[3]=86; gb2[3]=28;  shR[3]=220;shG[3]=180;shB[3]=134
        gr1[2]=214;gg1[2]=82; gb1[2]=36;  gr2[2]=164;gg2[2]=52; gb2[2]=44;  shR[2]=226;shG[2]=162;shB[2]=146
        gr1[1]=206;gg1[1]=42; gb1[1]=46;  gr2[1]=146;gg2[1]=34; gb2[1]=48;  shR[1]=224;shG[1]=148;shB[1]=154
        gr1[0]=114;gg1[0]=128;gb1[0]=150; gr2[0]=84; gg2[0]=96; gb2[0]=116; shR[0]=184;shG[0]=192;shB[0]=204
      } else {
        acc = "1;38;2;147;169;255"; rule = "38;2;64;70;86"; track = "38;2;68;76;94"
        dim = "38;2;140;150;172"; subC = "38;2;186;194;210"; htitle = "1;38;2;236;240;246"
        okC = "38;2;92;224;125"; badC = "38;2;255;107;122"; warnC = "38;2;242;190;76"
        ink[6]="38;2;204;164;255"; ink[5]="38;2;92;224;125";  ink[4]="38;2;176;224;84"
        ink[3]="38;2;242;190;76";  ink[2]="38;2;255;138;91";  ink[1]="38;2;255;107;122"; ink[0]="38;2;130;154;196"
        gr1[6]=216;gg1[6]=174;gb1[6]=255; gr2[6]=136;gg2[6]=114;gb2[6]=248; shR[6]=98; shG[6]=78; shB[6]=146
        gr1[5]=112;gg1[5]=238;gb1[5]=146; gr2[5]=46; gg2[5]=174;gb2[5]=124; shR[5]=42; shG[5]=104;shB[5]=74
        gr1[4]=196;gg1[4]=232;gb1[4]=92;  gr2[4]=108;gg2[4]=168;gb2[4]=74;  shR[4]=84; shG[4]=112;shB[4]=52
        gr1[3]=250;gg1[3]=204;gb1[3]=86;  gr2[3]=206;gg2[3]=132;gb2[3]=48;  shR[3]=128;shG[3]=90; shB[3]=38
        gr1[2]=255;gg1[2]=152;gb1[2]=102; gr2[2]=206;gg2[2]=76; gb2[2]=74;  shR[2]=134;shG[2]=62; shB[2]=56
        gr1[1]=255;gg1[1]=116;gb1[1]=130; gr2[1]=178;gg2[1]=48; gb2[1]=66;  shR[1]=122;shG[1]=46; shB[1]=58
        gr1[0]=138;gg1[0]=162;gb1[0]=204; gr2[0]=88; gg2[0]=104;gb2[0]=138; shR[0]=64; shG[0]=74; shB[0]=98
      }
      sep = color(" · ", dim)
    }
    FNR==1 { src=FILENAME; sub(/^.*\//, "", src); sub(/\.txt$/, "", src) }
    { gsub(/\033\[[0-9;]*m/, "") }
    src=="sysinfo" && index($0, ":") {
      sk=$0; sub(/[ \t]*:.*/, "", sk); sub(/^[^A-Za-z]+/, "", sk)
      sv=$0; sub(/^[^:]*:[ \t]*/, "", sv); sub(/[ \t]+$/, "", sv)
      if (sv!="" && sv!="?" && sv!="unknown") sys[sk]=sv
    }
    src=="sysbench" && /events per second:/ && $NF~/^[0-9.]+$/ { eps=$NF+0 }
    src=="steal" && $1=="CPU" && $2=="Steal:" {
      steal=$3+0; haveSteal=1
      if (match($0, /max[ \t]+[0-9.]+/)) {
        tmp = substr($0, RSTART, RLENGTH); sub(/^max[ \t]+/, "", tmp); peak = tmp + 0
      } else { peak = $NF+0 }
    }
    src=="ram" && match($0, /(read|write)[ \t]+[0-9.]+[ \t]+MiB\/s/) {
      rs = substr($0, RSTART, RLENGTH); split(rs, rv, /[ \t]+/)
      ram[rv[1]] = rv[2] + 0
    }
    src=="net-quality" {
      if ($0 ~ /(загрузка|ЗАГРУЗКА)/ && match($0, /[0-9.]+ (Мбит|мбит)\/с/)) {
        x = substr($0, RSTART, RLENGTH)+0; if (x > nqDown) nqDown = x
      }
      if ($0 ~ /(отдача|ОТДАЧА)/ && match($0, /[0-9.]+ (Мбит|мбит)\/с/)) {
        x = substr($0, RSTART, RLENGTH)+0; if (x > nqUp) nqUp = x
      }
      if ($0 ~ /(буферблоат|БУФЕРБЛОАТ)/ && match($0, /\+[0-9.]+ мс/)) {
        bloat = substr($0, RSTART+1, RLENGTH-1)+0; haveBloat = 1
      }
      if (match($0, /(мин\. rtt|Мин\. RTT) [0-9.]+ мс \([^)]+\) · джиттер [0-9.]+ мс · потери [0-9.]+%/)) {
        line0 = substr($0, RSTART)
        if (match(line0, /(мин\. rtt|Мин\. RTT) [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); rtt = tmp + 0 }
        if (match(line0, /\([^)]+\)/)) city = substr(line0, RSTART+1, RLENGTH-2)
        if (match(line0, /джиттер [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); jitter = tmp + 0 }
        if (match(line0, /потери [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); loss = tmp + 0 }
        if (match(line0, /узлов [0-9]+\/[0-9]+/)) {
          tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); split(tmp, pv, "/")
          probes = pv[1]+0; probesTot = pv[2]+0
        } else { probes = 1; probesTot = 1 }
      }
    }
    src=="disk" && ($2=="read" || $2=="write") && $4=="MiB/s" && $6=="IOPS" {
      op=($2=="read" ? "Read" : "Write")
      seq[op]=$3 " " $4
      io[op]=$5+0
    }
    src=="yabs" {
      split($0, v, /\|/)
      if ($1=="Block" && $2=="Size") {
        four = (v[2] ~ /^[ ]*4[kK] /)
        oneM = (v[3] ~ /^[ ]*1[mM] /)
      }
      if (four && ($1=="Read" || $1=="Write") && match(v[2], /\([0-9.]+[kKmM]?\)/)) {
        x = substr(v[2], RSTART+1, RLENGTH-2)
        io[$1] = (x+0)*(x~/[kK]/?1000:x~/[mM]/?1000000:1)
      }
      if (oneM && ($1=="Read" || $1=="Write") && match(v[3], /[0-9.]+ [KMG]B\/s/)) {
        seq[$1] = substr(v[3], RSTART, RLENGTH)
      }
      if ($1=="Geekbench" && $2~/^[456]$/) gb=$2
      if (gb && $2=="Core" && $4~/^[0-9]+$/) core[$1]=$4
      if (v[3]~/[KMG]bits\/sec/ && v[4]~/[KMG]bits\/sec/ && min(rate(v[3]), rate(v[4]))>speed) {
        up=rate(v[3]); down=rate(v[4]); speed=min(up, down)
      }
    }
    src~/^speed-/ && match($0, /[0-9.]+ [KMG]bps[ \t]+[0-9.]+ [KMG]bps/) {
      split(substr($0, RSTART, RLENGTH), v, /[ \t]+/)
      if (min(rate(v[1] v[2]), rate(v[3] v[4]))>speed) {
        up=rate(v[1] v[2]); down=rate(v[3] v[4]); speed=min(up, down)
      }
    }
    src~/^ipcheck-v/ {
      if (!ipCountry && /Actual Region:/ && match($0, /\[[A-Z][A-Z]\]/)) {
        ipCountry = substr($0, RSTART+1, 2)
      }
      if (!ipType && /^IP Type:/ && $3!="") {
        ipType = tolower($3)
      }
      if ($1=="Service:") { ns=split($0, services, " "); serviceFile=FILENAME }
      if ($1=="Status:") {
        for (i=2; i<=NF; i++) {
          if ($i=="Yes") good++
          else if ($i~/^(Block|Limited|WebOnly|APPOnly|NoPrem\.|NF\.Only|China|IDC)$/) {
            bad++
            if (serviceFile==FILENAME && ns==NF && services[i]~/^[a-zA-Z0-9+]+$/) {
              sn = services[i]
              if ($i=="Block") {
                if (!seenBlk[sn]) {
                  seenBlk[sn] = 1
                  blkArr[++nBlk] = sn
                  blkList = blkList (blkList ? ", " : "") sn
                  if (!blocked) blocked = sn ": блокировка (IPv" substr(src, length(src)) ")"
                }
              } else if (!seenLim[sn]) {
                seenLim[sn] = 1
                limArr[++nLim] = sn
                limList = limList (limList ? ", " : "") sn
              }
            }
          }
        }
      }
      if (/DNSBL database:/ && match($0, /Blacklisted +[0-9]+/)) {
        x = substr($0, RSTART, RLENGTH); sub(/^Blacklisted +/, "", x)
        if (x+0 > dnsbl) dnsbl = x+0
        haveDns = 1
      }
    }
    src=="ipregion" {
      if (!ipCountry && match($0, /registered in[ \t]+[A-Z][A-Z]/)) {
        ipCountry = substr($0, RSTART+RLENGTH-2, 2)
      }
      if (match($0, /[0-9]+\/[0-9]+ checks passed/)) {
        split(substr($0, RSTART, RLENGTH), v, "/"); passed=v[1]+0; checks=v[2]+0
      }
    }
    src~/^geocheck/ && $1~/^[0-9]+$/ && $2=="available" {
      geo=$1+0; geoTotal=geo
      for (i=4; i<NF; i+=3) if ($(i+1)=="restricted" || $(i+1)=="blocked") geoTotal+=$i
    }
    src=="rkn" && match($0, /OK:[0-9]+[ \t]+BLOCKED:[0-9]+[ \t]+PARTIAL:[0-9]+[ \t]+Total:[0-9]+/) {
      rs=substr($0, RSTART, RLENGTH); split(rs, rv, /[ \t:]+/)
      rknOk=rv[2]+0; rknBlk=rv[4]+0; rknPar=rv[6]+0; rknTot=rv[8]+0; haveRkn=1
    }
    END {
      # --- CPU ---
      if (eps) {
        cpu = high(eps, 5000, 3500, 2000, 1000, 500)
        cp = sprintf("sysbench %.0f событий/с", eps)
      }
      if (core["Single"]) {
        cp = cp (cp ? sep : "") "GB" gb " " core["Single"] " / " (core["Multi"] ? core["Multi"] : "—")
        if (!cpu && gb==6) cpu = high(core["Single"], 3000, 2200, 1500, 1000, 500)
        if (!cpu && gb==5) cpu = high(core["Single"], 2200, 1600, 1100, 700, 350)
        if (!cpu && gb==4) cpu = high(core["Single"], 7000, 5500, 4000, 2500, 1200)
      }
      if (haveSteal) {
        stealGrade = low(steal, 0.5, 1, 3, 5, 10)
        if (cpu) {
          cpuPre = cpu
          cpu = min(cpu, stealGrade)
          cp = cp sep sprintf("steal %.2f%%", steal)
          if (steal > 3 && cpu < cpuPre) csub = sprintf("CPU steal %.2f%% (пик %.2f%%) ограничил оценку → %s", steal, peak, letter[cpu])
          else if (steal > 3) csub = sprintf("Steal: среднее %.2f%%, пик %.2f%% — высокая конкуренция", steal, peak)
          else if (steal > 1) csub = sprintf("Steal: среднее %.2f%%, пик %.2f%% — умеренное ожидание", steal, peak)
          else csub = sprintf("Steal: среднее %.2f%%, пик %.2f%% — оверселла нет", steal, peak)
        } else {
          cp = sprintf("Steal: среднее %.2f%%, пик %.2f%%", steal, peak)
        }
      }
      if (haveSteal && steal <= 1) addPos(sprintf("CPU steal %.2f%% (без оверселла)", steal))
      else if (haveSteal && steal > 3) addNeg(sprintf("CPU steal %.2f%% (пик %.2f%%)", steal, peak))
      if (cpu >= 4) {
        if (eps) addPos(sprintf("CPU %.0f событий/с", eps))
        else if (core["Single"]) addPos(sprintf("GB%s %s / %s", gb, core["Single"], core["Multi"] ? core["Multi"] : "—"))
      } else if (cpu > 0 && !(haveSteal && steal > 3)) {
        addNeg("слабый однопоток CPU")
      }

      # --- Диск ---
      if (io["Read"] && io["Write"]) {
        minIo = min(io["Read"], io["Write"])
        disk = high(minIo, 100000, 50000, 20000, 10000, 3000)
        dp = fmtIops(io["Read"]) " / " fmtIops(io["Write"]) " IOPS 4K"
        if (seq["Read"]) dp = dp sep seq["Read"] (seq["Write"] ? " / " seq["Write"] : "")
        if (disk >= 4) addPos(sprintf("Диск 4K %s / %s IOPS", fmtIops(io["Read"]), fmtIops(io["Write"])))
        else addNeg(sprintf("Диск 4K %s / %s IOPS", fmtIops(io["Read"]), fmtIops(io["Write"])))
      }

      # --- Сеть ---
      if (nqDown > 0) {
        nqSpd = (nqUp > 0 ? min(nqDown, nqUp) : nqDown)
        if (nqSpd > speed) { down = nqDown; up = nqUp; speed = nqSpd }
      }
      if (speed) {
        net = high(speed, 2000, 900, 500, 200, 50)
        if (up > 0) np = sprintf("↓ %.1f  ↑ %.1f Мбит/с", down, up)
        else np = sprintf("↓ %.1f Мбит/с", down)
        if (haveBloat) np = np sep sprintf("bloat +%.0f мс", bloat)
      }
      if (probes) {
        quality = min(low(loss, 0, 0, 0, 10, 20), low(jitter, 1, 3, 8, 15, 30))
        net = (net ? min(net, quality) : quality)
        if (!np) {
          np = sprintf("Мин. RTT %.2f мс (%s)", rtt, city) sep sprintf("узлов %d/%d", probes, probesTot ? probesTot : probes)
          if (haveBloat) np = np sep sprintf("bloat +%.0f мс", bloat)
        }
        nx = sprintf("джиттер %.2f мс · потери %.1f%%", jitter, loss)
        if (speed && city != "") nx = sprintf("RTT %.1f мс (%s) · ", rtt, city) nx
      }
      if (net >= 4) {
        if (speed) addPos(sprintf("Сеть до %.0f Мбит/с%s", speed, haveBloat ? sprintf(" (bloat +%.0f мс)", bloat) : ""))
        else addPos(sprintf("Стабильная сеть (джиттер %.2f мс)", jitter))
      } else if (net > 0) {
        if (probes && (!speed || quality < 4)) addNeg(sprintf("Сеть: джиттер %.2f мс, потери %.1f%%", jitter, loss))
        else addNeg(sprintf("Низкая скорость сети (%.0f Мбит/с)", speed))
      }

      # --- IP ---
      if (good + bad) { passed = good + 0; checks = good + bad; source = "IPQuality" }
      else if (checks) source = "IP Region"
      else if (geoTotal) { passed = geo; checks = geoTotal; source = "GeoCheck" }
      if (checks) {
        ip = high(100 * passed / checks, 100, 95, 85, 70, 50)
        iptext = ""
        if (ipCountry != "") iptext = ipCountry
        if (ipType != "") iptext = iptext (iptext ? sep : "") ipType
        okTag = (passed == checks ? " " color("ok", okC) : "")
        iptext = iptext (iptext ? sep : "") sprintf("%s: пройдено %d из %d%s", source, passed, checks, okTag)
        if (haveDns) {
          ip = min(ip, low(dnsbl, 0, 0, 1, 3, 5))
          iptext = iptext sep sprintf("DNSBL %d", dnsbl)
          if (dnsbl > 0) ix1 = sprintf("DNSBL: %d (максимум на один адрес)", dnsbl)
        }
        if (blkList != "") ix2 = "блокировки: " blkList (limList ? " · ограничено: " limList : "")
        else if (limList != "") ix2 = "ограничения: " limList
        if (blocked) addNeg(blocked)
        if (dnsbl > 1) addNeg(sprintf("DNSBL: %d", dnsbl))
        if (!blocked && dnsbl <= 1) {
          if (ip >= 5) addPos(sprintf("Чистый IP (%d/%d %s)", passed, checks, source))
          else if (ip <= 3) addNeg(sprintf("%s: %d/%d проверок", source, passed, checks))
        }
      }
      if (haveRkn && rknTot > 0 && rknBlk > 0) addNeg(sprintf("РКН: %d блок из %d", rknBlk, rknTot))

      # --- Общий балл ---
      sum = cpu + disk + net + ip
      count = (cpu>0) + (disk>0) + (net>0) + (ip>0)
      overall = (count ? int(sum / count + 0.5) : 0)
      if (overall == 6 && sum != 6 * count) overall = 5

      if (out_fmt == "json") {
        jinit()
        ni = (issues != "" ? split(issues, badTests, ";") : 0)
        hostVal = (sys["Hostname"] != "" ? sys["Hostname"] : sys["Host"])
        print "{"
        print "  \"system\": {"
        print "    \"hostname\": " jopt(hostVal) ","
        print "    \"ip\": " jopt(sys["IP"]) ","
        print "    \"os\": " jopt(sys["OS"]) ","
        print "    \"kernel\": " jopt(sys["Kernel"]) ","
        print "    \"virt\": " jopt(sys["Virt"]) ","
        print "    \"cpu\": " jopt(sys["CPU"]) ","
        print "    \"ram\": " jopt(sys["RAM"]) ","
        print "    \"disk_root\": " jopt(sys["Disk /"]) ","
        print "    \"tcp_cc\": " jopt(sys["TCP CC"]) ","
        print "    \"date_utc\": " jopt(sys["Date"])
        print "  },"
        print "  \"verdict\": {"
        if (count > 0) {
          print "    \"overall\": { \"grade\": " jstr(letter[overall]) ", \"score\": " sprintf("%d", overall) ", \"average\": " sprintf("%.2f", sum / count) " },"
        } else {
          print "    \"overall\": { \"grade\": null, \"score\": null, \"average\": null },"
        }
        print "    \"categories\": {"
        print "      \"cpu\": " jgrade(cpu) ","
        print "      \"disk\": " jgrade(disk) ","
        print "      \"net\": " jgrade(net) ","
        print "      \"ip\": " jgrade(ip)
        print "    },"
        print "    \"positives\": " jarr(pos, npos) ","
        print "    \"negatives\": " jarr(neg, nneg) ","
        print "    \"issues\": " jarr(badTests, ni)
        print "  },"
        print "  \"metrics\": {"
        print "    \"cpu\": {"
        print "      \"sysbench_eps\": " jnum(eps, eps > 0, "%.2f") ","
        print "      \"geekbench_version\": " jnum(gb, gb != "", "%d") ","
        print "      \"geekbench_single\": " jnum(core["Single"], core["Single"] != "", "%d") ","
        print "      \"geekbench_multi\": " jnum(core["Multi"], core["Multi"] != "", "%d") ","
        print "      \"steal_avg_pct\": " jnum(steal, haveSteal, "%.2f") ","
        print "      \"steal_peak_pct\": " jnum(peak, haveSteal, "%.2f")
        print "    },"
        print "    \"ram\": {"
        print "      \"read_mibs\": " jnum(ram["read"], ram["read"] > 0, "%.2f") ","
        print "      \"write_mibs\": " jnum(ram["write"], ram["write"] > 0, "%.2f")
        print "    },"
        print "    \"disk\": {"
        print "      \"read_iops_4k\": " jnum(io["Read"], io["Read"] > 0, "%.0f") ","
        print "      \"write_iops_4k\": " jnum(io["Write"], io["Write"] > 0, "%.0f") ","
        print "      \"read_seq\": " jopt(seq["Read"]) ","
        print "      \"write_seq\": " jopt(seq["Write"])
        print "    },"
        print "    \"net\": {"
        print "      \"download_mbps\": " jnum(down, down > 0, "%.1f") ","
        print "      \"upload_mbps\": " jnum(up, up > 0, "%.1f") ","
        print "      \"bufferbloat_ms\": " jnum(bloat, haveBloat, "%.0f") ","
        print "      \"min_rtt_ms\": " jnum(rtt, probes > 0, "%.2f") ","
        print "      \"min_rtt_node\": " jopt(probes > 0 ? city : "") ","
        print "      \"jitter_ms\": " jnum(jitter, probes > 0, "%.2f") ","
        print "      \"loss_pct\": " jnum(loss, probes > 0, "%.1f") ","
        print "      \"probes_ok\": " jnum(probes, probes > 0, "%d") ","
        print "      \"probes_total\": " jnum(probesTot ? probesTot : probes, probes > 0, "%d")
        print "    },"
        print "    \"ip\": {"
        print "      \"country\": " jopt(ipCountry) ","
        print "      \"type\": " jopt(ipType) ","
        print "      \"source\": " jopt(checks > 0 ? source : "") ","
        print "      \"passed\": " jnum(passed, checks > 0, "%d") ","
        print "      \"checks\": " jnum(checks, checks > 0, "%d") ","
        print "      \"dnsbl\": " jnum(dnsbl, haveDns, "%d") ","
        print "      \"blocked\": " jarr(blkArr, nBlk) ","
        print "      \"limited\": " jarr(limArr, nLim)
        print "    },"
        print "    \"rkn\": {"
        print "      \"ok\": " jnum(rknOk, haveRkn, "%d") ","
        print "      \"blocked\": " jnum(rknBlk, haveRkn, "%d") ","
        print "      \"partial\": " jnum(rknPar, haveRkn, "%d") ","
        print "      \"total\": " jnum(rknTot, haveRkn, "%d")
        print "    }"
        print "  }"
        print "}"
        exit 0
      }

      weakName = ""; weakG = 9
      if (cpu > 0 && cpu < weakG)   { weakG = cpu;  weakName = "CPU" }
      if (disk > 0 && disk < weakG) { weakG = disk; weakName = "Диск" }
      if (net > 0 && net < weakG)   { weakG = net;  weakName = "Сеть" }
      if (ip > 0 && ip < weakG)     { weakG = ip;   weakName = "IP" }

      split("ОЧЕНЬ НИЗКАЯ ОЦЕНКА|НИЗКАЯ ОЦЕНКА|СРЕДНЯЯ ОЦЕНКА|ХОРОШАЯ ОЦЕНКА|ОТЛИЧНАЯ ОЦЕНКА|ВЫСШАЯ ОЦЕНКА", qNames, /\|/)
      baseTitle = (count ? qNames[overall] : "НЕДОСТАТОЧНО ДАННЫХ")
      if (count && count < 4) subLine = "Проверено категорий: " count "/4 · N/A не учитывается"
      else if (weakG <= 3 && weakName == "Сеть") subLine = "Проверьте качество и стабильность сети"
      else if (weakG <= 3 && weakName == "CPU") subLine = "Проверьте производительность и нагрузку CPU"
      else if (weakG <= 3 && weakName == "Диск") subLine = "Низкая скорость дисковой подсистемы"
      else if (ip && (ip <= 3 || blocked)) subLine = "Есть ограничения по IP или DNSBL"
      else if (overall == 6) subLine = "Все категории на максимальном уровне"
      else if (overall == 5) subLine = "Все основные категории в норме"
      else if (overall == 4) subLine = "Надёжный сервер с мелкими нюансами"
      else subLine = "Недостаточно данных для итогового балла"

      # --- Шапка scriptest (без внешней обводки) ---
      hdrL = color("[scriptest]", acc) " " color("//", dim) " " color("ИТОГ ПРОВЕРКИ", htitle)
      hdrR = color("успешно " done " · " elapsed, dim)
      gap = W - vislen(hdrL) - vislen(hdrR)
      if (gap < 2) gap = 2
      print "  " hdrL rep(" ", gap) hdrR
      print "  " color(rep("━", 16), acc) color(rep("─", W - 16), rule)
      print ""

      # --- 3D-эмблема оценки + 2×2 мини-индикаторы ---
      emblem(overall)

      print ""
      print "  " color(rep("─", W), rule)
      print ""

      # --- Категории с левым цветовым рельсом ▍ ---
      railRow("CPU", cpu, cp, csub, "")
      if (ram["read"] && ram["write"]) {
        railRow("RAM", -1, sprintf("Чтение %.0f МиБ/с", ram["read"]) sep sprintf("запись %.0f МиБ/с", ram["write"]), "", "")
      }
      railRow("ДИСК", disk, dp, "", "")
      railRow("СЕТЬ", net, np, nx, "")
      railRow("IP", ip, iptext, ix1, ix2)
      if (haveRkn && rknTot > 0) {
        rknTxt = color(sprintf("%d/%d доступно", rknOk, rknTot), rknBlk==0 ? okC : "")
        if (rknBlk > 0) rknTxt = rknTxt sep color(rknBlk " блок", badC)
        if (rknPar > 0) rknTxt = rknTxt sep color(rknPar " частично", warnC)
        railRow("РКН", (rknBlk==0 && rknPar==0) ? -2 : -3, rknTxt, "", "")
      }

      print ""
      print "  " color(rep("─", W), rule)

      # --- Компактные выводы (+ / !) с аккуратным переносом между пунктами ---
      if (npos > 0) {
        cur = ""
        for (i = 1; i <= npos; i++) {
          cand = (cur ? cur " · " pos[i] : pos[i])
          if (cur && vislen(cand) > W - 2) {
            print "  " color("+", "1;" okC) " " cur
            cur = pos[i]
          } else {
            cur = cand
          }
        }
        if (cur) print "  " color("+", "1;" okC) " " viscut(cur, W - 2)
      }
      if (nneg > 0) {
        cur = ""
        for (i = 1; i <= nneg; i++) {
          cand = (cur ? cur " · " neg[i] : neg[i])
          if (cur && vislen(cand) > W - 2) {
            print "  " color("!", "1;" badC) " " color(cur, badC)
            cur = neg[i]
          } else {
            cur = cand
          }
        }
        if (cur) print "  " color("!", "1;" badC) " " color(viscut(cur, W - 2), badC)
      }
      if (issues != "") {
        ni = split(issues, badTests, ";")
        iss = ""
        for (i = 1; i <= ni; i++) iss = iss (iss ? " · " : "") badTests[i]
        print "  " color("!", "1;" warnC) " " color(viscut("проблемы прогона: " iss, W - 2), warnC)
      }

      # --- Строка конфигурации сервера (без IP/hostname) ---
      hw = ""
      if (sys["CPU"] != "") {
        cstr = sys["CPU"]; sub(/ [0-9]+-Core Processor/, "", cstr); sub(/ Processor/, "", cstr)
        hw = cstr
      }
      if (sys["RAM"] != "")    hw = hw (hw ? " · " : "") sys["RAM"]
      if (sys["Disk /"] != "") hw = hw (hw ? " · " : "") sys["Disk /"]
      if (sys["OS"] != "")     hw = hw (hw ? " · " : "") sys["OS"]
      if (sys["TCP CC"] != "") hw = hw (hw ? " · " : "") toupper(sys["TCP CC"])
      if (hw != "") {
        print "  " color(viscut(hw, W), dim)
      }
    }' "${logs[@]}"
}

make_verdict() {
  collect_results
  write_verdict > "$OUT/summary.txt" || die "Не удалось записать сводку."
  if (( JSON_STDOUT )) || [ -n "$JSON_OUT" ]; then
    JSON_VERDICT="$(write_verdict json)" || die "Не удалось сформировать JSON-сводку."
  fi
  REPORT_LOGS=(summary.txt "${REPORT_LOGS[@]}")
  local -a previous=(${REPORT_IMAGES[@]+"${REPORT_IMAGES[@]}"})
  REPORT_IMAGES=()
  render_pngs summary.txt
  REPORT_IMAGES+=(${previous[@]+"${previous[@]}"})
  info "Успешно: $TESTS_OK/${#SELECTED[@]} · время тестов: $(format_duration "$TESTS_ELAPSED")"
}

emit_json() {
  local zip_status="${1:-0}" ok_flag=0 ts workdir_val="" archive_val=""
  local logs_joined="" imgs_joined="" res_joined="" payload="" jdir=""
  local -a out_logs=() out_imgs=()
  if (( zip_status == 0 && ${#SELECTED[@]} > 0 && TESTS_OK == ${#SELECTED[@]} )); then
    ok_flag=1
  fi
  ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  if [ -z "${JSON_TMP_OUT:-}" ]; then
    if [[ -n "${OUT:-}" && -d "$OUT" ]]; then
      workdir_val="$OUT"
      out_logs=(${REPORT_LOGS[@]+"${REPORT_LOGS[@]}"})
      if [[ -f "$OUT/summary.md" ]]; then out_logs+=(summary.md); fi
    fi
    if [[ -n "${LAST_ARCHIVE:-}" ]]; then archive_val="$LAST_ARCHIVE"; fi
    if [[ -n "$archive_val" || -n "$workdir_val" ]]; then
      out_imgs=(${REPORT_IMAGES[@]+"${REPORT_IMAGES[@]}"})
    fi
  fi
  if (( ${#RESULTS[@]} > 0 )); then res_joined="$(printf '%s\n' "${RESULTS[@]}")"; fi
  if (( ${#out_logs[@]} > 0 )); then logs_joined="$(printf '%s\n' "${out_logs[@]}")"; fi
  if (( ${#out_imgs[@]} > 0 )); then imgs_joined="$(printf '%s\n' "${out_imgs[@]}")"; fi

  payload="$(
    SCRIPTEST_VER="$VERSION" \
    SCRIPTEST_TS="$ts" \
    SCRIPTEST_OK="$ok_flag" \
    SCRIPTEST_DUR="${RUN_ELAPSED:-${TESTS_ELAPSED:-0}}" \
    SCRIPTEST_TDUR="${TESTS_ELAPSED:-0}" \
    SCRIPTEST_TOK="${TESTS_OK:-0}" \
    SCRIPTEST_TTOT="${#SELECTED[@]}" \
    SCRIPTEST_JV="${JSON_VERDICT:-}" \
    SCRIPTEST_RES="$res_joined" \
    SCRIPTEST_WD="$workdir_val" \
    SCRIPTEST_ARCH="$archive_val" \
    SCRIPTEST_LOGS="$logs_joined" \
    SCRIPTEST_IMGS="$imgs_joined" \
    LC_ALL=C awk '
      function jinit(   k) {
        for (k = 1; k < 32; k++) jesc[sprintf("%c", k)] = sprintf("\\u%04x", k)
        jesc[sprintf("%c", 8)]  = "\\b"
        jesc[sprintf("%c", 9)]  = "\\t"
        jesc[sprintf("%c", 10)] = "\\n"
        jesc[sprintf("%c", 12)] = "\\f"
        jesc[sprintf("%c", 13)] = "\\r"
        jesc["\\"] = "\\\\"
        jesc["\""] = "\\\""
      }
      function jstr(s,   k, L, ch, out) {
        out = ""; L = length(s)
        for (k = 1; k <= L; k++) {
          ch = substr(s, k, 1)
          out = out (ch in jesc ? jesc[ch] : ch)
        }
        return "\"" out "\""
      }
      function jopt(s) { return s != "" ? jstr(s) : "null" }
      function jlines(raw,   n, a, k, out, cnt) {
        if (raw == "") return "[]"
        n = split(raw, a, "\n")
        out = "["; cnt = 0
        for (k = 1; k <= n; k++) {
          if (a[k] == "") continue
          out = out (cnt > 0 ? ", " : "") jstr(a[k])
          cnt++
        }
        return out "]"
      }
      BEGIN {
        jinit()
        print "{"
        print "  \"schema_version\": 1,"
        print "  \"version\": " jstr(ENVIRON["SCRIPTEST_VER"]) ","
        print "  \"timestamp\": " jstr(ENVIRON["SCRIPTEST_TS"]) ","
        print "  \"ok\": " (ENVIRON["SCRIPTEST_OK"] == "1" ? "true" : "false") ","
        print "  \"duration_sec\": " sprintf("%d", ENVIRON["SCRIPTEST_DUR"] + 0) ","
        print "  \"tests_duration_sec\": " sprintf("%d", ENVIRON["SCRIPTEST_TDUR"] + 0) ","
        print "  \"tests_ok\": " sprintf("%d", ENVIRON["SCRIPTEST_TOK"] + 0) ","
        print "  \"tests_total\": " sprintf("%d", ENVIRON["SCRIPTEST_TTOT"] + 0) ","
        body = ENVIRON["SCRIPTEST_JV"]
        sub(/^\{[ \t]*\n/, "", body)
        sub(/\n\}[ \t]*$/, "", body)
        if (body != "") {
          print body ","
        } else {
          print "  \"system\": {},"
          print "  \"verdict\": {},"
          print "  \"metrics\": {},"
        }
        rawRes = ENVIRON["SCRIPTEST_RES"]
        nRes = (rawRes != "" ? split(rawRes, rLines, "\n") : 0)
        tCount = 0
        for (k = 1; k <= nRes; k++) if (rLines[k] != "") tIdx[++tCount] = k
        if (tCount == 0) {
          print "  \"tests\": [],"
        } else {
          print "  \"tests\": ["
          for (k = 1; k <= tCount; k++) {
            split(rLines[tIdx[k]], p, "|")
            if (p[3] ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/) {
              split(p[3], dp, ":")
              dsec = sprintf("%d", dp[1] * 3600 + dp[2] * 60 + dp[3])
            } else {
              dsec = "null"
            }
            comma = (k < tCount ? "," : "")
            print "    { \"id\": " jstr(p[1]) ", \"status\": " jstr(p[2]) ", \"duration\": " jstr(p[3]) ", \"duration_sec\": " dsec " }" comma
          }
          print "  ],"
        }
        print "  \"artifacts\": {"
        print "    \"workdir\": " jopt(ENVIRON["SCRIPTEST_WD"]) ","
        print "    \"archive\": " jopt(ENVIRON["SCRIPTEST_ARCH"]) ","
        print "    \"logs\": " jlines(ENVIRON["SCRIPTEST_LOGS"]) ","
        print "    \"images\": " jlines(ENVIRON["SCRIPTEST_IMGS"])
        print "  }"
        print "}"
      }'
  )" || { warn "Не удалось сформировать JSON-отчёт."; return 1; }

  if [ -n "$JSON_OUT" ]; then
    jdir="$(dirname -- "$JSON_OUT")"
    if ! mkdir -p -- "$jdir" 2>/dev/null || ! printf '%s\n' "$payload" > "$JSON_OUT"; then
      warn "Не удалось записать JSON: $JSON_OUT"
      return 1
    fi
    ok "JSON: $JSON_OUT"
  fi
  if (( JSON_STDOUT )); then
    printf '%s\n' "$payload" >&3 || return 1
  fi
}

make_summary() {
  local md="$OUT/summary.md"
  {
    echo "# scriptest — отчёт"
    echo
    echo '```'
    sed -E $'s/\033\\[[0-9;]*m//g' "$SYSINFO_FILE"
    echo '```'
    echo
    echo "## Тесты (общее время: $(format_duration "$TESTS_ELAPSED"))"
    echo
    echo "| Тест | Статус | Время |"
    echo "|------|--------|-------|"
    local r id status duration
    for r in ${RESULTS[@]+"${RESULTS[@]}"}; do
      IFS='|' read -r id status duration <<< "$r"
      printf '| %s | %s | %s |\n' "$id" "$status" "$duration"
    done
    echo
    echo "## Файлы"
    echo
    local f
    for f in "${REPORT_LOGS[@]}" ${REPORT_IMAGES[@]+"${REPORT_IMAGES[@]}"}; do
      printf -- '- `%s`\n' "$f"
    done
  } > "$md" || die "Не удалось создать $md"
  [ -n "${JSON_TMP_OUT:-}" ] || ok "Summary: $md"
}

make_zip() {
  LAST_ARCHIVE=""
  if (( ! MAKE_ZIP || ! MAKE_PNG )); then
    [ -n "${JSON_TMP_OUT:-}" ] || info "Без архива. Файлы отчёта: $OUT"
    return 0
  fi
  if (( ${#REPORT_IMAGES[@]} == 0 )); then
    warn "Нет PNG для архива. Исходники оставлены в $OUT."
    return 1
  fi
  local dir="${OUT%/*}" tmp_dir="" archive="" name=report.zip n=1 file entries expected ln_t=0
  # Собираем временный архив в $dir (та же ФС, без EXDEV при --workdir на другом диске).
  tmp_dir="$(mktemp -d "$dir/.scriptest-zip-XXXXXX" 2>/dev/null || mktemp -d "$OUT/.scriptest-zip-XXXXXX")" ||
    { warn "Не удалось создать временную папку для ZIP. Отчёт остался в $OUT."; return 1; }
  ZIP_TMP_DIR="$tmp_dir"
  archive="$tmp_dir/images.zip"
  # Сначала проверяем ZIP, затем публикуем без перезаписи даже при параллельных запусках.
  if ! ( cd -- "$OUT" && zip -q -T "$archive" "${REPORT_IMAGES[@]}" ); then
    rm -rf -- "$tmp_dir"; ZIP_TMP_DIR=""
    warn "Не удалось собрать и проверить ZIP. Отчёт остался в $OUT."
    return 1
  fi
  if ! entries="$(unzip -Z1 "$archive" 2>/dev/null)"; then
    entries="$(unzip -l "$archive" 2>/dev/null | awk 'NR>3 { if (/^[[:space:]]*---/) exit; if ($1 ~ /^[0-9]+$/ && NF >= 4) print $NF }')"
  fi
  if [[ "$entries" != "$(printf '%s\n' "${REPORT_IMAGES[@]}")" ]]; then
    rm -rf -- "$tmp_dir"; ZIP_TMP_DIR=""
    warn "Не удалось собрать и проверить ZIP. Отчёт остался в $OUT."
    return 1
  fi
  if ln -T "$archive" "$tmp_dir/.ln-test" 2>/dev/null; then rm -f -- "$tmp_dir/.ln-test"; ln_t=1; fi
  while :; do
    if (( ln_t )); then
      ln -T "$archive" "$dir/$name" 2>/dev/null && break
      if [[ ! -e "$dir/$name" && ! -L "$dir/$name" ]]; then
        rm -rf -- "$tmp_dir"; ZIP_TMP_DIR=""; warn "Не удалось сохранить $dir/$name. Отчёт остался в $OUT."; return 1
      fi
    else
      if [[ ! -e "$dir/$name" && ! -L "$dir/$name" ]]; then
        ln "$archive" "$dir/$name" 2>/dev/null && break
        if [[ ! -e "$dir/$name" && ! -L "$dir/$name" ]]; then
          rm -rf -- "$tmp_dir"; ZIP_TMP_DIR=""; warn "Не удалось сохранить $dir/$name. Отчёт остался в $OUT."; return 1
        fi
      fi
    fi
    n=$((n+1)); name="report-$n.zip"
  done
  if [[ ! -f "$dir/$name" || -L "$dir/$name" || ! "$archive" -ef "$dir/$name" ]]; then
    rm -rf -- "$tmp_dir"; ZIP_TMP_DIR=""; return 1
  fi
  rm -rf -- "$tmp_dir" || return 1
  ZIP_TMP_DIR=""
  archive="$dir/$name"
  LAST_ARCHIVE="$archive"
  local dur
  dur="$(format_duration "${RUN_ELAPSED:-${TESTS_ELAPSED:-0}}")"
  if expected="$(printf '%s\n' "${REPORT_LOGS[@]/%.txt/.png}" | sort)" &&
     [[ "$(printf '%s\n' "$entries" | sort)" == "$expected" ]]; then
    for file in summary.md "${REPORT_LOGS[@]}" "${REPORT_IMAGES[@]}"; do
      rm -f -- "$OUT/$file" || return 1
    done
    if (( OUT_CREATED )); then rmdir -- "$OUT" || warn "В $OUT остались файлы."; fi
    if (( ${#SELECTED[@]} > 0 && TESTS_OK < ${#SELECTED[@]} )); then
      printf '%s\n' "${C_ERR}Скрипт завершен с ошибкой через ${dur}. Файл со скриншотами лежит в ${archive} ✗${C_RESET}"
    else
      printf '%s\n' "${C_OK}Скрипт успешно завершен через ${dur}. Файл со скриншотами лежит в ${archive} ✓${C_RESET}"
    fi
  else
    printf '%s\n' "${C_ERR}Скрипт завершен с ошибкой через ${dur}. Файл со скриншотами лежит в ${archive} ✗${C_RESET}"
    warn "Не все PNG созданы. Исходники оставлены в $OUT."
    return 1
  fi
}

# ----------------------------------------------------------------------------
# Баннер / меню
# ----------------------------------------------------------------------------
print_banner() {
  local ver="v$VERSION"
  local host ip os
  host="$(hostname 2>/dev/null || echo '?')"
  if (( HIDE_IP )); then
    ip="[скрыт]"
  else
    IFS=' ' read -r _ _ ip _ <<< "${SSH_CONNECTION:-}"
  fi
  os="$(os_name)"
  cat <<'BANNER'

  ██████╗█████╗█████╗ ██╗█████╗ ███████╗██████╗██████▐██████╗
  ██╔═══██╔═══╝██╔═██╗██║██╔═██╗╚═██╔══╝██╔═══╝██╔═══╚═██╔══╝
  ██████▐█║    █████╔╝██║█████╔╝  ██║   ████╗  ██████╗ ██║
  ╚═══██▐█║    ██╔═██╗██║██╔══╝   ██║   ██╔═╝  ╚═══██║ ██║
  ██████╚█████╗██║ ██║██║██║      ██║   ██████║██████║ ██║
  ╚═════╝╚════╝╚═╝ ╚═╝╚═╝╚═╝      ╚═╝   ╚═════╝╚═════╝ ╚═╝

BANNER
  printf '  %bscriptest %s%b %b· мульти-тест сервера%b\n' \
    "${C_BOLD}" "$ver" "${C_RESET}" "${C_DIM}" "${C_RESET}"
  printf '  %bHost:%b %s %b· IP:%b %s %b· %s%b\n' \
    "${C_BOLD}" "${C_RESET}" "${host}" "${C_DIM}" "${C_RESET}" "${ip:-?}" "${C_DIM}" "${os}" "${C_RESET}"
  printf '  %b─────────────────────────────────────────────────%b\n' "${C_DIM}" "${C_RESET}"
}

clean_input() {
  local s="$1" oct
  [ -z "$s" ] && return 0
  command -v od >/dev/null 2>&1 || { printf '%s' "$s"; return 0; }
  oct="$(printf '%s' "$s" | od -v -A n -t u1 | LC_ALL=C awk '
    { for (k = 1; k <= NF; k++) B[++N] = $k + 0 }
    END {
      # Работаем с числами 0..255 вместо сырых байтов в awk (одинаково на mawk/gawk и x86_64/arm64).
      n = 0; i = 1
      while (i <= N) {
        b = B[i]
        if (b == 13) { i++; continue }
        # CSI-последовательности (стрелки, Delete, Home/End): ESC [ ... [A-Za-z~]
        if (b == 27 && i + 1 <= N && B[i + 1] == 91) {
          j = i + 2
          while (j <= N && ((B[j] >= 48 && B[j] <= 57) || B[j] == 59 || B[j] == 63)) j++
          if (j <= N && ((B[j] >= 65 && B[j] <= 90) || (B[j] >= 97 && B[j] <= 122) || B[j] == 126)) {
            i = j + 1; continue
          }
        }
        # SS3-последовательности (стрелки в application mode): ESC O [A-Za-z]
        if (b == 27 && i + 1 <= N && B[i + 1] == 79 && i + 2 <= N &&
            ((B[i + 2] >= 65 && B[i + 2] <= 90) || (B[i + 2] >= 97 && B[i + 2] <= 122))) {
          i += 3; continue
        }
        # Сырые BS (0x08) / DEL (0x7F): стираем предыдущий UTF-8 символ целиком.
        if (b == 8 || b == 127) {
          while (n > 0 && O[n] >= 128 && O[n] <= 191) n--
          if (n > 0) n--
          i++; continue
        }
        if (b < 32 && b != 9) { i++; continue }
        if (b < 128) { O[++n] = b; i++; continue }
        # Валидный 2/3/4-байтовый UTF-8 (без U+FFFD и битых обрывков вроде 0xD0).
        if (b >= 194 && b <= 223 && i + 1 <= N && B[i + 1] >= 128 && B[i + 1] <= 191) {
          O[++n] = b; O[++n] = B[i + 1]; i += 2; continue
        }
        if (b >= 224 && b <= 239 && i + 2 <= N &&
            B[i + 1] >= 128 && B[i + 1] <= 191 && B[i + 2] >= 128 && B[i + 2] <= 191 &&
            !(b == 224 && B[i + 1] < 160) && !(b == 237 && B[i + 1] > 159)) {
          if (!(b == 239 && B[i + 1] == 191 && B[i + 2] == 189)) {
            O[++n] = b; O[++n] = B[i + 1]; O[++n] = B[i + 2]
          }
          i += 3; continue
        }
        if (b >= 240 && b <= 244 && i + 3 <= N &&
            B[i + 1] >= 128 && B[i + 1] <= 191 && B[i + 2] >= 128 && B[i + 2] <= 191 &&
            B[i + 3] >= 128 && B[i + 3] <= 191 &&
            !(b == 240 && B[i + 1] < 144) && !(b == 244 && B[i + 1] > 143)) {
          O[++n] = b; O[++n] = B[i + 1]; O[++n] = B[i + 2]; O[++n] = B[i + 3]
          i += 4; continue
        }
        i++
      }
      lo = 1; hi = n
      while (lo <= hi && (O[lo] == 32 || O[lo] == 9)) lo++
      while (hi >= lo && (O[hi] == 32 || O[hi] == 9)) hi--
      for (k = lo; k <= hi; k++) printf "\\0%03o", O[k]
    }')"
  if [ -n "$oct" ]; then
    printf '%b' "$oct"
  fi
}

confirm() {
  local answer
  printf '%s [y/N]: ' "$1"
  IFS= LC_ALL=C read -r answer || return 1
  answer="$(clean_input "$answer")"
  case "$answer" in y|Y|yes|Yes|д|Д|да|Да) return 0 ;; *) return 1 ;; esac
}

offer_bbr() {
  if [ "$(sysctl_read net.ipv4.tcp_congestion_control)" = bbr ]; then
    info "BBR уже включён."
  elif confirm "Включить BBR + Cake навсегда (сохранится после перезагрузки)?"; then
    enable_bbr || warn "Продолжаю тесты без изменения алгоритма TCP."
  fi
}

utilities_menu() {
  local choice cc qd ipv6 bbr_on
  while true; do
    clear_screen
    cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
    qd="$(sysctl_read net.core.default_qdisc)"
    ipv6="$(sysctl_read net.ipv6.conf.all.disable_ipv6)"
    [ -n "$cc" ] || cc="?"
    [ -n "$qd" ] || qd="?"
    [ -n "$ipv6" ] || ipv6="?"
    case "$ipv6" in 0) ipv6="включён" ;; 1) ipv6="отключён" ;; esac
    bbr_on=0
    [[ "$cc" == bbr && -f "$BBR_CONF" ]] && bbr_on=1
    printf '\n  %bУтилиты%b · BBR — навсегда, IPv6 — до перезагрузки\n\n' "$C_BOLD" "$C_RESET"
    if (( bbr_on )); then
      printf '  1) BBR + Cake — включён (%s / %s) · выключить\n' "$cc" "$qd"
    else
      printf '  1) BBR + Cake — выключен (сейчас %s / %s) · включить\n' "$cc" "$qd"
    fi
    printf '  2) Отключить IPv6 (сейчас: %s)\n' "$ipv6"
    printf '  0) Назад\n\n  ▸ Выбор: '
    IFS= LC_ALL=C read -r choice || return
    choice="$(clean_input "$choice")"
    case "$choice" in
      1)
        if (( bbr_on )); then
          if confirm "Выключить BBR и вернуть прежний алгоритм?"; then disable_bbr; fi
        elif confirm "Включить BBR + Cake навсегда?"; then
          enable_bbr
        fi
        ;;
      2) disable_ipv6 ;;
      0|q|Q) return ;;
      *) continue ;;
    esac
    printf '\n  Enter — продолжить: '
    IFS= LC_ALL=C read -r _ || return
  done
}

menu() {
  local notice=""
  # Включаем iutf8 на TTY, чтобы Backspace стирал русские буквы целиком, а не по одному байту.
  [ -t 0 ] && stty iutf8 2>/dev/null || true
  while true; do
    clear_screen
    print_banner
    echo
    printf '  %bДоступные тесты%b\n' "${C_BOLD}" "${C_RESET}"
    echo
    local i=1 t id title tmo mins name desc
    for t in "${TESTS[@]}"; do
      IFS='|' read -r id title tmo <<< "$t"
      mins=$(( (tmo + 59) / 60 ))
      name="${title%% — *}"
      desc="${title#* — }"
      printf '  %b%2d)%b %s %b— %s · лимит %d мин%b\n' \
        "${C_OK}${C_BOLD}" "$i" "${C_RESET}" "${name}" \
        "${C_DIM}" "${desc}" "$mins" "${C_RESET}"
      i=$((i+1))
    done
    echo
    printf '  %b a)%b %sВсе основные тесты: 2–9, 13%s\n' \
      "${C_OK}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}"
    printf '  %b f)%b Быстрые тесты: 1, 10, 11, 12\n' "$C_OK" "$C_RESET"
    printf '  %b t)%b Telegram-тесты: 1, 2, 3, 6, 7, 10, 13, 14\n' "$C_OK" "$C_RESET"
    local screenshots="Скриншоты и ZIP" state="ВЫКЛ" state_color="$C_ERR"
    (( MAKE_ZIP )) || screenshots="Скриншоты (без ZIP)"
    if (( MAKE_PNG )); then state="ВКЛ"; state_color="$C_OK"; fi
    printf '  %b 0)%b %s: [%b%s%b]\n' "$C_BOLD" "$C_RESET" "$screenshots" "$state_color" "$state" "$C_RESET"
    local theme_label="ЧЁРНАЯ" theme_color="$C_DIM"
    if [[ "$THEME" == light ]]; then theme_label="БЕЛАЯ"; theme_color="${C_WHITE}${C_BOLD}"; fi
    printf '  %b c)%b Тема скриншотов: [%b%s%b]\n' "$C_BOLD" "$C_RESET" "$theme_color" "$theme_label" "$C_RESET"
    local anon_state="ВЫКЛ" anon_color="$C_ERR"
    if (( HIDE_IP )); then anon_state="ВКЛ"; anon_color="$C_OK"; fi
    printf '  %b p)%b Анонимность (скрыть IP): [%b%s%b]\n' "$C_BOLD" "$C_RESET" "$anon_color" "$anon_state" "$C_RESET"
    printf '  %b u)%b Утилиты (BBR, IPv6)\n' "${C_BOLD}" "${C_RESET}"
    printf '  %b q)%b Выход\n' "${C_BOLD}" "${C_RESET}"
    echo
    printf '  %b─────────────────────────────────────────────────%b\n' "${C_DIM}" "${C_RESET}"
    if [ -n "$notice" ]; then
      warn "$notice"
      notice=""
    fi
    if [[ -n "${last_report:-}" ]]; then
      printf '  %s\n' "$last_report"
    fi
    printf '  %b▸%b Номера через запятую или пункт меню: ' "${C_INFO}" "${C_RESET}"
    local choice
    IFS= LC_ALL=C read -r choice || return 1
    choice="$(clean_input "$choice")"
    case "$choice" in
      q|Q) clear_screen; info "Выход."; exit 0 ;;
      0|s|S) MAKE_PNG=$((1 - MAKE_PNG)) ;;
      c|C) if [[ "$THEME" == dark ]]; then THEME=light; else THEME=dark; fi ;;
      p|P) HIDE_IP=$((1 - HIDE_IP)) ;;
      u|U) utilities_menu ;;
      f|F) ONLY="$QUICK_TESTS" select_tests; return ;;
      t|T) ONLY="$TELEGRAM_TESTS" select_tests; return ;;
      a|A)
        if confirm_all; then
          select_tests
          return
        fi
        ;;
      '')
        ;;
      *)
        # Преобразуем номера в id
        local -a picked=()
        local item n bad=0
        IFS=',' read -r -a picked <<< "$choice"
        local -a mapped=()
        for item in "${picked[@]}"; do
          n="$(printf '%s' "$item" | tr -d ' \t')"
          if [[ "$n" =~ ^[0-9]+$ ]] && (( 10#$n >= 1 && 10#$n <= ${#TESTS[@]} )); then
            mapped+=("${TESTS[$((10#$n - 1))]%%|*}")
          else
            notice="Некорректный номер: $item"; bad=1
          fi
        done
        [ $bad -eq 0 ] && [ ${#mapped[@]} -gt 0 ] && { SELECTED=("${mapped[@]}"); return; }
        ;;
    esac
  done
}

confirm_all() {
  printf '%s\n' "${C_INFO}${C_DIM}Сетевые тесты расходуют трафик. Лимиты указаны на одну попытку; резервные тесты запускаются отдельно.${C_RESET}"
  confirm "Запустить все основные тесты без быстрых?"
}

# Выбор тестов по флагам или через меню + отсев неизвестных id
choose_tests() {
  if [ -n "$ONLY" ]; then
    select_tests
  else
    SELECTED=()
    menu || die "Нет ввода. Укажи --all или --only <id>."
  fi
  local -a valid=()
  local id
  for id in ${SELECTED[@]+"${SELECTED[@]}"}; do
    [[ ",$SKIP," == *",$id,"* ]] && continue
    if test_field "$id" tmo >/dev/null; then
      [[ " ${valid[*]:-} " == *" $id "* ]] || valid+=("$id")
    else warn "Неизвестный тест: $id"
    fi
  done
  [ ${#valid[@]} -gt 0 ] || die "Не выбран ни один известный тест: ${SELECTED[*]:-пусто}."
  SELECTED=("${valid[@]}")
}

# ----------------------------------------------------------------------------
# main
# ----------------------------------------------------------------------------

main() {
  parse_flags "$@"
  case "$THEME" in light|dark) ;; *) die "Тема должна быть light или dark." ;; esac
  if [ -n "$JSON_OUT" ] && [ -d "$JSON_OUT" ]; then
    die "Путь --json-out указывает на папку: $JSON_OUT"
  fi
  if (( NON_INTERACTIVE )) && [ -z "$ONLY" ]; then
    die "В неинтерактивном режиме укажи --quick, --all, --telegram или --only <id>."
  fi

  local json_fd_open=0
  if (( JSON_STDOUT )); then
    exec 3>&1 1>&2
    json_fd_open=1
    if [ ! -t 2 ]; then
      C_RESET=''; C_BOLD=''; C_DIM=''; C_OK=''; C_ERR=''; C_INFO=''; C_WHITE=''
    fi
  fi

  clear_screen
  info "scriptest v$VERSION"
  # apt/dnf не должны задавать вопросов из дочерних скриптов
  export DEBIAN_FRONTEND=noninteractive
  setup_privileges

  local interactive=0 report_status last_report="" LAST_ARCHIVE="" workdir="$OUT"
  if [ -z "$ONLY" ]; then
    interactive=1
    # При curl | bash stdin содержит код. Все интерактивные вопросы читаем из терминала.
    if [ ! -t 0 ]; then
      # сам exec при неудаче фатален для неинтерактивного bash, проверяем в подоболочке
      ( exec </dev/tty ) 2>/dev/null ||
        die "Нет терминала. Укажи --all или --only <id>."
      exec </dev/tty
    fi
  fi

  choose_tests
  detect_pkg
  trap cleanup_all EXIT
  trap 'cleanup_all; exit 130' INT
  trap 'cleanup_all; exit 143' TERM

  if (( ! NON_INTERACTIVE )); then
    if [ -t 0 ]; then
      offer_bbr
    elif [[ $- == *s* && -t 1 ]] && ( exec </dev/tty ) 2>/dev/null; then
      # При curl | bash -s -- ... stdin занят кодом скрипта.
      offer_bbr </dev/tty
    fi
  fi

  while true; do
    local dep_rc=0
    (umask 022; install_deps) || dep_rc=$?
    (( dep_rc == 130 )) && exit 130
    # Прогреваем кэши после install_deps, чтобы свежеустановленный coreutils сразу подхватился.
    [[ "$T_K" == 1 ]] || T_K=""
    [[ "$T_FG" == 1 ]] || T_FG=""
    [[ "$STDBUF_OK" == 1 ]] || STDBUF_OK=""
    timeout_has_k || true; timeout_has_fg || true; stdbuf_ok || true
    umask 077
    RESULTS=()
    TESTS_ELAPSED=0
    RUN_ELAPSED=""
    JSON_VERDICT=""
    local run_start=$SECONDS
    REPORT_IMAGES=()
    setup_workdir
    ensure_renderer || warn "Не удалось подготовить рендерер. Сохраню текстовые логи."
    render_pngs sysinfo.txt

    info "Тестов к запуску: ${#SELECTED[@]} (${SELECTED[*]})"
    TEST_TOTAL=${#SELECTED[@]}
    TEST_NO=0
    local id
    for id in "${SELECTED[@]}"; do
      TEST_NO=$((TEST_NO + 1))
      run_test_by_id "$id"
    done

    make_verdict
    make_summary
    report_status=0
    if (( STRICT && TESTS_OK < ${#SELECTED[@]} )); then report_status=1; fi
    RUN_ELAPSED=$((SECONDS - run_start))
    local zip_status=0
    make_zip || zip_status=$?
    (( zip_status == 0 )) || report_status=$zip_status
    if (( JSON_STDOUT )) || [ -n "$JSON_OUT" ]; then
      local json_status=0
      emit_json "$zip_status" || json_status=$?
      (( json_status == 0 )) || report_status=$json_status
    fi
    if (( ! interactive )); then
      if (( json_fd_open )); then exec 1>&3 3>&-; fi
      return "$report_status"
    fi
    local run_dur
    run_dur="$(format_duration "$RUN_ELAPSED")"
    if (( zip_status == 0 && TESTS_OK == TEST_TOTAL )); then
      if [[ -n "${LAST_ARCHIVE:-}" ]]; then
        last_report="${C_OK}Скрипт успешно завершен через ${run_dur}. Файл со скриншотами лежит в ${LAST_ARCHIVE} ✓${C_RESET}"
      else
        last_report="${C_OK}Скрипт успешно завершен через ${run_dur}. Файлы отчёта лежат в ${OUT} ✓${C_RESET}"
      fi
    else
      if [[ -n "${LAST_ARCHIVE:-}" && "$zip_status" -eq 0 ]]; then
        last_report="${C_ERR}Скрипт завершен с ошибкой (${TESTS_OK}/${TEST_TOTAL}) через ${run_dur}. Файл со скриншотами лежит в ${LAST_ARCHIVE} ✗${C_RESET}"
      else
        last_report="${C_ERR}Скрипт завершен с ошибкой (${TESTS_OK}/${TEST_TOTAL}) через ${run_dur}. Файлы отчёта: ${OUT} ✗${C_RESET}"
      fi
    fi
    if (( ! MAKE_PNG )); then
      printf '\n  %s\n' "$last_report"
      printf '\n  %bEnter%b — перейти в главное меню · %bCtrl+C%b — выйти из скрипта: ' \
        "${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}"
      IFS= LC_ALL=C read -r _ || exit 0
    fi
    choose_tests
    OUT="$workdir"
    OUT_CREATED=0
    # Повторный запуск в занятом --workdir не должен затереть прошлый отчёт.
    if [[ -n "$OUT" ]] && ! (shopt -s dotglob nullglob; files=("$OUT"/*); ((${#files[@]} == 0))); then
      OUT="$(mktemp -d -- "$workdir/scriptest-XXXXXX")" || die "Не удалось создать папку в $workdir."
      OUT_CREATED=1
    fi
  done
}

if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  main "$@"
fi
