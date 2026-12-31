#!/bin/sh
# =====================================================================
# x86-autoflash.sh — OpenWrt x86 全自动刷机入口（测速选源版）
#
#   直接刷：      sh x86-autoflash.sh
#   只校验不刷：  DRY=1 sh x86-autoflash.sh
#   忽略 EasyTier：FORCE_ET=1 sh x86-autoflash.sh
#
# 流程：
#   1. 单实例锁；下载/校验失败自动释放，提交刷写后保留到重启防重入
#   2. 对每个镜像源取样 2 秒真实镜像，选吞吐最高的源
#   3. 从最优源下载完整镜像到 /root，校验字节数 + sha256；失败按名次回退
#   4. 下载 x86-flash.sh，校验固定 sha256、哨兵、内置镜像常量
#   5. YES=1 调 x86-flash.sh；七道关卡全过才会 sysupgrade -n -F（整盘重写）
#
# 维护：升级固件时同时更新 IMG_NAME/IMG_SHA/IMG_SIZE 和 FLASH_SHA
# =====================================================================
set -u

IMG_NAME="openwrt-24.10.8-x86-64-192.168.8.1-zh-argon.img.gz"
IMG_SHA="ece66555ef9571a13bfb1f979ae9d3528d3af58996f1db5f1875d76bbe5afb75"
IMG_SIZE=16317782
FLASH_NAME="x86-flash.sh"
FLASH_SHA="d85d07755fef8ad14b406ea81336ef4281f23f1be69634301e74642adff10c20"
FLASH_SENTINEL="__END_x86flash_v2__"

WORK="${X86_WORK:-/root}"
TMP="${X86_TMP:-/tmp}"
RUN="$TMP/x86-autoflash.$$"
LOCK="$TMP/x86-autoflash.lock"
IMG_FILE="$WORK/$IMG_NAME"
PROBE_SEC=2
MIN_PROBE_BYTES=65536
DL_TIMEOUT=600
GOOD_SCORE=512000
SLOW_GRACE_CS=1500
MIN_SPEED_BPS=51200

# 名字|基础地址（基础地址后面拼 /文件名）
CANDIDATES='dl8892|http://dl.88v.us.ci:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1
vps|http://107.150.5.52:50808/dl/x86
vpscf|https://dinghai.52113148.xyz/dl/x86
ghfast|https://ghfast.top/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master
jsdelivr|https://cdn.jsdelivr.net/gh/fanqie2025/dsh-firmware@master
ghproxy|https://ghproxy.net/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master
github|https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master
dl8889|https://dl.88v.us.ci:8889/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1
naslan|http://192.168.10.111:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1'

SUBMITTED=0
BEST_SCORE=0
BEST_NAME=""
BEST_BASE=""

log() { echo "[autoflash $(date '+%H:%M:%S')] $*"; }

file_size() { wc -c < "$1" 2>/dev/null | tr -d ' \t\r\n'; }

now_cs() {
  if [ -r /proc/uptime ]; then
    v=$(awk '{ n=split($1,a,"."); f=(n>1 ? a[2] : "0"); while (length(f)<2) f=f "0"; print a[1]*100 + substr(f,1,2) }' /proc/uptime 2>/dev/null) || v=""
  else
    v=""
  fi
  case "${v:-}" in
    ''|*[!0-9]*) v=$(( $(date +%s) * 100 )) ;;
  esac
  echo "$v"
}

cleanup() {
  [ -n "${RUN:-}" ] && rm -rf "$RUN" 2>/dev/null
  if [ "$SUBMITTED" != "1" ]; then
    rm -f "$LOCK" 2>/dev/null
  fi
}

on_signal() {
  echo
  log "收到中断信号，清理退出（未提交刷写）"
  exit 130
}

# 带总时限 + 慢速看门的下载：后台起 wget/uclient-fetch，每秒看进度；
# 过了 SLOW_GRACE_CS（15s）平均速度还不到 MIN_SPEED_BPS（50 KB/s）就杀掉换下一个源，
# 免得选中慢源后一直等到 DL_TIMEOUT（600s）；超过 max 秒也杀掉。
fetch_file() {
  url="$1"; out="$2"; max="$3"; rt="$4"
  rm -f "$out"
  if command -v wget >/dev/null 2>&1; then
    wget -q -T "$rt" -O "$out" "$url" &
  elif command -v uclient-fetch >/dev/null 2>&1; then
    uclient-fetch -q -T "$rt" -O "$out" "$url" &
  else
    return 1
  fi
  _pid=$!
  _start=$(now_cs)
  while kill -0 "$_pid" 2>/dev/null; do
    sleep 1
    kill -0 "$_pid" 2>/dev/null || break
    _el=$(( $(now_cs) - _start ))
    _sz=$(file_size "$out")
    case "${_sz:-}" in ''|*[!0-9]*) _sz=0 ;; esac
    if [ "$_el" -ge "$SLOW_GRACE_CS" ] && [ $(( _sz * 100 )) -lt $(( _el * MIN_SPEED_BPS )) ]; then
      log "  速度过慢（$((_el / 100))s 只下到 $((_sz / 1024)) KB），放弃当前源换下一个"
      kill "$_pid" 2>/dev/null
      wait "$_pid" 2>/dev/null
      return 1
    fi
    if [ "$_el" -ge $(( max * 100 )) ]; then
      log "  下载超时（${max}s）"
      kill "$_pid" 2>/dev/null
      wait "$_pid" 2>/dev/null
      return 1
    fi
  done
  wait "$_pid"
}

# 测速取样：限时下载真实镜像，超时被杀后 wget 会留下已写入的 .part
probe_fetch() {
  url="$1"; out="$2"
  if command -v wget >/dev/null 2>&1; then
    if command -v timeout >/dev/null 2>&1; then
      timeout "$PROBE_SEC" wget -q -T "$PROBE_SEC" -O "$out" "$url"
    else
      wget -q -T "$PROBE_SEC" -O "$out" "$url" &
      _pid=$!
      sleep "$PROBE_SEC"
      kill "$_pid" 2>/dev/null
      wait "$_pid" 2>/dev/null
    fi
  elif command -v uclient-fetch >/dev/null 2>&1; then
    if command -v timeout >/dev/null 2>&1; then
      timeout "$PROBE_SEC" uclient-fetch -q -T "$PROBE_SEC" -O "$out" "$url"
    else
      uclient-fetch -q -T "$PROBE_SEC" -O "$out" "$url" &
      _pid=$!
      sleep "$PROBE_SEC"
      kill "$_pid" 2>/dev/null
      wait "$_pid" 2>/dev/null
    fi
  else
    return 1
  fi
}

image_ok() {
  [ -f "$IMG_FILE" ] || return 1
  _sz=$(file_size "$IMG_FILE")
  [ "$_sz" = "$IMG_SIZE" ] || return 1
  _got=$(sha256sum "$IMG_FILE" 2>/dev/null | awk '{print $1}')
  [ "$_got" = "$IMG_SHA" ]
}

probe_one() {
  _name="$1"; _base="$2"; _out="$RUN/$_name.part"
  rm -f "$_out"
  _start=$(now_cs)
  probe_fetch "$_base/$IMG_NAME" "$_out" 2>/dev/null
  _end=$(now_cs)
  _el=$((_end - _start))
  [ "$_el" -lt 1 ] && _el=1

  if [ ! -f "$_out" ]; then
    echo "   $_name: 无响应/无数据" >> "$RUN/probe.log"
    return 0
  fi
  _sz=$(file_size "$_out")
  rm -f "$_out"
  case "${_sz:-}" in ''|*[!0-9]*) _sz=0 ;; esac
  if [ "$_sz" -lt "$MIN_PROBE_BYTES" ]; then
    echo "   $_name: 数据太少（$((_sz / 1024)) KB），不采用" >> "$RUN/probe.log"
    return 0
  fi
  if [ "$_sz" -gt "$IMG_SIZE" ]; then
    echo "   $_name: 返回大小异常（${_sz} 字节），不采用" >> "$RUN/probe.log"
    return 0
  fi
  if [ "$_sz" -lt "$IMG_SIZE" ] && [ "$_el" -lt $((PROBE_SEC * 100 - 30)) ]; then
    echo "   $_name: 未跑满测速窗口就中断（$((_sz / 1024)) KB / ${_el}cs），不采用" >> "$RUN/probe.log"
    return 0
  fi

  _sc=$(( _sz * 100 / _el ))
  echo "$_sc|$_name|$_base" > "$RUN/scores/$_name"
  echo "   $_name: $((_sz / 1024)) KB / ${_el}cs ≈ $((_sc / 1024)) KB/s" >> "$RUN/probe.log"
}

probe_sources() {
  : > "$RUN/probe.log"
  log "测速：每个源最多取样 ${PROBE_SEC}s，串行测避免互相抢带宽；有源到 $((GOOD_SCORE / 1024)) KB/s 就不再测后面的"
  while IFS='|' read -r _name _base; do
    [ -n "$_name" ] || continue
    probe_one "$_name" "$_base"
    _f="$RUN/scores/$_name"
    if [ -f "$_f" ]; then
      IFS='|' read -r _sc _nm _bs < "$_f"
      if [ "${_sc:-0}" -ge "$GOOD_SCORE" ]; then
        log "测速达标：$_name（约 $((_sc / 1024)) KB/s），跳过后面的源"
        break
      fi
    fi
  done <<EOF
$CANDIDATES
EOF
  cat "$RUN/probe.log"

  BEST_SCORE=0
  BEST_NAME=""
  BEST_BASE=""
  for _f in "$RUN/scores/"*; do
    [ -f "$_f" ] || continue
    IFS='|' read -r _sc _nm _bs < "$_f" || continue
    if [ "$_sc" -gt "$BEST_SCORE" ]; then
      BEST_SCORE="$_sc"
      BEST_NAME="$_nm"
      BEST_BASE="$_bs"
    fi
  done
  if [ -n "$BEST_NAME" ]; then
    log "测速最优：$BEST_NAME（约 $((BEST_SCORE / 1024)) KB/s）"
  else
    log "没有源通过测速窗口，按固定顺序逐个尝试"
  fi
}

build_order() {
  : > "$RUN/order"
  if [ -n "$BEST_NAME" ]; then
    echo "$BEST_NAME|$BEST_BASE" >> "$RUN/order"
  fi
  while IFS='|' read -r _name _base; do
    [ -n "$_name" ] || continue
    [ "$_name" = "$BEST_NAME" ] && continue
    echo "$_name|$_base" >> "$RUN/order"
  done <<EOF
$CANDIDATES
EOF
}

try_image() {
  _name="$1"; _base="$2"
  log "下载镜像：$_name"
  rm -f "$IMG_FILE.part"
  if ! fetch_file "$_base/$IMG_NAME" "$IMG_FILE.part" "$DL_TIMEOUT" 30; then
    log "  下载失败或超时"
    rm -f "$IMG_FILE.part"
    return 1
  fi
  _sz=$(file_size "$IMG_FILE.part")
  if [ "${_sz:-}" != "$IMG_SIZE" ]; then
    log "  字节数不符（实际 ${_sz:-?}，期望 $IMG_SIZE）"
    rm -f "$IMG_FILE.part"
    return 1
  fi
  _got=$(sha256sum "$IMG_FILE.part" 2>/dev/null | awk '{print $1}')
  if [ "${_got:-}" != "$IMG_SHA" ]; then
    log "  sha256 不符（实际 ${_got:-?}）"
    rm -f "$IMG_FILE.part"
    return 1
  fi
  if ! mv -f "$IMG_FILE.part" "$IMG_FILE"; then
    log "  保存镜像失败：$IMG_FILE"
    rm -f "$IMG_FILE.part"
    return 1
  fi
  log "  镜像校验通过：$((_sz / 1048576)) MB，sha256 一致"
  return 0
}

download_image() {
  while IFS='|' read -r _name _base; do
    [ -n "$_name" ] || continue
    if try_image "$_name" "$_base"; then
      return 0
    fi
    log "  这个源不行，换下一个"
  done < "$RUN/order"
  return 1
}

try_flasher() {
  _name="$1"; _base="$2"; _part="$RUN/$FLASH_NAME.part"
  rm -f "$_part"
  if ! fetch_file "$_base/$FLASH_NAME" "$_part" 90 20; then
    log "  刷机脚本下载失败：$_name"
    rm -f "$_part"
    return 1
  fi
  _got=$(sha256sum "$_part" 2>/dev/null | awk '{print $1}')
  if [ "${_got:-}" != "$FLASH_SHA" ]; then
    log "  $_name 的刷机脚本哈希不符，跳过"
    rm -f "$_part"
    return 1
  fi
  if ! tail -n 1 "$_part" 2>/dev/null | grep -q "$FLASH_SENTINEL"; then
    log "  $_name 的刷机脚本缺哨兵，跳过"
    rm -f "$_part"
    return 1
  fi
  if ! grep -q "^SHA_GZ=\"$IMG_SHA\"" "$_part" || \
     ! grep -q "^SIZE_GZ=$IMG_SIZE\$" "$_part" || \
     ! grep -q "^IMG_NAME=\"$IMG_NAME\"" "$_part"; then
    log "  $_name 的刷机脚本内置镜像常量与本脚本不一致，跳过"
    rm -f "$_part"
    return 1
  fi
  if ! mv -f "$_part" "$RUN/$FLASH_NAME"; then
    rm -f "$_part"
    return 1
  fi
  log "  刷机脚本校验通过：$_name"
  return 0
}

download_flasher() {
  log "获取刷机脚本 $FLASH_NAME"
  while IFS='|' read -r _name _base; do
    [ -n "$_name" ] || continue
    if try_flasher "$_name" "$_base"; then
      return 0
    fi
  done < "$RUN/order"
  return 1
}

main() {
  log "开始：x86 自动刷机（整盘重写，不保留配置）"

  # 单实例锁：symlink 原子创建，目标就是持有者 PID；提交后改成 submitted 直到重启
  if ! ln -s "$$" "$LOCK" 2>/dev/null; then
    _old=$(readlink "$LOCK" 2>/dev/null)
    if [ "${_old:-}" = "submitted" ]; then
      log "已提交刷写，等待设备重启；本次不重复执行"
      exit 0
    fi
    if [ -n "${_old:-}" ] && kill -0 "$_old" 2>/dev/null; then
      log "已有实例在运行（pid $_old），本次退出"
      exit 0
    fi
    log "清理上次遗留的锁（pid ${_old:-未知} 已不在）"
    rm -f "$LOCK"
    if ! ln -s "$$" "$LOCK" 2>/dev/null; then
      log "抢锁失败，本次退出"
      exit 0
    fi
  fi
  trap cleanup EXIT
  trap on_signal INT TERM HUP

  if ! mkdir -p "$RUN/scores"; then
    log "无法创建临时目录：$RUN"
    exit 1
  fi
  if [ ! -d "$WORK" ] || [ ! -w "$WORK" ]; then
    log "工作目录不可写：$WORK"
    exit 1
  fi
  for _cmd in sha256sum awk grep tail; do
    if ! command -v "$_cmd" >/dev/null 2>&1; then
      log "缺少命令：$_cmd"
      exit 1
    fi
  done
  if ! command -v wget >/dev/null 2>&1 && ! command -v uclient-fetch >/dev/null 2>&1; then
    log "既没有 wget 也没有 uclient-fetch，无法下载"
    exit 1
  fi

  if image_ok; then
    log "发现已校验通过的镜像，跳过测速和下载：$IMG_FILE"
  else
    probe_sources
    build_order
    if ! download_image; then
      log "所有下载源均失败，未刷写；下一轮可重试"
      exit 1
    fi
  fi

  [ -s "$RUN/order" ] || build_order
  if ! download_flasher; then
    log "刷机脚本所有源均失败，未刷写"
    exit 1
  fi

  log "镜像和刷机脚本就绪，进入七道关卡（全部通过才会写盘）"
  if [ "${DRY:-0}" = "1" ]; then
    YES=1 DRY=1 FORCE_ET="${FORCE_ET:-0}" sh "$RUN/$FLASH_NAME" "$IMG_FILE"
    _rc=$?
    if [ "$_rc" -eq 0 ]; then
      log "DRY=1 校验通过，未写盘"
    else
      log "DRY=1 校验失败（rc=$_rc），未写盘"
    fi
    exit "$_rc"
  fi

  YES=1 FORCE_ET="${FORCE_ET:-0}" sh "$RUN/$FLASH_NAME" "$IMG_FILE"
  _rc=$?
  if [ "$_rc" -eq 0 ]; then
    SUBMITTED=1
    rm -f "$LOCK"
    ln -s "submitted" "$LOCK" 2>/dev/null
    log "x86-flash.sh 返回 0（已确认提交，或 sysupgrade 3 秒内未返回）；锁保留到重启，避免 cron 重入"
    log "刷写日志：/tmp/x86-sysupgrade.log；设备即将重启，SSH 会断开"
    exit 0
  fi
  log "x86-flash.sh 未提交刷写（rc=$_rc），已释放锁；修正后下一轮可重试"
  exit "$_rc"
}

main "$@"
