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
VERSION="0.3.30"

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
  if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then printf '\033[2J\033[H'; fi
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
  -a, --all              запустить все тесты (в терминале спросит про BBR)
  -o, --only <ids>       только выбранные тесты (через запятую), например: --only sysbench,yabs
  -s, --skip <ids>       пропустить указанные тесты
  -l, --list             показать список тестов и выйти
  -t, --theme <name>     тема скриншотов: dark (по умолчанию) | light
      --no-png           не генерировать скриншоты
      --no-zip           не собирать zip-архив
      --workdir <dir>    рабочая папка для результатов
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
  local i=1
  printf '%s\n' "Доступные тесты:"
  for t in "${TESTS[@]}"; do
    IFS='|' read -r id title tmo <<< "$t"
    printf '  %2d) %s\n' "$i" "$title"
    i=$((i+1))
  done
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
  $SUDO "$bin" qdisc replace dev "$dev" root "$q" >/dev/null 2>&1 || true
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
  local cc qdisc note avail
  if ! cc="$(sysctl_read net.ipv4.tcp_congestion_control)" || [ -z "$cc" ]; then
    warn "Не удалось прочитать текущий алгоритм TCP."
    return 1
  fi
  qdisc="$(sysctl_read net.core.default_qdisc)"
  [ -n "$qdisc" ] || qdisc="?"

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

  if ! (umask 022; printf '%s\nnet.core.default_qdisc=cake\nnet.ipv4.tcp_congestion_control=bbr\n' "$note" |
       $SUDO tee "$BBR_CONF" >/dev/null); then
    warn "Не удалось записать $BBR_CONF."
    return 1
  fi
  sysctl_write net.core.default_qdisc=cake || true
  sysctl_write net.ipv4.tcp_congestion_control=bbr || true

  # systemd-sysctl читает /etc/sysctl.d при загрузке: включаем и перезапускаем,
  # чтобы настройка применилась сразу и пережила перезагрузку.
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl enable systemd-sysctl >/dev/null 2>&1 || true
    $SUDO systemctl restart systemd-sysctl >/dev/null 2>&1 || true
  elif command -v rc-update >/dev/null 2>&1; then
    $SUDO rc-update add sysctl default >/dev/null 2>&1 || true
    $SUDO rc-service sysctl restart >/dev/null 2>&1 || true
  fi

  # Cake есть не во всех ядрах — тогда честно оставляем fq_codel.
  if [ "$(sysctl_read net.core.default_qdisc)" = cake ]; then
    qdisc="cake"
  else
    qdisc="fq_codel"
    (umask 022; printf '%s\nnet.core.default_qdisc=%s\nnet.ipv4.tcp_congestion_control=bbr\n' "$note" "$qdisc" |
      $SUDO tee "$BBR_CONF" >/dev/null)
    sysctl_write "net.core.default_qdisc=$qdisc" || true
    warn "Cake недоступен в этом ядре — оставил $qdisc."
  fi

  # default_qdisc действует на новые интерфейсы, текущий переключаем вручную.
  set_qdisc "$(default_iface)" "$qdisc"

  if [ "$(sysctl_read net.ipv4.tcp_congestion_control)" = bbr ]; then
    ok "BBR + $qdisc включены и сохранены после перезагрузки."
    return 0
  fi
  $SUDO rm -f "$BBR_CONF"
  warn "BBR не включился: проверь поддержку ядра и права. Конфиг не сохранён."
  return 1
}

disable_bbr() {
  local cc qdisc avail now_cc now_qd
  cc="$(bbr_previous cc cubic)"
  qdisc="$(bbr_previous qdisc fq_codel)"

  # Если запомненного алгоритма нет в ядре, берём первый доступный.
  avail="$(sysctl_read net.ipv4.tcp_available_congestion_control)"
  if [ -n "$avail" ] && [[ " $avail " != *" $cc "* ]]; then
    cc="${avail%% *}"
  fi

  $SUDO rm -f "$BBR_CONF"
  sysctl_write "net.ipv4.tcp_congestion_control=$cc" || true
  sysctl_write "net.core.default_qdisc=$qdisc" || true
  if command -v systemctl >/dev/null 2>&1; then
    $SUDO systemctl restart systemd-sysctl >/dev/null 2>&1 || true
  fi

  set_qdisc "$(default_iface)" "$qdisc"

  now_cc="$(sysctl_read net.ipv4.tcp_congestion_control)"
  now_qd="$(sysctl_read net.core.default_qdisc)"
  if [ "$now_cc" = "$cc" ] && [ "$now_qd" = "$qdisc" ]; then
    ok "Вернул прежние настройки TCP: $cc / $qdisc."
    return 0
  fi
  warn "Не удалось вернуть настройки TCP (сейчас $now_cc / $now_qd)."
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

install_deps() {
  local need=() cmd
  for cmd in curl wget zip unzip jq bc nc dig ip timeout; do
    command -v "$cmd" >/dev/null 2>&1 || need+=("$cmd")
  done
  local need_sysbench=0
  if ! command -v sysbench >/dev/null 2>&1 && [ "$PKG" != pacman ]; then
    need_sysbench=1
  fi

  if [ ${#need[@]} -eq 0 ] && (( ! need_sysbench )); then
    return 0
  fi

  if [ -z "$PKG" ]; then
    warn "Пакетный менеджер не определён — зависимости не устанавливаю."
  else
    local list=("${need[@]}")
    (( need_sysbench )) && list+=("sysbench")
    info "Устанавливаю зависимости: ${list[*]}"
    case "$PKG" in
      apt)
        $SUDO apt-get update -y >/dev/null 2>&1 || true
        if [ ${#need[@]} -gt 0 ]; then
          $SUDO apt-get install -y curl wget zip unzip ca-certificates jq bc netcat-openbsd dnsutils iproute2 coreutils >/dev/null 2>&1 ||
            warn "Не удалось установить часть базовых пакетов через apt."
        fi
        if (( need_sysbench )); then
          $SUDO apt-get install -y sysbench >/dev/null 2>&1 || true
        fi
        ;;
      dnf|yum)
        if [ ${#need[@]} -gt 0 ]; then
          $SUDO "$PKG" install -y curl wget zip unzip jq bc nmap-ncat bind-utils iproute coreutils >/dev/null 2>&1 ||
            warn "Не удалось установить часть базовых пакетов через $PKG."
        fi
        if (( need_sysbench )); then
          $SUDO "$PKG" install -y epel-release >/dev/null 2>&1 || true
          $SUDO "$PKG" install -y sysbench >/dev/null 2>&1 || true
        fi
        ;;
      pacman)
        # sysbench в Arch только в AUR; -S --needed без -y избегает частичного обновления.
        if [ ${#need[@]} -gt 0 ]; then
          $SUDO pacman -S --noconfirm --needed curl wget zip unzip jq bc gnu-netcat bind iproute2 coreutils >/dev/null 2>&1 ||
            warn "Не удалось установить часть базовых пакетов через pacman (при устаревшей базе выполни pacman -Syu)."
        fi
        ;;
      zypper)
        if [ ${#need[@]} -gt 0 ]; then
          $SUDO zypper --non-interactive install curl wget zip unzip jq bc netcat-openbsd bind-utils iproute2 coreutils >/dev/null 2>&1 ||
            warn "Не удалось установить часть базовых пакетов через zypper."
        fi
        if (( need_sysbench )); then
          $SUDO zypper --non-interactive install sysbench >/dev/null 2>&1 || true
        fi
        ;;
      apk)
        if [ ${#need[@]} -gt 0 ]; then
          $SUDO apk add curl wget zip unzip jq bc netcat-openbsd bind-tools iproute2 >/dev/null 2>&1 ||
            warn "Не удалось установить часть базовых пакетов через apk."
        fi
        if (( need_sysbench )); then
          $SUDO apk add sysbench >/dev/null 2>&1 || true
        fi
        ;;
    esac
  fi

  # Sysbench: если не поставился пакетом — предупреждаем (Arch/AUR и минимальные репо)
  if ! command -v sysbench >/dev/null 2>&1; then
    warn "sysbench не найден — тест CPU будет пропущен."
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
      hash=0eb70c25ed434a43a9341186a0c96a07753477e343a23b87a7a968a2ac77beb6 ;;
    Linux/aarch64|Linux/arm64)
      asset=scriptest-render-linux-arm64
      hash=4292ba810a41efb1614545451e83d883cb54b463c270c3dfb001373c5b8b9b27 ;;
    *) warn "Нет рендерера для $os/$arch. Оставлю текстовые логи."; return 1 ;;
  esac
  RENDER_DIR="$(mktemp -d)" || return 1
  url="https://github.com/pashtetusss777/scriptest/releases/download/renderer-v1/$asset"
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
      } else {
        line = rest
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

write_log_header() {
  printf '  %s\n\n' "$2" > "$1" || die "Не удалось записать $1"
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
    show_live "$runner" "$label" < raw
    wait "$runner"; rc=$?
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
  elif (( rc != 0 )) || [ ! -s "$log" ]; then printf 'FAILED'
  else printf 'OK'; fi
}

announce_result() {
  local id="$1" rc="$2" status="$3" duration="$4"
  case "$status" in
    TIMEOUT) warn "Тест '$id' прерван по таймауту ($duration)." ;;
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
  local log="$OUT/$id.txt" body="$OUT/.$id-body.txt" start duration status rc

  # Лог содержит только заголовок теста и его вывод: шапка с характеристиками
  # сервера - отдельный скрин sysinfo.png, дублировать её перед каждым тестом не нужно.
  : > "$body" || die "Не удалось подготовить $body"
  info ">> $title (лимит $(format_duration "$tmo"))"
  start=$SECONDS
  local label="$title"
  if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
    label="[$TEST_NO/$TEST_TOTAL] ${title%% — *}"
  fi
  run_job "$id" "$label" "$tmo" "$cmd" "$body"
  rc=$?
  if (( rc == 130 )); then rm -f -- "$body"; exit 130; fi
  if (( rc == 125 )); then rm -f -- "$body"; die "Не удалось запустить тест или сохранить вывод в $log"; fi
  local elapsed=$((SECONDS - start))
  TESTS_ELAPSED=$((TESTS_ELAPSED + elapsed))
  duration="$(format_duration "$elapsed")"
  status="$(status_from_rc "$rc" "$body")"
  announce_result "$id" "$rc" "$status" "$duration"
  write_log_header "$log" "$title"
  cat "$body" >> "$log" || { rm -f -- "$body"; die "Не удалось записать $log"; }
  rm -f -- "$body"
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
    write_log_header "$log" "$title · $name"
    label="${title%% — *} — $name"
    if [ "${TEST_TOTAL:-0}" -gt 0 ]; then
      label="[$TEST_NO/$TEST_TOTAL] $label"
    fi
    part_start=$SECONDS
    run_job "ipcheck-$fam" "$label" "$rem" \
      "curl -fsSL https://ip.check.place 2>/dev/null > ipcheck.sh && bash ipcheck.sh -l en $flag 2>/dev/null" "$log"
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
  local src="$1" title="$2" status="$3" duration="$4"
  local -a lines=() cuts=() logs=()
  local total parts p i b target best bestdist lo hi prev start end n log blanks base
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
    prev=0
    for ((p=1; p<parts; p++)); do
      target=$(( total * p / parts ))
      lo=$(( prev + 4 ))
      hi=$(( total - 4 * (parts - p) ))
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
      prev=$best
    done
  fi
  start=1
  for ((p=1; p<=parts; p++)); do
    if (( p == parts )); then end=$total; else end=${cuts[p-1]}; fi
    if (( parts == 1 )); then
      base="geocheck.txt"
      write_log_header "$OUT/$base" "$title"
    else
      base="geocheck-$p.txt"
      write_log_header "$OUT/$base" "$title · часть $p/$parts"
    fi
    log="$OUT/$base"
    if (( end >= start )); then
      for ((i=start; i<=end; i++)); do
        printf '%s\n' "${lines[i-1]}"
      done >> "$log" || die "Не удалось записать $log"
    fi
    printf '\n[scriptest] %s · %s\n' "$status" "$duration" >> "$log" ||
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
  write_geocheck_parts "$full" "$title" "$status" "$duration"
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

run_sysbench() {
  if ! command -v sysbench >/dev/null 2>&1; then
    info ">> Sysbench пропущен (не установлен)."
    RESULTS+=("sysbench|SKIPPED|—")
    return
  fi
  run_test "sysbench" "$(test_field sysbench title)" "$(test_field sysbench tmo)" "sysbench cpu run --threads=1"
}

run_yabs() {
  local cmd="curl -fsSL https://yabs.sh | bash -s -- -4"
  if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
    cmd="curl -fsSL https://yabs.sh | $SUDO bash -s -- -4"
  fi
  run_test "yabs" "$(test_field yabs title)" "$(test_field yabs tmo)" "$cmd"
}

run_test_by_id() {
  local id="$1" title tmo
  title="$(test_field "$id" title)"
  tmo="$(test_field "$id" tmo)"
  case "$id" in
    ipcheck)     run_ipcheck "$title" "$tmo" ;;
    # ipregion включает цвета только если stdout — терминал. В логе его нет,
    # поэтому убираем проверку -t 1 прямо в скачиваемом скрипте (NO_COLOR работает).
    ipregion)
      run_test "$id" "$title" "$tmo" "wget -qO- https://github.com/vernette/ipregion/raw/master/ipregion.sh | sed 's/-t 1 \&\& //' | bash -s --"
      grep -qF $'\033[' "$OUT/$id.txt" ||
        warn "В логе ipregion нет ANSI-цветов — замена '-t 1' могла перестать работать."
      ;;
    dpi)         run_test "$id" "$title" "$tmo" "wget -qO- https://github.com/vernette/censorcheck/raw/master/censorcheck.sh > dpi.sh && bash dpi.sh --mode dpi" ;;
    insta)       run_test "$id" "$title" "$tmo" "curl -fsSL https://bench.openode.xyz/checker_inst.sh > insta.sh && bash insta.sh" ;;
    speed-ru)    run_test "$id" "$title" "$tmo" "wget -qO- https://bench.tlab.pw | bash" ;;
    speed-world) run_speed "$id" "$title" "$tmo" "wget -qO- https://bench.sh | bash" "wget -qO- https://speed.tlab.pw | bash" ;;
    yabs)        run_yabs ;;
    geocheck)
      # GeoCheck отключает цвета при записи в файл. В контейнер его лаунчер
      # не передаёт переменные палитры, поэтому запускаем официальный бинарник.
      local palette='15;0'
      [[ "$THEME" == light ]] && palette='0;15'
      run_geocheck "$title" "$tmo" \
        "curl -fsSL https://geocheck.ing | CLICOLOR_FORCE=1 COLORTERM=truecolor COLORFGBG='$palette' sh -s -- --runtime binary"
      ;;
    sysbench)    run_sysbench ;;
    *) warn "Неизвестный тест: $id" ;;
  esac
}

select_tests() {
  # Возвращает список id тестов (учитывая --only / --skip / меню)
  local -a ids=()
  local t id
  for t in "${TESTS[@]}"; do
    ids+=("${t%%|*}")
  done

  if [ -n "$ONLY" ] && [ "$ONLY" != "__all__" ]; then
    IFS=',' read -r -a ids <<< "$ONLY"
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
    printf '  %b a)%b %sЗапустить ВСЕ тесты%s\n' \
      "${C_OK}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}"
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
    printf '  %b▸%b Номера через запятую · a — все · 0 — скрины · u — утилиты · q — выход: ' "${C_INFO}" "${C_RESET}"
    local choice
    read -r choice || return 1
    case "$choice" in
      q|Q) clear_screen; info "Выход."; exit 0 ;;
      0|s|S) MAKE_PNG=$((1 - MAKE_PNG)) ;;
      u|U) utilities_menu ;;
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
        local IFS=',' item n bad=0
        read -r -a picked <<< "$choice"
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
  confirm "Запустить все тесты?"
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

  info "scriptest v$VERSION"
  # apt/dnf не должны задавать вопросов из дочерних скриптов
  export DEBIAN_FRONTEND=noninteractive
  setup_privileges

  local interactive=0 report_status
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
  install_deps
  umask 077
  trap cleanup_renderer EXIT

  while true; do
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

    make_summary
    report_status=0
    make_zip || report_status=$?

    # Отчёт готов и архив собран: с терминалом возвращаемся в меню,
    # без терминала (CI, пайп) или с непустым --workdir завершаемся.
    (( interactive )) || return "$report_status"
    if (( ! OUT_CREATED )) && ! (shopt -s dotglob nullglob; files=("$OUT"/*); ((${#files[@]} == 0))); then
      return "$report_status"
    fi
    printf '\n  %bEnter - вернуться в меню, Ctrl+C - выход%b\n\n' "${C_DIM}" "${C_RESET}"
    read -r _ || break
    if (( OUT_CREATED )); then OUT=""; fi
    choose_tests
  done
}

if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  main "$@"
fi
