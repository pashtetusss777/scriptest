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
VERSION="0.4.5"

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
MAKE_PNG=1
MAKE_ZIP=1
STRICT=0
QUICK_TESTS="sysbench,steal,ram,net-quality"
TELEGRAM_TESTS="sysbench,ipcheck,ipregion,speed-ru,speed-world,steal,rkn"
ASK_BBR=0
TEST_NO=0
TEST_TOTAL=0
ONLY=""                # список id через запятую
SKIP=""                # список id через запятую
OUT=""                 # рабочая папка (задаётся позже)
OUT_CREATED=0
RENDER_BIN=""
RENDER_DIR=""
declare -a REPORT_LOGS=() REPORT_IMAGES=()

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
  -a, --all              все основные тесты без быстрых (в терминале спросит про BBR)
  -f, --quick            быстрая проверка: $QUICK_TESTS
      --telegram         Telegram-тесты: $TELEGRAM_TESTS
  -o, --only <ids>       только выбранные тесты (через запятую), например: --only sysbench,yabs
  -s, --skip <ids>       пропустить указанные тесты
  -l, --list             показать список тестов и выйти
  -t, --theme <name>     тема скриншотов: dark (по умолчанию) | light
      --no-png           не генерировать скриншоты
      --no-zip           не собирать zip-архив
      --workdir <dir>    рабочая папка для результатов
      --strict           код 1 при ошибке, неполном или пропущенном тесте
      --banner           показать баннер и выйти
  -h, --help             эта справка
  -v, --version          версия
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
    printf '  %2d) %s\n' "$i" "$title"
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
    warn "Запущено не от root, и sudo не найден. Часть тестов может не работать (YABS требует root)."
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
  local bin=""
  if command -v ip >/dev/null 2>&1; then bin="ip"
  elif [ -x /usr/sbin/ip ]; then bin="/usr/sbin/ip"
  elif [ -x /sbin/ip ]; then bin="/sbin/ip"
  fi
  [ -n "$bin" ] || return 0
  "$bin" route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}'
}

set_qdisc() {
  local dev="$1" q="$2" bin=""
  [ -n "$dev" ] || return 0
  if command -v tc >/dev/null 2>&1; then bin="tc"
  elif [ -x /usr/sbin/tc ]; then bin="/usr/sbin/tc"
  elif [ -x /sbin/tc ]; then bin="/sbin/tc"
  fi
  [ -n "$bin" ] || return 0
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
     ! $SUDO chmod 644 "$tmp" || ! $SUDO mv -fT -- "$tmp" "$BBR_CONF"; then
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
  local peer address previous
  IFS=' ' read -r peer _ address _ <<< "${SSH_CONNECTION:-}"
  if [[ "$peer" == *:* || "$address" == *:* ]]; then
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

pkg_run() {
  local label="$1" limit="$2"; shift 2
  local log rc=0 pid start=$SECONDS elapsed i=0 frames n tty=0
  local -a cmd=("$@")
  PKG_ERR=""
  log="$(mktemp)" || return 1
  if command -v timeout >/dev/null 2>&1; then
    if timeout_has_k; then cmd=(timeout -k 10 "$limit" "${cmd[@]}")
    else cmd=(timeout "$limit" "${cmd[@]}"); fi
  fi
  [ -t 1 ] && tty=1
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *UTF-8*|*utf-8*|*UTF8*|*utf8*) frames="⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏" ;;
    *)                             frames="|/-\\" ;;
  esac
  n=${#frames}
  "${cmd[@]}" </dev/null >"$log" 2>&1 &
  pid=$!
  trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; rm -f -- "$log"; [ -t 1 ] && printf "\r\033[2K"; exit 130' INT TERM
  while kill -0 "$pid" 2>/dev/null; do
    if (( tty )); then
      elapsed=$((SECONDS - start))
      printf '\r\033[2K  %b%s%b %s  %b%02d:%02d%b' \
        "${C_WHITE}${C_BOLD}" "${frames:i%n:1}" "${C_RESET}" \
        "$label" "${C_DIM}" "$((elapsed / 60))" "$((elapsed % 60))" "${C_RESET}"
      i=$((i + 1))
    fi
    sleep 0.2
  done
  wait "$pid" || rc=$?
  trap - INT TERM
  if (( tty )); then printf '\r\033[2K'; fi
  if (( rc != 0 )); then
    PKG_ERR="$(awk 'NF {last=$0} END {print last}' "$log" 2>/dev/null || true)"
    if (( rc == 124 || rc == 137 )) && [ -z "$PKG_ERR" ]; then PKG_ERR="таймаут (${limit}с)"; fi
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
  if pkg_run "$label" 120 $SUDO "$PKG" install "${opts[@]}" "$@"; then
    return 0
  fi
  # На VPS с битым IPv6 зеркала dnf зависают до таймаута — повторяем по IPv4.
  if [[ "$PKG" == dnf ]]; then
    pkg_run "$label (IPv4)" 120 $SUDO "$PKG" install "${opts[@]}" --setopt=ip_resolve=4 "$@" && return 0
  fi
  return 1
}

install_deps() {
  local cmd pkg id need_sysbench=0
  local -a commands=(curl timeout) need=() install=()
  (( MAKE_PNG && MAKE_ZIP )) && commands+=(zip unzip)
  for id in "${SELECTED[@]}"; do
    case "$id" in
      sysbench|ram) command -v sysbench >/dev/null || need_sysbench=1 ;;
      net-quality) commands+=(ping) ;;
      geocheck) commands+=(tar) ;;
      rkn) commands+=(wget nslookup nc openssl python3 ss) ;;
      ipcheck|ipregion|dpi|insta|speed-*|yabs) commands+=(wget jq bc nc dig ip) ;;
    esac
  done
  for cmd in "${commands[@]}"; do
    command -v "$cmd" >/dev/null && continue
    pkg="$cmd"
    case "$cmd:$PKG" in
      timeout:*) pkg=coreutils ;;
      ping:apt) pkg=iputils-ping ;; ping:*) pkg=iputils ;;
      nc:dnf|nc:yum) pkg=nmap-ncat ;; nc:pacman) pkg=gnu-netcat ;; nc:*) pkg=netcat-openbsd ;;
      dig:apt|nslookup:apt) pkg=dnsutils ;; dig:pacman|nslookup:pacman) pkg=bind ;;
      dig:apk|nslookup:apk) pkg=bind-tools ;; dig:*|nslookup:*) pkg=bind-utils ;;
      ip:dnf|ip:yum|ss:dnf|ss:yum) pkg=iproute ;; ip:*|ss:*) pkg=iproute2 ;;
      python3:pacman) pkg=python ;;
    esac
    [[ " ${need[*]} " == *" $pkg "* ]] || need+=("$pkg")
  done
  [[ "$PKG" == pacman ]] && need_sysbench=0
  (( ${#need[@]} || need_sysbench )) || return 0
  if [ -n "$SUDO" ]; then
    $SUDO -v || warn "Не удалось получить права sudo для установки пакетов."
  fi
  case "$PKG" in
    apt) install=(apt-get install -y)
      pkg_run "Обновляю индекс apt" 120 $SUDO apt-get update -y ||
        warn "Не удалось обновить индекс apt${PKG_ERR:+: $PKG_ERR}." ;;
    dnf|yum) install=("$PKG" install -y) ;;
    pacman) install=(pacman -S --noconfirm --needed) ;;
    zypper) install=(zypper --non-interactive install) ;;
    apk) install=(apk add) ;;
    *) warn "Пакетный менеджер не определён."; return 0 ;;
  esac
  if (( ${#need[@]} )); then
    info "Устанавливаю зависимости: ${need[*]}"
    if [[ "$PKG" == dnf || "$PKG" == yum ]]; then
      dnf_install "Устанавливаю: ${need[*]}" "${need[@]}" ||
        warn "Не удалось установить ${need[*]} через $PKG${PKG_ERR:+: $PKG_ERR}."
    else
      pkg_run "Устанавливаю: ${need[*]}" 180 $SUDO "${install[@]}" "${need[@]}" ||
        warn "Не удалось установить часть пакетов через $PKG${PKG_ERR:+: $PKG_ERR}."
    fi
  fi
  if (( need_sysbench )); then
    if [[ "$PKG" == dnf || "$PKG" == yum ]]; then
      if ! rpm -q epel-release >/dev/null 2>&1; then
        info "Подключаю репозиторий EPEL для sysbench..."
        dnf_install "Подключаю EPEL" epel-release ||
          warn "Не удалось подключить EPEL${PKG_ERR:+: $PKG_ERR}."
      fi
      info "Устанавливаю зависимость: sysbench"
      dnf_install "Устанавливаю: sysbench" sysbench ||
        warn "Не удалось установить sysbench${PKG_ERR:+: $PKG_ERR}."
    else
      info "Устанавливаю зависимость: sysbench"
      pkg_run "Устанавливаю: sysbench" 180 $SUDO "${install[@]}" sysbench ||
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
      hash=22ae0744ee9b678c69bb33d684f68dbf79970119a61c8b65857b5bc7fe3aed06 ;;
    Linux/aarch64|Linux/arm64)
      asset=scriptest-render-linux-arm64
      hash=7157b0d96bc18727c2b8dffdb39e0dc643b3af604040ec610fee0f2696cad737 ;;
    *) warn "Нет рендерера для $os/$arch. Оставлю текстовые логи."; return 1 ;;
  esac
  RENDER_DIR="$(mktemp -d)" || return 1
  url="https://github.com/pashtetusss777/scriptest/releases/download/renderer-v6/$asset"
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
  if [ -z "$OUT" ]; then
    OUT="$(mktemp -d "$PWD/scriptest-$(date +%Y%m%d-%H%M%S)-XXXXXX")" ||
      die "Не удалось создать папку отчёта."
    OUT_CREATED=1
  else
    mkdir -p -- "$OUT" || die "Не удалось создать папку: $OUT"
    OUT="$(cd -- "$OUT" && pwd -P)" || die "Не удалось открыть папку отчёта."
    (shopt -s dotglob nullglob; files=("$OUT"/*); ((${#files[@]} == 0))) ||
      die "Укажи пустую папку для отчёта: $OUT"
  fi
  info "Результаты: $OUT"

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
  ip="$(curl -4 -fs --max-time 10 https://ifconfig.me 2>/dev/null || curl -4 -fs --max-time 10 https://api.ipify.org 2>/dev/null || echo 'unknown')"
  kernel="$(uname -r)"
  virt="$(systemd-detect-virt 2>/dev/null)" || true
  [ -n "$virt" ] || virt="?"

  {
    echo "scriptest v$VERSION"
    echo "Hostname : $(hostname 2>/dev/null || echo '?')"
    echo "IP       : $ip"
    echo "OS       : $os_pretty"
    echo "Kernel   : $kernel"
    echo "Virt     : $virt"
    echo "CPU      : $cpu_model ($cores vCPU)"
    echo "RAM      : ${ram_gb} GB"
    echo "Disk /   : $disk"
    echo "TCP CC   : $(sysctl_read net.ipv4.tcp_congestion_control || echo '?')"
    echo "Date     : $(date -u '+%Y-%m-%d %H:%M UTC')"
  } > "$SYSINFO_FILE" || die "Не удалось записать $SYSINFO_FILE"

  cat "$SYSINFO_FILE"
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
  awk '
  BEGIN {
    esc = sprintf("%c", 27); cr = sprintf("%c", 13); bs = sprintf("%c", 8)
    nb = 0; cur = ""
  }
  # Текст в текущую строку; backspace удаляет предыдущий символ (с учётом UTF-8).
  function put(s,   p, pre, i, b) {
    # CR возвращает курсор в начало строки: остаётся только последний кадр.
    while ((p = index(s, cr)) > 0) { cur = ""; s = substr(s, p + 1) }
    while ((p = index(s, bs)) > 0) {
      pre = substr(s, 1, p - 1)
      i = length(pre)
      while (i > 0) { b = substr(pre, i, 1); if (b < "\200" || b > "\277") break; i-- }
      if (i > 0) i--
      s = substr(pre, 1, i) substr(s, p + 1)
    }
    cur = cur s
  }
  # Скрипты рисуют баннеры/прогресс, а затем стирают их курсором вверх.
  # Без этого реклама IPQuality остаётся в логе и портит скриншот.
  function cursor_up(n) {
    while (n-- > 0) {
      if (cur != "") cur = ""
      else if (nb > 0) nb--
    }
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
    for (i = 1; i <= nb; i++) { gsub(/\007/, "", buf[i]); print buf[i] }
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
    cd -- "$work" || exit 125
    local runner=''
    trap '[[ -z "$runner" ]] || kill -KILL -- "-$runner" 2>/dev/null; wait 2>/dev/null; if [ -t 1 ]; then printf "\r\033[2K\033[0m"; fi; exit 130' INT TERM
    set -m
    # timeout у GNU уводит ребёнка в свою группу (setpgid): --foreground держит
    # его в группе раннера, иначе kill по группе после Ctrl+C его не достанет.
    # Запускаем сам бинарник: фон с функцией-обёрткой сломал бы группу раннера.
    local -a timeout_cmd=(timeout)
    if timeout_has_k; then timeout_cmd+=(-k 15); fi
    if timeout_has_fg; then timeout_cmd+=(--foreground); fi
    timeout_cmd+=("$tmo")
    if stdbuf_ok; then timeout_cmd+=(stdbuf -oL -eL); fi
    : > raw || exit 125
    TMPDIR="$work" "${timeout_cmd[@]}" bash -o pipefail -c "$cmd" </dev/null > raw 2>&1 &
    runner=$!
    set +m
    show_live "$runner" "$label" "$tmo" < raw
    wait "$runner"; rc=$?
    # --foreground сигналит только оболочке. Потомки ещё могут писать в raw.
    if (( rc == 124 || rc == 137 || rc == 143 )); then
      kill -KILL -- "-$runner" 2>/dev/null || true
    fi
    runner=''
    sanitize_stream < raw >> "$log" || exit 125
    exit "$rc"
  )
}

# status_from_rc <rc> <log>
status_from_rc() {
  local rc="$1" log="$2"
  if (( rc == 124 || rc == 137 )); then printf 'TIMEOUT'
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

  : > "$log" || die "Не удалось подготовить $log"
  info ">> $title (лимит $(format_duration "$tmo"))"
  start=$SECONDS
  local label="$title"
  if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
    label="[$TEST_NO/$TEST_TOTAL] ${title%% — *}"
  fi
  run_job "$id" "$label" "$tmo" "$cmd" "$log"
  rc=$?
  if (( rc == 130 )); then rm -f -- "$log"; exit 130; fi
  if (( rc == 125 )); then die "Не удалось запустить тест или сохранить вывод в $log"; fi
  local elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + elapsed))
  duration="$(format_duration "$elapsed")"
  status="$(status_from_rc "$rc" "$log")"
  if [[ "$id" == net-quality && "$rc" == 3 ]]; then status=PARTIAL; fi
  announce_result "$id" "$rc" "$status" "$duration"
  printf '\n[scriptest] %s · %s\n' "$status" "$duration" >> "$log" ||
    die "Не удалось дописать $log"
  [[ " ${REPORT_LOGS[*]} " == *" $id.txt "* ]] || REPORT_LOGS+=("$id.txt")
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
    : > "$log" || die "Не удалось подготовить $log"
    label="${title%% — *} — $name"
    if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
      label="[$TEST_NO/$TEST_TOTAL] $label"
    fi
    part_start=$SECONDS
    # Код 60 у curl означает ошибку TLS, у IPQuality — отсутствие IPv6.
    run_job "ipcheck-$fam" "$label" "$rem" \
      "curl -fsSL https://ip.check.place > ipcheck.sh || exit 1; bash ipcheck.sh -p -l en $flag 2>/dev/null" "$log"
    rc=$?
    if (( rc == 130 )); then exit 130; fi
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
    if [[ "$pstatus" != OK && "$bad_rc" -eq 0 ]]; then bad_rc=$rc; fi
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
  elif [[ "$status" != OK && " ${statuses[*]} " == *" OK "* ]]; then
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
  : > "$full" || die "Не удалось подготовить $full"
  info ">> $title (лимит $(format_duration "$tmo"))"
  start=$SECONDS
  label="$title"
  if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
    label="[$TEST_NO/$TEST_TOTAL] ${title%% — *}"
  fi
  run_job geocheck "$label" "$tmo" "$cmd" "$full"
  rc=$?
  if (( rc == 130 )); then rm -f -- "$full"; exit 130; fi
  if (( rc == 125 )); then rm -f -- "$full"; die "Не удалось запустить тест или сохранить вывод в $full"; fi
  elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + elapsed))
  duration="$(format_duration "$elapsed")"
  status="$(status_from_rc "$rc" "$full")"
  announce_result geocheck "$rc" "$status" "$duration"
  write_geocheck_parts "$full" "$status" "$duration"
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

  if [[ "${RESULTS[-1]}" != "$id|OK|"* ]]; then
    warn "Первичный скрипт для '$id' не дал результата — пробую фоллбек."
    run_test "$id-fallback" "Резервный тест — ${title#* — }" "$tmo" "$fallback"
  fi
}

# Эти функции выполняются внутри run_job в отдельной группе процессов.
bench_steal() {
  export LC_ALL=C
  local i
  {
    for ((i=0; i<=5; i++)); do
      head -n 1 /proc/stat || return 1
      (( i == 5 )) || sleep 1
    done
  } | awk '
    $1 != "cpu" || NF < 9 {exit 1}
    {
      # Поля guest уже учтены в user/nice.
      total=0; for(i=2;i<=9;i++) total+=$i
      if (NR>1) {
        dt=total-prev; ds=$9-old
        if (dt<=0 || ds<0 || ds>dt) exit 1
        pct=100*ds/dt; if(pct>peak) peak=pct
        ticks+=dt; stolen+=ds
        printf "  %d s    %.2f%%\n",NR-1,pct
        fflush()
      }
      prev=total; old=$9
    }
    END {
      if(NR!=6 || !ticks) exit 1
      printf "\n  CPU Steal: %.2f%%  ·  max %.2f%%\n",100*stolen/ticks,peak
    }'
}

bench_ram() {
  export LC_ALL=C
  local op
  for op in read write; do
    sysbench memory --threads=1 --memory-block-size=32M --memory-total-size=4096G \
      --time=3 --memory-oper="$op" run |
      awk -v op="$op" '
        /MiB transferred/ && match($0, /[0-9.]+ MiB\/sec/) {
          rate=substr($0,RSTART,RLENGTH)+0
          printf "  %-6s  %.2f MiB/s\n",op,rate
        }
        END {if(!rate) exit 1}' || { echo "Не удалось измерить $op."; return 1; }
  done
  echo '  sysbench · 1 поток · блок 32 МиБ · до 3 с на операцию'
}

bench_quality() {
  export LC_ALL=C
  local theme="${THEME:-dark}" start=$SECONDS dir total replies=0 i idx
  local -a mirrors=(
    "··|Cloudflare|cf-anycast|speed.cloudflare.com|https://speed.cloudflare.com/__down?bytes=25000000|https://speed.cloudflare.com/__up"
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

  # Фаза 1: параллельный замер RTT, джиттера, потерь и выборки для спарклайна.
  for ((i=0; i<total; i++)); do
    (
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$i]}"
      raw="$(ping -n -c 10 -i 0.25 -W 2 "$host" 2>&1)" || true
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
      if [ -z "$parsed" ]; then
        raw="$(ping -n -c 5 -W 2 "$host" 2>&1)" || true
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
      fi
      if [ -z "$parsed" ] && command -v curl >/dev/null 2>&1; then
        tlog=""
        for _ in 1 2 3 4 5 6; do
          tc="$(curl -sS -o /dev/null --connect-timeout 2 --max-time 2 -w '%{time_connect}' "https://$host/" 2>/dev/null || true)"
          tlog+="$tc"$'\n'
        done
        parsed="$(awk '
          /^[0-9.]+$/ && $1+0 > 0 {
            t=$1*1000
            if (n) jitter += (t>last ? t-last : last-t)
            if (!n || t<mn) mn=t
            last=t; sum+=t; n++
            s = (s=="" ? sprintf("%.2f", t) : s "," sprintf("%.2f", t))
          }
          END {
            if (n<2) exit 1
            printf "%.2f\t%.2f\t%.2f\t%.1f\t%s\ttcp\n", sum/n, mn, jitter/(n-1), 100*(6-n)/6, s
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
  local bloat="" bloat_done=0 bloat_host="" bloat_idle="" bloat_pid="" t0 t1 s
  if command -v curl >/dev/null 2>&1; then
    for k in "${dl_order[@]}"; do
      (( SECONDS - start >= 34 )) && break
      idx="${ok_idx[$k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      [ -n "$dl" ] || continue
      bloat_pid=""
      if (( ! bloat_done )) && [[ "${ok_meth[$k]}" == icmp ]]; then
        bloat_host="$host"; bloat_idle="${ok_avg[$k]}"
        ping -n -c 14 -i 0.2 -W 1 "$bloat_host" > "$dir/bloat.ping" 2>&1 &
        bloat_pid=$!
      fi
      read -r t0 _ < /proc/uptime
      local -a pids=()
      for s in 1 2 3 4; do
        curl -sSL -o /dev/null --connect-timeout 2 --max-time 2.5 \
          -w '%{http_code} %{size_download} %{time_starttransfer} %{time_total}\n' \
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
            if (eff < 0.20) eff = (wall > 0.20 ? wall : 0.20)
            printf "OK\t%.1f\n", (tot * 8.0) / (eff * 1000000.0)
          } else if (err) {
            printf "ERR\tHTTP %d\n", err
          }
        }')"
      rm -f -- "$dir"/dl-*
      if [[ "$res" == OK$'\t'* ]]; then
        ok_dl[$k]="${res#OK$'\t'}"
        if [ -n "$bloat_pid" ] && (( ! bloat_done )); then
          bloat_done=1
          bloat="$(awk -v idle="$bloat_idle" '
            /bytes from/ && match($0, /time[=<][0-9.]+/) {
              sum += substr($0, RSTART+5, RLENGTH-5)+0; n++
            }
            END {
              if (n>=2) { d = sum/n - idle; if (d<0) d=0; printf "%.1f", d }
            }' "$dir/bloat.ping" 2>/dev/null || true)"
        fi
      elif [[ "$res" == ERR$'\t'* ]]; then
        ok_err[$k]="${res#ERR$'\t'}"
      fi
    done

    # Фаза 3: многопоточный тест отдачи на Cloudflare (4 потока × 4 МиБ).
    local cf_k=-1
    for ((k=0; k<replies; k++)); do
      idx="${ok_idx[$k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      if [[ -n "$ul" ]]; then cf_k=$k; break; fi
    done
    if (( cf_k >= 0 && SECONDS - start < 46 )); then
      idx="${ok_idx[$cf_k]}"
      IFS='|' read -r cc city tag host dl ul <<< "${mirrors[$idx]}"
      if dd if=/dev/zero of="$dir/up.bin" bs=1M count=4 2>/dev/null; then
        read -r t0 _ < /proc/uptime
        for s in 1 2 3 4; do
          curl -sS -o /dev/null --connect-timeout 2 --max-time 3.5 -X POST --data-binary "@$dir/up.bin" \
            -w '%{http_code} %{size_upload} %{time_starttransfer} %{time_total}\n' \
            "$ul" > "$dir/ul-$s" 2>/dev/null &
        done
        wait
        read -r t1 _ < /proc/uptime
        res="$(cat "$dir"/ul-1 "$dir"/ul-2 "$dir"/ul-3 "$dir"/ul-4 2>/dev/null | awk -v t0="$t0" -v t1="$t1" '
          {
            code=$1+0; bytes=$2+0
            if (code>=200 && code<300 && bytes>0) tot += bytes
          }
          END {
            if (tot >= 65536) {
              wall = t1 - t0
              if (wall < 0.20) wall = 0.20
              printf "%.1f", (tot * 8.0) / (wall * 1000000.0)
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
    function box(s,   p) {
      p = W - 2 - vislen(s); if (p < 0) p = 0
      print color("│", bdr) "  " s rep(" ", p) color("│", bdr)
    }
    function bar(pct, mode,   len, filled, i, out, t, r, g, b) {
      len = 22
      if (pct < 0) pct = 0; if (pct > 1) pct = 1
      filled = int(pct * len + 0.5)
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
          out = out color((i == filled && filled < len ? "╸" : "━"), "38;2;" r ";" g ";" b)
        } else {
          out = out color("─", track)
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
    function ccColor(cc) {
      if (cc == "··") return goldC
      if (cc == "RU") return violC
      if (cc == "US") return skyC
      if (cc == "SG" || cc == "JP") return tealC
      return cyanC
    }
    function fmtMs(x) {
      if (x < 10) return sprintf("%.1f мс", x)
      return sprintf("%.0f мс", x)
    }
    BEGIN {
      W = 84
      split("▁ ▂ ▃ ▄ ▅ ▆ ▇ █", spk, " ")
      split("F D C B A A+", letter, " ")
      if (theme == "light") {
        bdr = "38;2;182;186;196"; track = "38;2;212;216;224"; dim = "38;2;108;116;130"
        htitle = "1;38;2;36;42;52"; iconC = "1;38;2;14;116;144"
        okC = "38;2;22;138;66"; warnC = "38;2;176;92;14"; badC = "38;2;198;36;48"
        cyanC = "1;38;2;14;116;144"; violC = "1;38;2;109;40;217"; skyC = "1;38;2;29;78;216"
        tealC = "1;38;2;15;118;110"; goldC = "1;38;2;161;98;7"; bright = "1;38;2;31;35;40"
        badge[6]="1;38;2;255;255;255;48;2;109;40;217"; badge[5]="1;38;2;255;255;255;48;2;22;138;66"
        badge[4]="1;38;2;255;255;255;48;2;100;132;34"; badge[3]="1;38;2;255;255;255;48;2;194;106;18"
        badge[2]="1;38;2;255;255;255;48;2;198;68;28";  badge[1]="1;38;2;255;255;255;48;2;185;28;28"
        badge[0]="1;38;2;255;255;255;48;2;100;114;136"
        r1dl=14; g1dl=116; b1dl=144; r2dl=22; g2dl=163; b2dl=74
        r1ul=79; g1ul=70;  b1ul=229; r2ul=14; g2ul=165; b2ul=233
        r1bl=22; g1bl=163; b1bl=74;  r2bl=217; g2bl=119; b2bl=6
      } else {
        bdr = "38;2;74;82;100"; track = "38;2;54;60;74"; dim = "38;2;140;150;172"
        htitle = "1;38;2;230;234;242"; iconC = "1;38;2;70;206;218"
        okC = "38;2;92;224;125"; warnC = "38;2;242;190;76"; badC = "38;2;255;107;122"
        cyanC = "1;38;2;96;210;224"; violC = "1;38;2;196;156;255"; skyC = "1;38;2;120;176;255"
        tealC = "1;38;2;86;220;186"; goldC = "1;38;2;242;198;88"; bright = "1;38;2;238;242;248"
        badge[6]="1;38;2;255;255;255;48;2;124;58;237"; badge[5]="1;38;2;14;26;18;48;2;74;214;114"
        badge[4]="1;38;2;20;28;10;48;2;152;204;62";    badge[3]="1;38;2;30;22;8;48;2;228;172;52"
        badge[2]="1;38;2;255;255;255;48;2;212;84;52";  badge[1]="1;38;2;255;255;255;48;2;196;48;64"
        badge[0]="1;38;2;226;232;244;48;2;64;74;94"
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
      # Итоговая оценка блока сети по шкале scriptest.
      qGrade = min(low(maxLoss, 0, 0, 0, 10, 20), low(repJit, 1, 3, 8, 15, 30))
      if (bestDl > 0) {
        spd = (bestUl > 0 ? min(bestDl, bestUl) : bestDl)
        sGrade = high(spd, 2000, 900, 500, 200, 50)
        netG = min(sGrade, qGrade)
      } else {
        netG = qGrade
      }
      gLbl = " Сеть " (netG ? letter[netG] : "—") " "
      hdrL = color("◈", iconC) " " color("Качество сети", htitle) color(" · узлы и скорость", dim)
      fill = W - 6 - vislen(hdrL) - vislen(gLbl)
      if (fill < 2) fill = 2
      print color("╭─ ", bdr) hdrL " " color(rep("─", fill), bdr) " " color(gLbl, badge[netG]) color(" ─╮", bdr)
      box("")

      # Полосы загрузки, отдачи и буферблоата (если удалось измерить).
      scaleMbps = (bestDl > 2500 || bestUl > 2500 ? 10000 : bestDl > 1100 || bestUl > 1100 ? 2500 : 1000)
      if (bestDl > 0) {
        dlMark = (bestDl >= 500 ? color("✓", okC) : bestDl >= 150 ? color("·", warnC) : color("✗", badC))
        box(padR(color("↓ Загрузка", bright), 14) bar(bestDl / scaleMbps, "dl") "  " \
            padL(color(sprintf("%.0f Мбит/с", bestDl), bright), 11) "  " dlMark "  " color(bestDlCity " · лучший узел", dim))
      } else {
        box(padR(color("↓ Загрузка", dim), 14) bar(0, "dl") "  " \
            padL(color("—", dim), 11) "     " color("не измерялась", dim))
      }
      if (bestUl > 0) {
        ulMark = (bestUl >= 500 ? color("✓", okC) : bestUl >= 150 ? color("·", warnC) : color("✗", badC))
        box(padR(color("↑ Отдача", bright), 14) bar(bestUl / scaleMbps, "ul") "  " \
            padL(color(sprintf("%.0f Мбит/с", bestUl), bright), 11) "  " ulMark "  " color(bestUlTag " · 4 потока", dim))
      }
      if (bloat != "") {
        bl = bloat + 0
        blG = low(bl, 15, 30, 60, 120, 250)
        blMark = (bl <= 30 ? color("✓", okC) : bl <= 80 ? color("·", warnC) : color("✗", badC))
        blPct = (bl <= 150 ? bl / 150.0 : 1.0)
        if (blPct < 0.08) blPct = 0.08
        box(padR(color("≈ Буферблоат", bright), 14) bar(blPct, "bl") "  " \
            padL(color(sprintf("+%.0f мс", bl), bl<=30?okC:bl<=80?warnC:badC), 11) "  " blMark "  " \
            color("класс " letter[blG] " · под нагрузкой", dim))
      }

      box("")
      secTitle = "Узлы (" n "/" total ")"
      box(color("── " secTitle " " rep("─", W - 8 - vislen(secTitle)), bdr))
      box(color(padR("РЕГ", 5) padR("УЗЕЛ", 21) " " padL("ПИНГ", 8) "  " padR("ДИНАМИКА", 10) "  " padL("ДЖИТТЕР", 7) "  " padL("ПОТЕРИ", 6) "  " padL("↓ Мбит", 6) "  " padL("↑ Мбит", 6), dim))

      for (i = 1; i <= n; i++) {
        cTag = color(padR(cc[i], 2), ccColor(cc[i]))
        nameMax = 20 - vislen(tag[i])
        cityTxt = (nameMax >= 4 ? viscut(city[i], nameMax) : viscut(city[i], 10))
        nodeCol = padR(color(cityTxt, bright) " " color(tag[i], dim), 21)
        rttCol = padL(color(fmtMs(avg[i]), avg[i]<=40?bright:avg[i]<=120?"":dim), 8)
        spkCol = spark(samp[i], mn[i])
        jitCol = padL(color(sprintf("%.1f мс", jit[i]), jit[i]<=3?okC:jit[i]<=15?warnC:badC), 7)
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
          ulCol = padL(color("·", track), 6)
        }
        box(cTag "   " nodeCol " " rttCol "  " spkCol "  " jitCol "  " lossCol "  " dlCol "  " ulCol)
      }

      if (na > 0) {
        naStr = ""
        for (i = 1; i <= na && i <= 4; i++) naStr = naStr (naStr ? ", " : "") naCity[i]
        if (na > 4) naStr = naStr " (+" (na - 4) ")"
        box(color("··   Недоступны: " naStr, dim))
      }

      box("")
      for (i = 1; i <= ne && i <= 2; i++) {
        box(color("* " errs[i], warnC))
      }
      if (lossCount > 0) {
        box(color(sprintf("⚠ потери ≥2%% на %d узл. (макс. %.0f%% · %s)", lossCount, maxLoss, lossCity), warnC))
      }
      box(color("└→ ", dim) sprintf("Мин. RTT %.2f мс (%s) · джиттер %.2f мс · потери %.1f%% · узлов %d/%d", \
          bestRtt, bestCity, repJit, maxLoss, n, total))

      foot = (usedTcp ? "ICMP/TCP" : "ICMP 10 пак.") " · 4 потока HTTPS · спарклайн = разброс RTT"
      ffill = W - 4 - vislen(foot)
      if (ffill < 1) ffill = 1
      print color("╰─ ", bdr) color(foot, dim) " " color(rep("─", ffill) "╯", bdr)
    }'
  rm -rf -- "$dir"
  (( replies == total )) || return 3
}

run_yabs() {
  local cmd="curl -fsSL https://yabs.sh > yabs.sh && $SUDO bash yabs.sh -4"
  run_test "yabs" "$(test_field yabs title)" "$(test_field yabs tmo)" "$cmd"
}

run_test_by_id() {
  local id="$1" title tmo required=""
  title="$(test_field "$id" title)"
  tmo="$(test_field "$id" tmo)"
  case "$id" in
    sysbench|ram) required=sysbench ;;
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
      run_test "$id" "$title" "$tmo" "wget -qO- https://github.com/vernette/ipregion/raw/master/ipregion.sh > ipregion.sh && sed 's/-t 1 \&\& //' ipregion.sh | bash -s --"
      grep -qF $'\033[' "$OUT/$id.txt" ||
        warn "В логе ipregion нет ANSI-цветов — замена '-t 1' могла перестать работать."
      ;;
    dpi)         run_test "$id" "$title" "$tmo" "wget -qO- https://github.com/vernette/censorcheck/raw/master/censorcheck.sh > dpi.sh && bash dpi.sh --mode dpi" ;;
    insta)       run_test "$id" "$title" "$tmo" "curl -fsSL https://bench.openode.xyz/checker_inst.sh > insta.sh && bash insta.sh" ;;
    speed-ru|speed-world)
      # bench.tlab.pw и speed.tlab.pw ищут Docker/LXC через grep по /proc/1/*
      # без 2>/dev/null (в контейнерах и без root в лог попадает Permission denied)
      # и вызывают clear без проверки TERM.
      local tlab_sed='s#(grep -qa (docker|lxc) /proc/1/cgroup|grep -qa container=lxc /proc/1/environ)(;|$)#\1 2>/dev/null\3#g'
      if [[ "$id" == speed-ru ]]; then
        run_test "$id" "$title" "$tmo" "wget -qO- https://bench.tlab.pw > speed.sh && sed -E '$tlab_sed' speed.sh > speed.patched && TERM=xterm bash speed.patched"
      else
        run_speed "$id" "$title" "$tmo" \
          "wget -qO- https://bench.sh > speed.sh && TERM=xterm bash speed.sh" \
          "wget -qO- https://speed.tlab.pw > speed.sh && sed -E '$tlab_sed' speed.sh > speed.patched && TERM=xterm bash speed.patched"
      fi
      ;;
    yabs)        run_yabs ;;
    geocheck)
      # GeoCheck отключает цвета при записи в файл. В контейнер его лаунчер
      # не передаёт переменные палитры, поэтому запускаем официальный бинарник.
      local palette='15;0'
      [[ "$THEME" == light ]] && palette='0;15'
      run_geocheck "$title" "$tmo" \
        "curl -fsSL https://geocheck.ing > geo.sh && CLICOLOR_FORCE=1 COLORTERM=truecolor COLORFGBG='$palette' sh geo.sh --runtime binary"
      ;;
    sysbench)    run_test "$id" "$title" "$tmo" "LC_ALL=C sysbench cpu --threads=1 run" ;;
    steal)       run_test "$id" "$title" "$tmo" "$(declare -f bench_steal); bench_steal" ;;
    ram)         run_test "$id" "$title" "$tmo" "$(declare -f bench_ram); bench_ram" ;;
    net-quality) run_test "$id" "$title" "$tmo" "THEME='$THEME'; $(declare -f bench_quality); bench_quality" ;;
    rkn)         run_test "$id" "$title" "$tmo" "wget -qO- https://censorcheck.tlab.pw > censorcheck.sh && TERM=xterm bash censorcheck.sh" ;;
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
      [[ ",$QUICK_TESTS," == *",$id,"* ]] || ids+=("$id")
    done
  fi

  local -a result=()
  for id in "${ids[@]}"; do
    if [ -n "$SKIP" ] && [[ ",$SKIP," == *",$id,"* ]]; then continue; fi
    # без дублей: повтор в --only ломает пары «лог/PNG» и очистку отчёта
    [[ " ${result[*]} " == *" $id "* ]] || result+=("$id")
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
    available="$(awk '$1 == "MemAvailable:" { print $2; exit }' /proc/meminfo 2>/dev/null)"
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
  for r in "${RESULTS[@]}"; do
    IFS='|' read -r id st duration <<< "$r"
    TEST_STATUSES[${id%-fallback}]="$st"
  done
  TESTS_OK=0
  for st in "${TEST_STATUSES[@]}"; do
    if [[ "$st" == OK ]]; then TESTS_OK=$((TESTS_OK+1)); fi
  done
}

# Пороговые оценки — ориентир по этому прогону. Отсутствующие измерения
# остаются N/A. Логи разбираются как данные, без выполнения их содержимого.
write_verdict() {
  local id st file
  local -a logs=("$SYSINFO_FILE") issues=()
  for id in "${SELECTED[@]}"; do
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
      *) logs+=("$OUT/$id.txt") ;;
    esac
  done
  local IFS=';'
  LC_ALL=C awk -v done="$TESTS_OK/${#SELECTED[@]}" -v elapsed="$(format_duration "$TESTS_ELAPSED")" \
    -v issues="${issues[*]}" -v theme="$THEME" '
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
    function box(s,   p) {
      p = W - 2 - vislen(s); if (p < 0) p = 0
      print color("│", bdr) "  " s rep(" ", p) color("│", bdr)
    }
    function addPos(s) { if (s != "") pos[++npos] = color("✓", okC) " " s }
    function addNeg(s) { if (s != "") neg[++nneg] = color("✗", badC) " " s }
    function addInfo(s) { if (s != "") inf[++ninf] = color("·", dim) " " s }
    function row(label, g, main, sub1, sub2,   gstr, prefix) {
      gstr = (g == -1 ? "    " : padR(grade(g), 4))
      prefix = padR(color(label, dim), 6) gstr
      box(prefix (main != "" ? main : color("Нет измерений", dim)))
      if (sub1 != "") box(rep(" ", 10) color("└→ ", dim) color(viscut(sub1, W - 17), dim))
      if (sub2 != "") box(rep(" ", 10) color("└→ ", dim) color(viscut(sub2, W - 17), dim))
    }
    function hero(g,   i, j, bits, rowPx, t, rr, gg, bb, bg, plus, rText, maxR) {
      # 5×5 пиксельная буква с плавным вертикальным градиентом (2 пробела = 1 блок).
      glyph[1]="11111 10000 11110 10000 10000"
      glyph[2]="11110 10001 10001 10001 11110"
      glyph[3]="01111 10000 10000 10000 01111"
      glyph[4]="11110 10001 11110 10001 11110"
      glyph[5]="01110 10001 11111 10001 10001"
      glyph[6]=glyph[5]
      glyph[0]="01110 10001 00110 00000 00100"
      split(glyph[g], bits, " ")
      # Правый столбец рядом с буквой: заголовок, оценки категорий, пустая строка, буллеты.
      rh[1] = color(viscut(headline, W - 18), "1;" ink[g])
      rh[2] = gradesLine
      rh[3] = ""
      nrh = 3
      for (i = 1; i <= ntips; i++) rh[++nrh] = tips[i]
      maxR = (nrh > 5 ? nrh : 5)
      for (i = 1; i <= maxR; i++) {
        if (i <= 5) {
          t = (i - 1) / 4.0
          rr = int(gr1[g] + (gr2[g] - gr1[g]) * t + 0.5)
          gg = int(gg1[g] + (gg2[g] - gg1[g]) * t + 0.5)
          bb = int(gb1[g] + (gb2[g] - gb1[g]) * t + 0.5)
          bg = "48;2;" rr ";" gg ";" bb
          rowPx = ""
          for (j = 1; j <= 5; j++) {
            rowPx = rowPx (substr(bits[i], j, 1) == "1" ? color("  ", bg) : "  ")
          }
          plus = (g == 6 && i == 1 ? color("+", "1;" ink[6]) : " ")
          rText = (i <= nrh ? rh[i] : "")
          box(rowPx plus "   " rText)
        } else {
          box(rep(" ", 14) rh[i])
        }
      }
    }
    BEGIN {
      W = 84
      split("F D C B A A+", letter, " ")
      if (theme == "light") {
        bdr = "38;2;182;186;196"; dim = "38;2;108;116;130"
        starC = "1;38;2;176;112;16"; htitle = "1;38;2;36;42;52"
        okC = "38;2;22;138;66"; badC = "38;2;198;36;48"; warnC = "38;2;176;92;14"
        ink[6]="38;2;109;40;217"; ink[5]="38;2;22;128;60";  ink[4]="38;2;94;126;28"
        ink[3]="38;2;176;92;14";  ink[2]="38;2;194;65;12";  ink[1]="38;2;185;28;28"; ink[0]="38;2;78;94;118"
        badge[6]="1;38;2;255;255;255;48;2;109;40;217"; badge[5]="1;38;2;255;255;255;48;2;22;138;66"
        badge[4]="1;38;2;255;255;255;48;2;100;132;34"; badge[3]="1;38;2;255;255;255;48;2;194;106;18"
        badge[2]="1;38;2;255;255;255;48;2;198;68;28";  badge[1]="1;38;2;255;255;255;48;2;185;28;28"
        badge[0]="1;38;2;255;255;255;48;2;100;114;136"
        gr1[6]=124;gg1[6]=58; gb1[6]=237; gr2[6]=79; gg2[6]=70; gb2[6]=229
        gr1[5]=28; gg1[5]=142;gb1[5]=68;  gr2[5]=42; gg2[5]=124;gb2[5]=96
        gr1[4]=104;gg1[4]=116;gb1[4]=18;  gr2[4]=88; gg2[4]=132;gb2[4]=102
        gr1[3]=196;gg1[3]=118;gb1[3]=22;  gr2[3]=152;gg2[3]=88; gb2[3]=36
        gr1[2]=214;gg1[2]=82; gb1[2]=36;  gr2[2]=164;gg2[2]=52; gb2[2]=44
        gr1[1]=206;gg1[1]=42; gb1[1]=46;  gr2[1]=146;gg2[1]=34; gb2[1]=48
        gr1[0]=114;gg1[0]=128;gb1[0]=150; gr2[0]=84; gg2[0]=96; gb2[0]=116
      } else {
        bdr = "38;2;74;82;100"; dim = "38;2;140;150;172"
        starC = "1;38;2;242;190;76"; htitle = "1;38;2;230;234;242"
        okC = "38;2;92;224;125"; badC = "38;2;255;107;122"; warnC = "38;2;242;190;76"
        ink[6]="38;2;204;164;255"; ink[5]="38;2;92;224;125";  ink[4]="38;2;176;224;84"
        ink[3]="38;2;242;190;76";  ink[2]="38;2;255;138;91";  ink[1]="38;2;255;107;122"; ink[0]="38;2;130;154;196"
        badge[6]="1;38;2;255;255;255;48;2;124;58;237"; badge[5]="1;38;2;14;26;18;48;2;74;214;114"
        badge[4]="1;38;2;20;28;10;48;2;152;204;62";    badge[3]="1;38;2;30;22;8;48;2;228;172;52"
        badge[2]="1;38;2;255;255;255;48;2;212;84;52";  badge[1]="1;38;2;255;255;255;48;2;196;48;64"
        badge[0]="1;38;2;226;232;244;48;2;64;74;94"
        gr1[6]=206;gg1[6]=160;gb1[6]=255; gr2[6]=116;gg2[6]=96; gb2[6]=238
        gr1[5]=104;gg1[5]=234;gb1[5]=136; gr2[5]=34; gg2[5]=154;gb2[5]=104
        gr1[4]=196;gg1[4]=230;gb1[4]=86;  gr2[4]=96; gg2[4]=154;gb2[4]=68
        gr1[3]=248;gg1[3]=200;gb1[3]=82;  gr2[3]=196;gg2[3]=122;gb2[3]=42
        gr1[2]=255;gg1[2]=148;gb1[2]=96;  gr2[2]=198;gg2[2]=68; gb2[2]=68
        gr1[1]=255;gg1[1]=112;gb1[1]=126; gr2[1]=168;gg2[1]=42; gb2[1]=60
        gr1[0]=126;gg1[0]=150;gb1[0]=192; gr2[0]=74; gg2[0]=88; gb2[0]=118
      }
      sep = color(" · ", dim)
    }
    FNR==1 { src=FILENAME; sub(/^.*\//, "", src); sub(/\.txt$/, "", src) }
    { gsub(/\033\[[0-9;]*m/, "") }
    src=="sysinfo" && index($0, ":") {
      sk=$0; sub(/[ \t]*:.*/, "", sk)
      sv=$0; sub(/^[^:]*:[ \t]*/, "", sv)
      if (sv!="" && sv!="?" && sv!="unknown") sys[sk]=sv
    }
    src=="sysbench" && /events per second:/ && $NF~/^[0-9.]+$/ { eps=$NF+0 }
    src=="steal" && $1=="CPU" && $2=="Steal:" { steal=$3+0; peak=$NF+0; haveSteal=1 }
    src=="ram" && $3=="MiB/s" { ram[$1]=$2+0 }
    src=="net-quality" {
      if ($0 ~ /Загрузка/ && match($0, /[0-9.]+ Мбит\/с/)) {
        x = substr($0, RSTART, RLENGTH)+0; if (x > nqDown) nqDown = x
      }
      if ($0 ~ /Отдача/ && match($0, /[0-9.]+ Мбит\/с/)) {
        x = substr($0, RSTART, RLENGTH)+0; if (x > nqUp) nqUp = x
      }
      if ($0 ~ /Буферблоат/ && match($0, /\+[0-9.]+ мс/)) {
        bloat = substr($0, RSTART+1, RLENGTH-1)+0; haveBloat = 1
      }
      if (match($0, /Мин\. RTT [0-9.]+ мс \([^)]+\) · джиттер [0-9.]+ мс · потери [0-9.]+%/)) {
        line0 = substr($0, RSTART)
        if (match(line0, /Мин\. RTT [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); rtt = tmp + 0 }
        if (match(line0, /\([^)]+\)/)) city = substr(line0, RSTART+1, RLENGTH-2)
        if (match(line0, /джиттер [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); jitter = tmp + 0 }
        if (match(line0, /потери [0-9.]+/)) { tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); loss = tmp + 0 }
        if (match(line0, /узлов [0-9]+\/[0-9]+/)) {
          tmp = substr(line0, RSTART, RLENGTH); sub(/^.* /, "", tmp); split(tmp, pv, "/")
          probes = pv[1]+0; probesTot = pv[2]+0
        } else { probes = 1; probesTot = 1 }
      } else if ($2=="RTT" && $5=="jitter" && $8=="loss") {
        if (!probes || $3+0<rtt) { city=$1; rtt=$3+0 }
        if ($6+0>jitter) jitter=$6+0
        if ($9+0>loss) loss=$9+0
        probes++; probesTot = 3
      }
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
      if ($1=="Geekbench" && $2~/^[4567]$/) gb=$2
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
              if (!seenBlk[sn]) {
                seenBlk[sn] = 1
                if ($i=="Block") {
                  blkList = blkList (blkList ? ", " : "") sn
                  if (!blocked) blocked = sn ": блокировка для этого IPv" substr(src, length(src))
                } else {
                  limList = limList (limList ? ", " : "") sn
                }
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
        if (!cpu && gb==4) cpu = high(core["Single"], 7000, 5500, 4000, 2500, 1200)
      }
      if (haveSteal) {
        stealGrade = low(steal, 0.5, 1, 3, 5, 10)
        if (cpu) {
          cpuPre = cpu
          cpu = min(cpu, stealGrade)
          cp = cp sep sprintf("steal %.2f%%", steal)
          if (steal > 3) csub = sprintf("CPU steal %.2f%% (пик %.2f%%) ограничил оценку → %s", steal, peak, letter[cpu])
          else csub = sprintf("Steal: в среднем %.2f%%, пик %.2f%%", steal, peak)
        } else {
          cp = sprintf("Steal: в среднем %.2f%%, пик %.2f%%", steal, peak)
        }
      }
      if (haveSteal && steal <= 1) addPos(sprintf("Нет CPU steal (ср. %.2f%%, пик %.2f%%) — без признаков оверселла", steal, peak))
      else if (haveSteal && steal > 3) addNeg(sprintf("Высокий CPU steal: в среднем %.2f%% (пик %.2f%%)", steal, peak))
      if (cpu >= 4) {
        if (eps) addPos(sprintf("Быстрый CPU: sysbench %.0f событий/с", eps))
        else if (core["Single"]) addPos(sprintf("Быстрый CPU: GB%s %s / %s", gb, core["Single"], core["Multi"] ? core["Multi"] : "—"))
      } else if (cpu > 0 && !(haveSteal && steal > 3)) {
        addNeg("Низкая однопоточная производительность CPU")
      }

      # --- Диск ---
      if (io["Read"] && io["Write"]) {
        minIo = min(io["Read"], io["Write"])
        disk = high(minIo, 100000, 50000, 20000, 10000, 3000)
        dp = fmtIops(io["Read"]) " / " fmtIops(io["Write"]) " IOPS 4K"
        if (seq["Read"]) {
          seqStr = seq["Read"] (seq["Write"] ? " / " seq["Write"] : "")
          dp = dp sep seqStr
        }
        if (disk >= 4) addPos(sprintf("Быстрый диск 4K: %s / %s IOPS", fmtIops(io["Read"]), fmtIops(io["Write"])))
        else addNeg(sprintf("Медленный диск 4K: %s / %s IOPS", fmtIops(io["Read"]), fmtIops(io["Write"])))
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
        if (speed) addPos(sprintf("Быстрая сеть: до %.0f Мбит/с%s", speed, haveBloat ? sprintf(" (bloat +%.0f мс)", bloat) : ""))
        else addPos(sprintf("Стабильная сеть: джиттер %.2f мс, потери %.1f%%", jitter, loss))
      } else if (net > 0) {
        if (probes && (!speed || quality < 4)) addNeg(sprintf("Нестабильная сеть: джиттер %.2f мс, потери %.1f%%", jitter, loss))
        else addNeg(sprintf("Низкая скорость сети: до %.0f Мбит/с", speed))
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
        else if (dnsbl > 1) addNeg(sprintf("IP в чёрных списках DNSBL: %d", dnsbl))
        else if (ip >= 5) addPos(sprintf("Чистый IP: %d/%d проверок %s%s", passed, checks, source, haveDns && dnsbl==0 ? ", DNSBL 0" : ""))
        else if (ip <= 3) addNeg(sprintf("%s: пройдено %d из %d проверок", source, passed, checks))
        else addPos(sprintf("%s: пройдено %d из %d проверок", source, passed, checks))
      }

      if (haveRkn && rknTot > 0 && rknBlk > 0) {
        addNeg(sprintf("РКН/ТСПУ: заблокировано %d из %d", rknBlk, rknTot))
      }

      # --- Общий балл и причина снижения ---
      sum = cpu + disk + net + ip
      count = (cpu>0) + (disk>0) + (net>0) + (ip>0)
      overall = (count ? int(sum / count + 0.5) : 0)
      if (overall == 6 && sum != 6 * count) overall = 5

      # Ищем самую слабую категорию, если она тянет итог вниз.
      weakName = ""; weakG = 9
      if (cpu > 0 && cpu < weakG)  { weakG = cpu;  weakName = "CPU" }
      if (disk > 0 && disk < weakG) { weakG = disk; weakName = "Диск" }
      if (net > 0 && net < weakG)  { weakG = net;  weakName = "Сеть" }
      if (ip > 0 && ip < weakG)    { weakG = ip;   weakName = "IP" }

      split("Очень низкая|Низкая|Средняя|Хорошая|Отличная|Высшая", qNames, /\|/)
      baseTitle = (count ? qNames[overall] " оценка" : "Недостаточно данных для оценки")
      subTitle = ""
      if (count && count < 4) subTitle = "проверено категорий: " count "/4"
      else if (weakG <= 3 && weakName == "Сеть") subTitle = "проверьте сеть"
      else if (weakG <= 3 && weakName == "CPU") subTitle = "проверьте нагрузку на CPU"
      else if (weakG <= 3 && weakName == "Диск") subTitle = "низкая скорость диска"
      else if (ip && (ip <= 3 || blocked)) subTitle = "есть ограничения по IP"
      else if (net && net <= 3) subTitle = "проверьте сеть"
      else if (cpu && cpu <= 3) subTitle = "проверьте нагрузку на CPU"
      else if (disk && disk <= 3) subTitle = "низкая скорость диска"
      else if (overall == 6) subTitle = "сервер без слабых мест"
      else if (overall == 5) subTitle = "все категории в норме"
      else if (overall == 4) subTitle = "надёжный сервер с мелкими нюансами"
      headline = (subTitle ? baseTitle " — " subTitle : baseTitle)

      # Собираем до 6 буллетов: сначала ✓, затем ✗, при нехватке — инфо.
      if (ram["read"] && ram["write"] && npos + nneg < 4) {
        addInfo(sprintf("RAM: чтение %.0f · запись %.0f МиБ/с", ram["read"], ram["write"]))
      }
      if (!npos && !nneg && !ninf) addInfo("Смотрите результаты отдельных тестов")
      for (i = 1; i <= npos && ntips < 6; i++) tips[++ntips] = pos[i]
      for (i = 1; i <= nneg && ntips < 6; i++) tips[++ntips] = neg[i]
      for (i = 1; i <= ninf && ntips < 6; i++) tips[++ntips] = inf[i]

      gradesLine = color("CPU", dim) " " grade(cpu) sep color("Диск", dim) " " grade(disk) \
        sep color("Сеть", dim) " " grade(net) sep color("IP", dim) " " grade(ip)

      # --- Верхняя рамка ---
      gBadge = " Итог " (overall ? letter[overall] : "—") " "
      hdrL = color("✶", starC) " " color("Вердикт", htitle)
      tfill = W - 6 - vislen(hdrL) - vislen(gBadge)
      if (tfill < 2) tfill = 2
      print color("╭─ ", bdr) hdrL " " color(rep("─", tfill), bdr) " " color(gBadge, badge[overall]) color(" ─╮", bdr)

      # --- Hero-блок (5×5 буква + заголовок + буллеты) ---
      hero(overall)
      box("")

      # --- Таблица категорий ---
      row("CPU", cpu, cp, csub, "")
      if (ram["read"] && ram["write"]) {
        row("RAM", -1, sprintf("Чтение %.0f МиБ/с", ram["read"]) sep sprintf("запись %.0f МиБ/с", ram["write"]), "", "")
      }
      row("Диск", disk, dp, "", "")
      row("Сеть", net, np, nx, "")
      row("IP", ip, iptext, ix1, ix2)
      if (haveRkn && rknTot > 0) {
        rknTxt = color(sprintf("%d/%d доступно", rknOk, rknTot), rknBlk==0 ? okC : "")
        if (rknBlk > 0) rknTxt = rknTxt sep color(rknBlk " блок", badC)
        if (rknPar > 0) rknTxt = rknTxt sep color(rknPar " частично", warnC)
        row("РКН", -1, rknTxt, "", "")
      }

      box("")

      # --- Итоговая строка ---
      if (count) {
        why = ""
        if (count > 1 && weakG <= 3 && weakG < overall) {
          why = sprintf("тянет вниз %s %s · ", weakName, letter[weakG])
        } else if (count > 1 && weakG < overall) {
          why = sprintf("слабее остальных %s %s · ", weakName, letter[weakG])
        }
        footSum = sprintf("%sсреднее %.2f из 6 · N/A не учитывается", why, sum / count)
      } else {
        footSum = "Нет оценённых категорий"
      }
      box(padR(color("Итог", dim), 6) padR(grade(overall), 4) color("└→ ", dim) color(viscut(footSum, W - 17), dim))
      if (issues != "") {
        ni = split(issues, badTests, ";")
        iss = ""
        for (i = 1; i <= ni; i++) iss = iss (iss ? " · " : "") badTests[i]
        box(rep(" ", 10) color("└→ ", warnC) color(viscut("проблемы: " iss, W - 17), warnC))
      }

      # --- Нижняя рамка с железом (без IP/hostname) и статистикой прогона ---
      hw = ""
      if (sys["CPU"] != "") {
        cstr = sys["CPU"]; sub(/ [0-9]+-Core Processor/, "", cstr); sub(/ Processor/, "", cstr)
        hw = cstr
      }
      if (sys["RAM"] != "")    hw = hw (hw ? " · " : "") sys["RAM"]
      if (sys["Disk /"] != "") hw = hw (hw ? " · " : "") sys["Disk /"]
      if (sys["OS"] != "")     hw = hw (hw ? " · " : "") sys["OS"]
      if (sys["TCP CC"] != "") hw = hw (hw ? " · " : "") toupper(sys["TCP CC"])
      meta = done " · " elapsed
      if (hw != "") {
        maxHw = W - 9 - vislen(meta)
        hwCut = viscut(hw, maxHw)
        bfill = W - 6 - vislen(hwCut) - vislen(meta)
        if (bfill < 2) bfill = 2
        print color("╰─ ", bdr) color(hwCut, dim) " " color(rep("─", bfill), bdr) " " color(meta, dim) color(" ─╯", bdr)
      } else {
        bfill = W - 3 - vislen(meta)
        if (bfill < 2) bfill = 2
        print color("╰" rep("─", bfill), bdr) " " color(meta, dim) color(" ─╯", bdr)
      }
    }' "${logs[@]}"
}

make_verdict() {
  collect_results
  write_verdict > "$OUT/summary.txt" || die "Не удалось записать сводку."
  REPORT_LOGS=(summary.txt "${REPORT_LOGS[@]}")
  local -a previous=("${REPORT_IMAGES[@]}")
  REPORT_IMAGES=()
  render_pngs summary.txt
  REPORT_IMAGES+=("${previous[@]}")
  info "Успешно: $TESTS_OK/${#SELECTED[@]} · время тестов: $(format_duration "$TESTS_ELAPSED")"
}

make_summary() {
  local md="$OUT/summary.md"
  {
    echo "# scriptest — отчёт"
    echo
    echo '```'
    cat "$SYSINFO_FILE"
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
  ok "Summary: $md"
}

make_zip() {
  LAST_ARCHIVE=""
  if (( ! MAKE_ZIP || ! MAKE_PNG )); then
    info "Без архива. Файлы отчёта: $OUT"
    return 0
  fi
  if (( ${#REPORT_IMAGES[@]} == 0 )); then
    warn "Нет PNG для архива. Исходники оставлены в $OUT."
    return 1
  fi
  local dir="${OUT%/*}" archive="$OUT/.images.zip" name=report.zip n=1 file entries expected
  # Сначала проверяем ZIP, затем публикуем без перезаписи даже при параллельных запусках.
  ( cd -- "$OUT" && zip -q -T "$archive" "${REPORT_IMAGES[@]}" ) &&
    entries="$(unzip -Z1 "$archive")" &&
    [[ "$entries" == "$(printf '%s\n' "${REPORT_IMAGES[@]}")" ]] ||
    { warn "Не удалось собрать и проверить ZIP. Отчёт остался в $OUT."; return 1; }
  # -T не позволяет ln положить .images.zip внутрь каталога report.zip.
  while ! ln -T "$archive" "$dir/$name" 2>/dev/null; do
    if [[ ! -e "$dir/$name" && ! -L "$dir/$name" ]]; then
      warn "Не удалось сохранить $dir/$name. Архив: $archive"; return 1
    fi
    n=$((n+1)); name="report-$n.zip"
  done
  [[ -f "$dir/$name" && ! -L "$dir/$name" && "$archive" -ef "$dir/$name" ]] || return 1
  rm -f -- "$archive" || return 1
  archive="$dir/$name"
  LAST_ARCHIVE="$archive"
  ok "Архив: $archive"
  info "Скачай с компьютера (замени SERVER на адрес, по которому подключаешься по SSH):"
  printf '  scp %q .\n' "$(id -un)@SERVER:$archive"
  if expected="$(printf '%s\n' "${REPORT_LOGS[@]/%.txt/.png}" | sort)" &&
     [[ "$(printf '%s\n' "$entries" | sort)" == "$expected" ]]; then
    for file in summary.md "${REPORT_LOGS[@]}" "${REPORT_IMAGES[@]}"; do
      rm -f -- "$OUT/$file" || return 1
    done
    if (( OUT_CREATED )); then rmdir -- "$OUT" || warn "В $OUT остались файлы."; fi
  else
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
  IFS=' ' read -r _ _ ip _ <<< "${SSH_CONNECTION:-}"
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

confirm() {
  local answer
  printf '%s [y/N]: ' "$1"
  read -r answer || return 1
  case "$answer" in y|Y|yes|Yes|д|Д|да|Да) return 0 ;; *) return 1 ;; esac
}

offer_bbr() {
  if [ "$(sysctl_read net.ipv4.tcp_congestion_control)" = bbr ] && [ -f "$BBR_CONF" ]; then
    info "BBR уже включён и сохранён после перезагрузки."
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
    read -r choice || return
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
    read -r _ || return
  done
}

menu() {
  local notice=""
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
    printf '  %b t)%b Telegram-тесты: 1, 2, 3, 6, 7, 10, 13 (РКН)\n' "$C_OK" "$C_RESET"
    local screenshots="Скриншоты и ZIP" state="ВЫКЛ" state_color="$C_ERR"
    (( MAKE_ZIP )) || screenshots="Скриншоты (без ZIP)"
    if (( MAKE_PNG )); then state="ВКЛ"; state_color="$C_OK"; fi
    printf '  %b 0)%b %s: [%b%s%b]\n' "$C_BOLD" "$C_RESET" "$screenshots" "$state_color" "$state" "$C_RESET"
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
      if [[ -n "${LAST_ARCHIVE:-}" ]]; then
        printf '  scp %q .\n' "$(id -un)@SERVER:$LAST_ARCHIVE"
      fi
    fi
    printf '  %b▸%b Номера через запятую или пункт меню: ' "${C_INFO}" "${C_RESET}"
    local choice
    read -r choice || return 1
    case "$choice" in
      q|Q) clear_screen; info "Выход."; exit 0 ;;
      0|s|S) MAKE_PNG=$((1 - MAKE_PNG)) ;;
      u|U) utilities_menu ;;
      f|F) ONLY="$QUICK_TESTS" select_tests; return ;;
      t|T) ONLY="$TELEGRAM_TESTS" select_tests; return ;;
      a|A)
        if confirm_all; then
          select_tests
          ASK_BBR=1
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
          n="$(echo "$item" | tr -d ' ')"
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
    if [ "$ONLY" = "__all__" ] && [ -t 0 ]; then ASK_BBR=1; fi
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

  local bbr_offered=0
  choose_tests
  detect_pkg
  trap cleanup_renderer EXIT

  while true; do
    (umask 022; install_deps)
    umask 077
    if (( ASK_BBR && ! bbr_offered )); then
      offer_bbr
      bbr_offered=1
      ASK_BBR=0   # BBR спрашиваем один раз за сессию, а не перед каждым кругом
    fi
    RESULTS=()
    TESTS_ELAPSED=0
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
    local zip_status=0
    make_zip || zip_status=$?
    (( zip_status == 0 )) || report_status=$zip_status
    (( interactive )) || return "$report_status"
    last_report="Успешно: $TESTS_OK/$TEST_TOTAL · ${LAST_ARCHIVE:-$OUT}"
    if (( zip_status )); then
      last_report="ZIP неполный · файлы отчёта: $OUT"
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
