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
VERSION="0.4.4"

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
  "net-quality|Network Quality — задержка, джиттер и потери|45"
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
  case "$PKG" in
    apt) install=(apt-get install -y)
      $SUDO apt-get update -y >/dev/null 2>&1 || warn "Не удалось обновить индекс apt." ;;
    dnf|yum) install=("$PKG" install -y) ;;
    pacman) install=(pacman -S --noconfirm --needed) ;;
    zypper) install=(zypper --non-interactive install) ;;
    apk) install=(apk add) ;;
    *) warn "Пакетный менеджер не определён."; return 0 ;;
  esac
  if (( ${#need[@]} )); then
    info "Устанавливаю зависимости: ${need[*]}"
    $SUDO "${install[@]}" "${need[@]}" >/dev/null 2>&1 || warn "Не удалось установить часть пакетов через $PKG."
  fi
  if (( need_sysbench )); then
    if [[ "$PKG" == dnf || "$PKG" == yum ]]; then
      $SUDO "${install[@]}" epel-release >/dev/null 2>&1 || true
    fi
    $SUDO "${install[@]}" sysbench >/dev/null 2>&1 || warn "Не удалось установить sysbench."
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
      hash=6c4980f07d06916df40818bc13cea9b74ad138356e65a2676c73f01622007711 ;;
    Linux/aarch64|Linux/arm64)
      asset=scriptest-render-linux-arm64
      hash=310ce2dbecde49cd07fbabda9657dbaeb46db9eeb4dc6f0dd15b01d8ed57b81f ;;
    *) warn "Нет рендерера для $os/$arch. Оставлю текстовые логи."; return 1 ;;
  esac
  RENDER_DIR="$(mktemp -d)" || return 1
  url="https://github.com/pashtetusss777/scriptest/releases/download/renderer-v5/$asset"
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
  local node host city replies=0 raw
  for node in fsn1:Фалькенштайн ash:Ашберн sin:Сингапур; do
    host="${node%:*}-speed.hetzner.com"
    city="${node#*:}"
    # Код ping зависит от реализации. Потери считаем по числу отправленных пакетов.
    raw="$(ping -n -c 10 -i 0.3 -W 2 "$host" 2>&1)" || true
    if awk -v city="$city" '
      /packets transmitted/ {sent=$1; got=$4}
      /bytes from/ && match($0,/time[=<][0-9.]+/) {
        t=substr($0,RSTART+5,RLENGTH-5)+0
        if(n) jitter+=(t>last ? t-last : last-t)
        last=t; sum+=t; n++
      }
      END {
        if(!sent || got<2 || n!=got || got>sent) exit 1
        printf "  %s  RTT %.2f ms  jitter %.2f ms  loss %.1f%%\n",city,sum/n,jitter/(n-1),100*(sent-got)/sent
      }' <<< "$raw"; then
      replies=$((replies+1))
    else
      printf '  %s  N/A · недостаточно ответов (%s)\n' "$city" "$host"
    fi
  done
  echo '  ICMP · 10 пакетов на узел · средний RTT, джиттер, потери'
  (( replies > 0 )) || { echo 'Проверь DNS и доступность ICMP.'; return 1; }
  (( replies == 3 )) || return 3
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
    net-quality) run_test "$id" "$title" "$tmo" "$(declare -f bench_quality); bench_quality" ;;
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
  local -a args=(--theme "$THEME" --version "$VERSION" --output "$output")
  if [[ -n "${SUMMARY_CARD:-}" && -s "$SUMMARY_CARD" ]]; then
    args=(--summary "${args[@]}")
    input="$SUMMARY_CARD"
  fi
  timeout_run 5 "${RENDER_TIMEOUT:-60}" "$RENDER_BIN" "${args[@]}" < "$input"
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
  local card_out="${1:-}" id st file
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
    -v issues="${issues[*]}" -v theme="$THEME" -v card="$card_out" '
    function color(s,c) {return "\033[" c "m" s "\033[0m"}
    function grade(n) {return n ? color(letter[n],"1;" ink[n]) : color("N/A",dim)}
    function min(a,b) {return a<b ? a : b}
    function high(x,a,b,c,d,e) {return x>=a?6:x>=b?5:x>=c?4:x>=d?3:x>=e?2:1}
    function low(x,a,b,c,d,e) {return x<=a?6:x<=b?5:x<=c?4:x<=d?3:x<=e?2:1}
    function rate(x) {return (x+0)*(x~/[Gg]/?1000:x~/[Kk]/?0.001:1)}
    function note(g,s) {
      if(s!=""){
        tips[++nt]=color(g>=4?"✓ ":"× ",g>=4?32:31) s
        tipKind[nt]=(g>=4?"ok":"bad"); tipRaw[nt]=s
      }
    }
    function addInfoTip(s) {
      if(s!=""){ tips[++nt]=s; tipKind[nt]="info"; tipRaw[nt]=s }
    }
    function section(label,g,main,extra) {
      print "  " label "  " grade(g) (!g?"  ":g==6?"   ":"    ") (main!=""?main:color("Нет измерений",dim))
      if(extra!="") print "              " color(extra,dim)
      print ""
    }
    function banner(g,   i,j,bits,x,s,col) {
      # Пять столбцов, семь строк; пары пробелов с фоном образуют цельную букву.
      glyph[1]="11111 10000 10000 11110 10000 10000 10000"
      glyph[2]="11110 10001 10001 10001 10001 10001 11110"
      glyph[3]="01111 10000 10000 10000 10000 10000 01111"
      glyph[4]="11110 10001 10001 11110 10001 10001 11110"
      glyph[5]="01110 10001 10001 11111 10001 10001 10001"
      glyph[6]=glyph[5]; glyph[0]="01110 10001 00001 00010 00100 00000 00100"
      split(glyph[g],bits," ")
      for(i=1;i<=7;i++){
        col="48;2;" sprintf("%d;%d;%d",red[g]-i*5,green[g]-i*4,blue[g]-i*3)
        x=""
        for(j=1;j<=5;j++) x=x (substr(bits[i],j,1)=="1"?color("  ",col):"  ")
        s=(i==1?color(title,"1;" ink[g]):i==2?grades:i>=4?tips[i-3]:"")
        print "  " x (g==6 && i==2?color("+","1;" ink[6]):" ") "    " s
      }
    }
    BEGIN {
      split("F D C B A A+",letter," ")
      split("31 31 33 33 32 35",ink," "); ink[0]=34
      split("255 255 255 255 155 201",red," "); red[0]=160
      split("123 151 185 229 232 184",green," "); green[0]=172
      split("126 114 105 145 177 255",blue," "); blue[0]=195
      dim=theme=="light"?"38;2;79;92;114":"38;2;157;168;190"
      line="  "; for(i=0;i<76;i++) line=line "─"
      line=color(line,theme=="light"?"38;2;185;191;206":"38;2;65;72;89")
    }
    FNR==1 {src=FILENAME; sub(/^.*\//,"",src); sub(/\.txt$/,"",src)}
    {gsub(/\033\[[0-9;]*m/,"")}
    src=="sysinfo" && index($0, ":") {
      sk=$0; sub(/[ \t]*:.*/, "", sk)
      sv=$0; sub(/^[^:]*:[ \t]*/, "", sv)
      if(sv!="" && sv!="?" && sv!="unknown") sys[sk]=sv
    }
    src=="sysbench" && /events per second:/ && $NF~/^[0-9.]+$/ {eps=$NF+0}
    src=="steal" && $1=="CPU" && $2=="Steal:" {steal=$3+0; peak=$NF+0; haveSteal=1}
    src=="ram" && $3=="MiB/s" {ram[$1]=$2+0}
    src=="net-quality" && $2=="RTT" && $5=="jitter" && $8=="loss" {
      if(!probes || $3+0<rtt){city=$1; rtt=$3+0}
      if($6+0>jitter) jitter=$6+0
      if($9+0>loss) loss=$9+0
      probes++
    }
    src=="yabs" {
      split($0,v,/\|/)
      if($1=="Block" && $2=="Size") four=(v[2]~/^[ ]*4[kK] /)
      if(four && ($1=="Read" || $1=="Write") && match(v[2],/\([0-9.]+[kKmM]?\)/)){
        x=substr(v[2],RSTART+1,RLENGTH-2)
        io[$1]=(x+0)*(x~/[kK]/?1000:x~/[mM]/?1000000:1)
      }
      if($1=="Geekbench" && $2~/^[4567]$/) gb=$2
      if(gb && $2=="Core" && $4~/^[0-9]+$/) core[$1]=$4
      if(v[3]~/[KMG]bits\/sec/ && v[4]~/[KMG]bits\/sec/ && min(rate(v[3]),rate(v[4]))>speed){
        up=rate(v[3]); down=rate(v[4]); speed=min(up,down)
      }
    }
    src~/^speed-/ && match($0,/[0-9.]+ [KMG]bps[ \t]+[0-9.]+ [KMG]bps/){
      split(substr($0,RSTART,RLENGTH),v,/[ \t]+/)
      if(min(rate(v[1] v[2]),rate(v[3] v[4]))>speed){
        up=rate(v[1] v[2]); down=rate(v[3] v[4]); speed=min(up,down)
      }
    }
    src~/^ipcheck-v/ && $1=="Service:" {ns=split($0,services," "); serviceFile=FILENAME}
    src~/^ipcheck-v/ && $1=="Status:" {
      for(i=2;i<=NF;i++){
        if($i=="Yes") good++
        else if($i~/^(Block|Limited|WebOnly|APPOnly|NoPrem\.|NF\.Only|China|IDC)$/){
          bad++
          if(!blocked && $i=="Block" && serviceFile==FILENAME && ns==NF && services[i]~/^[a-zA-Z0-9+]+$/)
            blocked=services[i] ": блокировка для этого IPv" substr(src,length(src))
        }
      }
    }
    src~/^ipcheck-v/ && /DNSBL database:/ && match($0,/Blacklisted +[0-9]+/){
      x=substr($0,RSTART,RLENGTH); sub(/^Blacklisted +/,"",x)
      if(x+0>dnsbl) dnsbl=x+0
      haveDns=1
    }
    src=="ipregion" && match($0,/[0-9]+\/[0-9]+ checks passed/){
      split(substr($0,RSTART,RLENGTH),v,"/"); passed=v[1]+0; checks=v[2]+0
    }
    src~/^geocheck/ && $1~/^[0-9]+$/ && $2=="available" {
      geo=$1+0; geoTotal=geo
      for(i=4;i<NF;i+=3) if($(i+1)=="restricted" || $(i+1)=="blocked") geoTotal+=$i
    }
    src=="rkn" && match($0,/OK:[0-9]+[ \t]+BLOCKED:[0-9]+[ \t]+PARTIAL:[0-9]+[ \t]+Total:[0-9]+/){
      rs=substr($0,RSTART,RLENGTH); split(rs,rv,/[ \t:]+/)
      rknOk=rv[2]+0; rknBlk=rv[4]+0; rknPar=rv[6]+0; rknTot=rv[8]+0; haveRkn=1
    }
    END {
      if(eps){cpu=high(eps,5000,3500,2000,1000,500); cp=sprintf("sysbench  %.0f событий/с",eps)}
      if(core["Single"]){
        cp=cp (cp?"  ·  ":"") "GB" gb "  " core["Single"] " / " (core["Multi"]?core["Multi"]:"—")
        if(!cpu && gb==6) cpu=high(core["Single"],3000,2200,1500,1000,500)
        if(!cpu && gb==4) cpu=high(core["Single"],7000,5500,4000,2500,1200)
      }
      if(haveSteal){
        if(cpu) cpu=min(cpu,low(steal,0.5,1,3,5,10))
        st=sprintf("Steal: в среднем %.2f%%, пик %.2f%%",steal,peak)
        if(!cp){cp=st; st=""}
      }
      if(cpu) note(cpu,steal>3?st:cpu>=4?"Хорошая однопоточная производительность":"Низкий результат однопоточного теста")
      if(io["Read"] && io["Write"]){
        disk=high(min(io["Read"],io["Write"]),100000,50000,20000,10000,3000)
        dp=sprintf("4K  чтение / запись: %.0f / %.0f IOPS",io["Read"],io["Write"])
        note(disk,sprintf("Диск 4K: минимум %.0f IOPS при чтении и записи",min(io["Read"],io["Write"])))
      }
      if(speed){net=high(speed,2000,900,500,200,50); np=sprintf("Лучший узел: ↓ %.1f  ↑ %.1f Мбит/с",down,up)}
      if(probes){
        quality=min(low(loss,0,0,0,10,20),low(jitter,1,3,8,15,30))
        net=net?min(net,quality):quality
        nx=sprintf("Худшие значения: джиттер %.2f мс, потери %.1f%%",jitter,loss)
        if(!np) np=sprintf("Мин. средний RTT: %.2f мс · %s · узлов %d/3",rtt,city,probes)
      }
      if(net) note(net,probes && (!speed || quality<4)?sprintf("Джиттер до %.2f мс, потери до %.1f%%",jitter,loss):sprintf("До %.0f Мбит/с в обоих направлениях",speed))
      if(good+bad){passed=good+0; checks=good+bad; source="IPQuality"}
      else if(checks) source="IP Region"
      else if(geoTotal){passed=geo; checks=geoTotal; source="GeoCheck"}
      if(checks){
        ip=high(100*passed/checks,100,95,85,70,50)
        iptext=sprintf("%s: пройдено %d из %d проверок",source,passed,checks)
        if(haveDns){
          ip=min(ip,low(dnsbl,0,0,1,3,5))
          ix=sprintf("DNSBL: %d (максимум на один адрес)",dnsbl)
        }
        if(blocked) note(2,blocked)
        else note(ip,dnsbl>1?ix:iptext)
      }
      sum=cpu+disk+net+ip; count=(cpu>0)+(disk>0)+(net>0)+(ip>0)
      overall=count?int(sum/count+0.5):0
      if(overall==6 && sum!=6*count) overall=5
      split("Очень низкая|Низкая|Средняя|Хорошая|Отличная|Высшая",qualityNames,/\|/)
      baseTitle=count?qualityNames[overall] " оценка":"Недостаточно данных для оценки"
      subTitle=""
      if(count && count<4) subTitle="проверено категорий: " count "/4"
      else if(ip && (ip<=3 || blocked)) subTitle="есть ограничения по IP"
      else if(net && net<=3) subTitle="проверьте сеть"
      else if(cpu && cpu<=3) subTitle="проверьте нагрузку на CPU"
      else if(disk && disk<=3) subTitle="низкая скорость диска"
      title=subTitle?baseTitle " · " subTitle:baseTitle
      if(nt<4 && haveSteal && steal<=3) addInfoTip(sprintf("Средний CPU Steal: %.2f%%",steal))
      if(!nt && haveSteal) addInfoTip(cp)
      if(nt<4 && ram["read"]) addInfoTip(sprintf("RAM: %.0f / %.0f МиБ/с",ram["read"],ram["write"]))
      if(!nt) addInfoTip("Смотрите результаты отдельных тестов")
      grades="CPU " grade(cpu) "    Диск " grade(disk) "    Сеть " grade(net) "    IP " grade(ip)
      print "  " color("SCRIPTEST","1;34") "  /  Оценка сервера                    Успешно " done "  ·  " elapsed
      print line "\n"
      banner(overall)
      print "\n" line "\n"
      section("CPU  ",cpu,cp,st)
      if(ram["read"] && ram["write"]) print "  RAM         " sprintf("Чтение %.0f МиБ/с  ·  запись %.0f МиБ/с\n",ram["read"],ram["write"])
      section("Диск ",disk,dp,"")
      section("Сеть ",net,np,nx)
      section("IP   ",ip,iptext,ix)
      print line
      print "  Итог  " grade(overall) "    " (count?sprintf("Среднее %.2f из 6  ·  N/A не учитывается",sum/count):"Нет оценённых категорий")
      if(issues!=""){n=split(issues,badTests,";"); for(i=1;i<=n;i++) print "  " color(badTests[i],"33")}
      if(card!=""){
        hw=""
        if(sys["CPU"]!=""){
          cstr=sys["CPU"]; sub(/ [0-9]+-Core Processor/, "", cstr); sub(/ Processor/, "", cstr)
          hw=cstr
        }
        if(sys["RAM"]!="") hw=hw (hw?" · ":"") sys["RAM"] " RAM"
        if(sys["Disk /"]!="") hw=hw (hw?" · ":"") sys["Disk /"]
        if(sys["OS"]!="") hw=hw (hw?" · ":"") sys["OS"]
        if(sys["TCP CC"]!="") hw=hw (hw?" · ":"") toupper(sys["TCP CC"])
        print "done=" done > card
        print "elapsed=" elapsed > card
        if(hw!="") print "hw=" hw > card
        if(sys["Date"]!="") print "date=" sys["Date"] > card
        print "overall=" (overall+0) > card
        print "avg=" sprintf("%.2f", count?sum/count:0) > card
        print "count=" (count+0) > card
        print "title=" baseTitle > card
        if(subTitle!="") print "subtitle=" subTitle > card
        for(i=1;i<=nt && i<=4;i++) print "tip=" tipKind[i] "\t" tipRaw[i] > card
        print "cat=CPU\t" (cpu+0) "\t" cp "\t" st > card
        print "cat=Диск\t" (disk+0) "\t" dp "\t" (dp?"по данным YABS (fio)":"") > card
        print "cat=Сеть\t" (net+0) "\t" np "\t" nx > card
        print "cat=IP\t" (ip+0) "\t" iptext "\t" ix > card
        if(ram["read"] && ram["write"]) print "ram=" sprintf("Чтение %.0f · запись %.0f МиБ/с",ram["read"],ram["write"]) > card
        if(haveRkn && rknTot>0) print "rkn=" rknOk "\t" rknBlk "\t" rknPar "\t" rknTot > card
        if(issues!=""){n=split(issues,badTests,";"); for(i=1;i<=n;i++) print "issue=" badTests[i] > card}
        close(card)
      }
    }' "${logs[@]}"
}

make_verdict() {
  collect_results
  local card=""
  if (( MAKE_PNG )); then
    card="$(mktemp)" || card=""
  fi
  if ! write_verdict "$card" > "$OUT/summary.txt"; then
    [ -z "$card" ] || rm -f -- "$card"
    die "Не удалось записать сводку."
  fi
  REPORT_LOGS=(summary.txt "${REPORT_LOGS[@]}")
  local -a previous=("${REPORT_IMAGES[@]}")
  REPORT_IMAGES=()
  SUMMARY_CARD="$card"
  render_pngs summary.txt
  SUMMARY_CARD=""
  [ -z "$card" ] || rm -f -- "$card"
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
