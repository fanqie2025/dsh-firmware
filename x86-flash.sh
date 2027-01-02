#!/bin/sh
# =====================================================================
# x86 强刷一键脚本  v2（逐项校验收紧版）   2026-12-08
#
#   sh x86-flash.sh                  # 全自动：下载镜像→七道校验→输入 y→强刷
#   DRY=1 sh x86-flash.sh            # 只校验不刷（零写盘）
#   YES=1 sh x86-flash.sh            # 连 y 都不用输（危险，慎用）；也认 sh x86-flash.sh YES=1
#   sh x86-flash.sh <URL|本地文件>    # 刷指定镜像（必须给 EXPECT_SHA，否则拒绝）
#   FORCE_ET=1   sh x86-flash.sh     # 忽略 EasyTier 在跑
#   EXPECT_SHA=<64位> sh x86-flash.sh # 自定镜像的完整校验值
#
# 七道关卡，任何一项不符 -> 打印「XX 中止」并 exit 1，一个字节都不写盘。
# =====================================================================
set -u

# 兼容 `sh x86-flash.sh YES=1` 这种「环境变量当位置参数传」的写法。
# 2026-12-11 实测坑：crontab 里写 `sh /tmp/f.sh YES=1`，YES 只是 $1，脚本读 ${YES:-0}
# 读不到 -> 走到 read（cron 下 stdin=/dev/null 立刻 EOF）-> 一句话不刷就退出。
# 现在 VAR=val 形式的参数一律当作环境变量吃掉，剩下的才留给「刷指定镜像」那个 $1。
if [ "$#" -gt 0 ]; then
  _keep=""
  for _a in "$@"; do
    case "$_a" in
      [A-Za-z_]*=*) export "$_a" ;;
      *) _keep="$_keep
$_a" ;;
    esac
  done
  set -f
  set -- $_keep
  set +f
fi

# 源顺序（2027-01-02 版：定海 ImmortalWrt 15.0.0 x86 面板镜像）：家宽下载站 HTTP(dl8892) → 下载站 HTTPS(8889) → Gitee → ghfast → jsDelivr → NAS 内网 → ghproxy
# 顾客那边连不上 GitHub 时会自动落到后面的源；每个源连不上 20 秒就换，不会卡死
# 注：新镜像 42MB，jsDelivr 对 >20MB 的 GitHub 文件会 404，落到它们后面的源即可
BASE_FLASH="https://ghfast.top/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master"
BASE_CDN="https://cdn.jsdelivr.net/gh/fanqie2025/dsh-firmware@master"
BASE_WAN="http://dl.88v.us.ci:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1"
BASE_CDN9="https://dl.88v.us.ci:8889/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1"
BASE_GITEE="https://gitee.com/a721976657/dsh-firmware/raw/master"
BASE_LAN="http://192.168.77.111:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1"
BASE_GH2="https://ghproxy.net/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master"
IMG_NAME="dinghai-generic-15.0.0-x86qemu-combined-efi.img.gz"
IMG_NAME_RAW="dinghai-generic-15.0.0-x86qemu-combined-efi.img"
SHA_GZ="c158209e46761d324a6d2e357bc44a3cda19d7b98f264c04de0df1112c4f6247"
SHA_RAW="3de33e95406dff4c28e2cd60fc6620f068552f9e6cdf96ec6016390fb0528bc9"
SIZE_GZ=42498739
SIZE_RAW=348421632
WORK="/root"
SENTINEL="__END_x86flash_v2__"

ok()  { echo "   [OK]   $*"; }
die() { echo; echo "XX 中止（$1）：$2"; echo; exit 1; }
step(){ echo; echo "== $* =="; }
# 2027-01-02 QEMU 客机实测：uclient-fetch(wget) 遇到有 AAAA 记录的域名会先连 IPv6，没 IPv6 出口时
# 报 "Failed to send request"/"SSL error ... reason(5)"（dl8892/8889、GitHub raw、jsDelivr、ghproxy 全中招）；
# 加 -4 强制 IPv4 后 100% 成功。busybox wget 不认 -4，所以先探测再用。
W4=""
if command -v wget >/dev/null 2>&1; then
  wget -4 -q -T 2 -O /dev/null "http://127.0.0.1:1/" 2>&1 | grep -qiE 'unrecognized|invalid option' || W4="-4"
fi
dl()  { if command -v wget >/dev/null 2>&1; then wget $W4 -q -T 20 -O "$2" "$1"; else uclient-fetch $W4 -q -T 20 -O "$2" "$1"; fi; }
bytes(){ echo $(( $1 / 1024 / 1024 )); }

echo "=========================================================="
echo "  x86 强刷  v2   逐项校验版（任一不符立即中止）"
echo "=========================================================="

# ---------------- 0/7 脚本自身完整性 ----------------
step "0/7 脚本完整性"
[ -f "$0" ] || die "0/7" "拿不到脚本自身路径（$0）"
if tail -n 1 "$0" 2>/dev/null | grep -q "$SENTINEL"; then
  ok "哨兵存在，脚本下载完整"
else
  die "0/7" "脚本末尾缺哨兵 $SENTINEL —— 下载被截断，删掉重下：rm -f $0"
fi
command -v gzip >/dev/null 2>&1 || die "0/7" "缺 gzip"
command -v sha256sum >/dev/null 2>&1 || die "0/7" "缺 sha256sum"
ok "gzip / sha256sum 可用"

# ---------------- 1/7 系统 ----------------
step "1/7 系统与平台"
[ -r /etc/openwrt_release ] || die "1/7" "没有 /etc/openwrt_release —— 这台不是 OpenWrt 系"
. /etc/openwrt_release
echo "   ID=${DISTRIB_ID:-?}  RELEASE=${DISTRIB_RELEASE:-?}  ARCH=${DISTRIB_ARCH:-?}  TARGET=${DISTRIB_TARGET:-?}"

case "${DISTRIB_ID:-}" in
  OpenWrt|ImmortalWrt|iStoreOS|LEDE) ok "发行版 ${DISTRIB_ID} 属于 OpenWrt 系" ;;
  "")
    die "1/7" "/etc/openwrt_release 里没有 DISTRIB_ID" ;;
  *)
    # 定制/魔改固件常把 DISTRIB_ID 写成版本号或乱值（2026-12-17 实测 Kiddin'
    # 23.05.0-rc3 写的是 DISTRIB_ID='1004'），但 /etc/os-release 仍如实标着
    # NAME="OpenWrt" / ID="openwrt" / OPENWRT_BOARD=x86/64 —— 那就是 OpenWrt 系。
    # 判据取 os-release，不取可能被魔改的 DISTRIB_ID。
    if [ -r /etc/os-release ]; then
      . /etc/os-release 2>/dev/null
      case "${NAME:-} ${ID:-} ${ID_LIKE:-}" in
        *OpenWrt*|*openwrt*|*LEDE*|*lede*|*ImmortalWrt*|*iStoreOS*)
          ok "DISTRIB_ID=${DISTRIB_ID} 是魔改值，但 os-release 判定为 ${NAME:-?}（${ID:-?}）属 OpenWrt 系" ;;
        *)
          die "1/7" "发行版是 ${DISTRIB_ID}，且 os-release 也不认（${NAME:-?} / ${ID:-?}），sysupgrade 行为不可信" ;;
      esac
    else
      die "1/7" "发行版是 ${DISTRIB_ID}，不在 OpenWrt 系（OpenWrt/ImmortalWrt/iStoreOS/LEDE），且没有 /etc/os-release 可复核，sysupgrade 行为不可信"
    fi
    ;;
esac

case "${DISTRIB_TARGET:-none}" in
  x86/64|x86/generic|x86/geode) ok "目标平台 ${DISTRIB_TARGET}" ;;
  *) die "1/7" "目标平台是 ${DISTRIB_TARGET:-未知}，不是 x86 —— 刷了必砖" ;;
esac

[ "${DISTRIB_ARCH:-}" = "x86_64" ] && ok "架构 x86_64" || die "1/7" "架构是 ${DISTRIB_ARCH:-未知}，不是 x86_64"

[ -x /sbin/sysupgrade ] && ok "/sbin/sysupgrade 存在" || die "1/7" "找不到 /sbin/sysupgrade"

# ---------------- 2/7 目标磁盘 ----------------
step "2/7 目标磁盘（刷错盘 = 丢数据）"
# 取 / 的块设备名。三条路依次兜底（任何一条拿到真名就停）：
#   ① lsblk —— 最准，但 OpenWrt 的 busybox 常没编进去（返回空，别当"没系统盘"）
#   ② /proc/mounts 的 / 来源 —— 常见是 /dev/root 这个内核别名
#   ③ 别名 root/rootfs -> 用 mountinfo 的 major:minor 反查 /sys/dev/block/<maj:min>
# 2026-12-11 实测：25.12.6 上 lsblk 不存在，②拿到 /dev/root，旧代码剥成 "root"
# 后落进下面的黑名单，把 31.5G 的 ELSKY-32G 判成"内存/loop 虚拟设备"直接中止。
ROOTPART=""
if command -v lsblk >/dev/null 2>&1; then
  # util-linux 的 lsblk 列名会带树线（├─sda2）：先剥掉行首非字母数字再比对，取到名再核 /sys/class/block 存在
  ROOTPART=$(lsblk -o NAME,MOUNTPOINTS 2>/dev/null | awk '{n=$1; gsub(/^[^A-Za-z0-9]+/, "", n); if (n=="") next; if ($2=="/rom" || $2=="/" || $2=="/overlay") {print n; exit}}')
  if [ -n "$ROOTPART" ] && [ ! -e "/sys/class/block/$ROOTPART" ]; then ROOTPART=""; fi
fi
if [ -z "$ROOTPART" ]; then
  ROOTSRC=$(awk '$2=="/" {print $1; exit}' /proc/mounts 2>/dev/null)
  ROOTPART="${ROOTSRC#/dev/}"
  # 2027-01-02 实测：上一版 24.10.8 x86 镜像没编 lsblk，/ 的源是 overlayfs:/overlay
  # （不是 /dev/xxx），拿去查 /sys/class/block 必失败 -> 改取 /overlay 的源（/dev/loop0），
  # 交给下面的 loop 兜底反查 backing_file 对应的真实分区
  case "$ROOTSRC" in
    /dev/*) ;;
    *)
      OVSRC=$(awk '$2=="/overlay" {print $1; exit}' /proc/mounts 2>/dev/null)
      case "$OVSRC" in
        /dev/*) ROOTPART="${OVSRC#/dev/}" ;;
      esac
      ;;
  esac
fi
case "$ROOTPART" in
  ""|root|rootfs)
    MM=$(awk '$5=="/" {print $3; exit}' /proc/self/mountinfo 2>/dev/null)
    if [ -n "${MM:-}" ]; then
      REAL=$(readlink -f "/sys/dev/block/$MM" 2>/dev/null)
      [ -n "$REAL" ] && ROOTPART=$(basename "$REAL")
    fi
    ;;
esac
case "$ROOTPART" in
  ""|root|rootfs)
    PU=$(sed -n 's/.*root=PARTUUID=\([^ ]*\).*/\1/p' /proc/cmdline 2>/dev/null)
    if [ -n "${PU:-}" ] && command -v blkid >/dev/null 2>&1; then
      DEV=$(blkid -t "PARTUUID=$PU" -o device 2>/dev/null | head -1)
      [ -n "$DEV" ] && ROOTPART="${DEV#/dev/}"
    fi
    ;;
esac
[ -n "$ROOTPART" ] || die "2/7" "识别不出系统盘（/、/rom 都指不到块设备）"
# loop 兜底：x86 squashfs 机器上 /overlay 是 f2fs 挂 /dev/loop0，loop0 只是
# "根分区的一个视图"，真正的盘在 /sys/block/loopN/loop/backing_file
# （2026-12-17 实测本机 backing_file=/sda2，注意没有 /dev 前缀）。
# 直接把 loop* 判成虚拟设备会把正常的 x86 机器误杀（判据先验证）。
case "$ROOTPART" in
  loop*)
    BK=""
    for L in $(ls /sys/block/loop*/loop/backing_file 2>/dev/null); do
      CAND=$(cat "$L" 2>/dev/null)
      [ -n "$CAND" ] && BK="${CAND#/dev/}" && BK="${BK#/}" && break
    done
    if [ -n "${BK:-}" ] && [ -e "/sys/class/block/$BK" ]; then
      ROOTPART="$BK"
      ok "系统经 loop 视图定位到真实分区 /dev/$ROOTPART"
    else
      die "2/7" "系统盘是 loop 视图但找不到 backing_file 指向的真实分区"
    fi
    ;;
esac
case "$ROOTPART" in
  root|rootfs) die "2/7" "系统盘还是别名 $ROOTPART，反查不到真实分区（/proc/self/mountinfo 与 root= 参数都没给出块设备）" ;;
  loop*|ram*|zram*|overlay) die "2/7" "系统盘解析成 $ROOTPART（内存/loop/虚拟设备），没法整盘重写" ;;
esac
[ -e "/sys/class/block/$ROOTPART" ] || die "2/7" "/sys/class/block/$ROOTPART 不存在，识别不出系统盘"

PD=$(basename "$(dirname "$(readlink -f "/sys/class/block/$ROOTPART")")")
[ -n "$PD" ] && [ -d "/sys/block/$PD" ] || die "2/7" "从 $ROOTPART 推导不出父盘"
ok "系统在 /dev/$ROOTPART，父盘 /dev/$PD（整盘会被重写）"

LB=$(cat "/sys/block/$PD/queue/logical_block_size" 2>/dev/null || echo "?")
RO=$(cat "/sys/block/$PD/ro" 2>/dev/null || echo "?")
CAP=$(cat "/sys/block/$PD/size" 2>/dev/null || echo "0")
MODEL=$(cat "/sys/block/$PD/device/model" 2>/dev/null | tr -s ' ' | sed 's/ $//')
RM=$(cat "/sys/block/$PD/removable" 2>/dev/null || echo "?")
echo "   模型=${MODEL:-?}  容量=$(bytes $((CAP * 512)))MB   removable=$RM   ro=$RO   logical_block_size=$LB"

[ "$RO" = "0" ] || die "2/7" "/dev/$PD 是只读的（ro=$RO），写不进去"
case "$LB" in
  512) ok "扇区 512 字节，sysupgrade 可用" ;;
  4096) die "2/7" "期望 logical_block_size=512，实际 4096 —— 4Kn 盘，sysupgrade 不支持，只能用 dd 手写" ;;
  *) die "2/7" "期望 logical_block_size=512，实际 $LB —— 非常规扇区，拒绝刷写" ;;
esac
[ "${CAP:-0}" -gt 2000000 ] || die "2/7" "期望盘容量 > 1GB，实际 $(bytes $((CAP * 512)))MB"
[ "$RM" = "1" ] && echo "   !! 注意：这是可移动盘（U盘），系统就跑在它上面，刷的是这块 U 盘"

# ---------------- 3/7 引导 / Secure Boot ----------------
step "3/7 引导与 Secure Boot"
if [ -d /sys/firmware/efi ]; then
  SBV=""
  for f in /sys/firmware/efi/efivars/SecureBoot-*; do
    [ -e "$f" ] || continue
    v=$(od -An -t u1 -j 4 -N 1 "$f" 2>/dev/null | tr -d ' \n')
    [ -n "$v" ] && SBV="$v"
    break
  done
  echo "   efivars SecureBoot 原始值=${SBV:-读不到}"
  if [ "$SBV" = "1" ]; then
    die "3/7" "期望 SecureBoot=0(关闭)，实际 1(已启用) —— 未签名镜像刷完起不来，先去 BIOS 关 Secure Boot"
  fi
  SBLOG=$(dmesg 2>/dev/null | grep -i 'secure boot' | grep -i 'enabled' | head -2)
  if [ -n "$SBLOG" ]; then
    echo "$SBLOG"
    die "3/7" "内核日志显示 Secure Boot 已启用 —— 先关 SB 再刷"
  fi
  ok "UEFI 引导，Secure Boot 未启用"
else
  ok "Legacy BIOS 引导（无 /sys/firmware/efi），不受 Secure Boot 影响"
fi

# ---------------- 4/7 关键服务 ----------------
step "4/7 关键服务（整盘重写会清掉）"
ET=$(ps w 2>/dev/null | grep -c '[e]asytier')
if [ "${ET:-0}" -gt 0 ]; then
  ps w 2>/dev/null | grep '[e]asytier'
  if [ "${FORCE_ET:-0}" != "1" ]; then
    die "4/7" "EasyTier 正在跑（$ET 个进程）—— 刷完中继口全丢。先 tar 备份 /etc/easytier，或 FORCE_ET=1 强行继续"
  fi
  echo "   FORCE_ET=1，越过本项"
fi
ok "没有 EasyTier 在跑"

# ---------------- 5/7 取镜像 + 完整校验 ----------------
step "5/7 镜像获取与校验"
FILE=""
if [ -n "${1:-}" ]; then
  case "$1" in
    http://*|https://*|ftp://*)
      FILE="$WORK/${1##*/}"
      echo "   下载 $1"
      dl "$1" "$FILE" || { rm -f "$FILE"; die "5/7" "下载失败：$1"; } ;;
    *)
      [ -f "$1" ] || die "5/7" "本地文件不存在：$1"
      FILE="$1" ;;
  esac
else
  for B in "$BASE_WAN" "$BASE_CDN9" "$BASE_GITEE" "$BASE_FLASH" "$BASE_CDN" "$BASE_LAN" "$BASE_GH2"; do
    echo "   尝试 $B/$IMG_NAME"
    if dl "$B/$IMG_NAME" "$WORK/$IMG_NAME" && [ -s "$WORK/$IMG_NAME" ]; then FILE="$WORK/$IMG_NAME"; break; fi
    rm -f "$WORK/$IMG_NAME"
    echo "   这个源不行，换下一个"
  done
  [ -n "$FILE" ] || die "5/7" "所有源都下不下来（网络不通或站上文件没了）"
fi

BASE=$(basename "$FILE")
SIZE=$(wc -c < "$FILE" 2>/dev/null | tr -d ' ')
case "${SIZE:-x}" in ''|*[!0-9]*) die "5/7" "读不到文件大小：$FILE" ;; esac
echo "   文件 $BASE   $((SIZE / 1024 / 1024)) MB（$SIZE 字节）"

case "$BASE" in
  "$IMG_NAME")     EXP="${EXPECT_SHA:-$SHA_GZ}";  EXP_SIZE="$SIZE_GZ";  IS_GZ=1 ;;
  "$IMG_NAME_RAW") EXP="${EXPECT_SHA:-$SHA_RAW}"; EXP_SIZE="$SIZE_RAW"; IS_GZ=0 ;;
  *)               EXP="${EXPECT_SHA:-}";         EXP_SIZE="";         IS_GZ=0
                     [ -n "$EXP" ] || die "5/7" "自定镜像必须给完整校验值：EXPECT_SHA=<64位 sha256> sh $0 $1" ;;
esac
[ -n "$EXP_SIZE" ] && [ "$SIZE" != "$EXP_SIZE" ] && \
  die "5/7" "字节数不符 —— 期望 $EXP_SIZE，实际 $SIZE（没下全）"

case "$BASE" in
  *.gz) IS_GZ=1; gzip -t "$FILE" 2>/dev/null || die "5/7" "gzip 完整性校验失败（文件被截断）" ;;
esac

GOT=$(sha256sum "$FILE" | awk '{print $1}')
echo "   sha256 = $GOT"
[ "$GOT" = "$EXP" ] || die "5/7" "sha256 不符 —— 期望 $EXP，实际 $GOT（文件坏了或被换过，删了重下）"
ok "sha256 全 64 位一致"

# 解压后大小 + MBR 引导签名（证明它是可引导磁盘镜像，不是普通 tar/文本）
if [ "$IS_GZ" = "1" ]; then
  DEC=$(( $(gzip -dc "$FILE" 2>/dev/null | wc -c) ))
else
  DEC=$SIZE
fi
echo "   解压后 $((DEC / 1024 / 1024)) MB"
[ "$DEC" -gt 50000000 ] || die "5/7" "解压后只有 $((DEC / 1024 / 1024))MB，不像完整磁盘镜像"
[ "$DEC" -lt 2000000000 ] || die "5/7" "解压后 $((DEC / 1024 / 1024))MB 超过 2GB，明显不是本镜像"

if command -v od >/dev/null 2>&1; then
  if [ "$IS_GZ" = "1" ]; then
    SIG=$(gzip -dc "$FILE" 2>/dev/null | dd bs=1 skip=510 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
  else
    SIG=$(dd if="$FILE" bs=1 skip=510 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')
  fi
  echo "   偏移510引导签名 = $SIG"
  [ "$SIG" = "55aa" ] || die "5/7" "期望引导签名 55aa，实际 ${SIG:-空} —— 这不是可引导磁盘镜像"
  ok "MBR 引导签名 55aa"
else
  echo "   （无 od，跳过引导签名检查）"
fi

if /sbin/sysupgrade -h 2>&1 | grep -q -- '-T'; then
  if /sbin/sysupgrade -T "$FILE" >/dev/null 2>&1; then
    ok "sysupgrade -T 自检通过"
  else
    echo "   !! sysupgrade -T 自检未通过（常见于自编镜像缺元数据）；-F 可强刷，但要你确认"
  fi
fi

# ---------------- 6/7 容量复核 ----------------
step "6/7 容量复核"
CAPB=$((CAP * 512))
echo "   /dev/$PD 容量 $((CAPB / 1024 / 1024))MB   需写入约 $((DEC / 1024 / 1024))MB"
[ "$CAPB" -ge $((DEC + 67108864)) ] || \
  die "6/7" "盘容量不够 —— 需要至少 $(((DEC + 67108864) / 1024 / 1024))MB，实际 $((CAPB / 1024 / 1024))MB"
FREE=$(df -P "$WORK" 2>/dev/null | tail -1 | awk '{print $4}')
case "${FREE:-x}" in ''|*[!0-9]*) die "6/7" "读不到 $WORK 可用空间" ;; esac
# 2027-01-02 实测：跑到这里镜像已经躺在 $WORK 里（5/7 下载或本来就是本地文件），
# sysupgrade 会把镜像复制到 /tmp（tmpfs）再刷，所以 $WORK 只需留余量；
# 原口径按 SIZE 再算一遍等于把镜像算两次，104MB 小 overlay 的机器恰好差一点挂掉
NEED=32768
echo "   $WORK 可用 $((FREE / 1024))MB，需要 $((NEED / 1024))MB（镜像已在 $WORK）"
[ "$FREE" -ge "$NEED" ] || die "6/7" "工作目录空间不够 —— 需要 $((NEED / 1024))MB，实际 $((FREE / 1024))MB"
TMPD="${TMPDIR:-/tmp}"
TMPFREE=$(df -P "$TMPD" 2>/dev/null | tail -1 | awk '{print $4}')
case "${TMPFREE:-x}" in ''|*[!0-9]*) die "6/7" "读不到 $TMPD 可用空间" ;; esac
TMPNEED=$(( (SIZE / 1024) + 16384 ))
echo "   $TMPD 可用 $((TMPFREE / 1024))MB，需要 $((TMPNEED / 1024))MB（sysupgrade 会复制镜像到这里）"
[ "$TMPFREE" -ge "$TMPNEED" ] || die "6/7" "$TMPD 空间不够放镜像副本 —— 需要 $((TMPNEED / 1024))MB，实际 $((TMPFREE / 1024))MB"
ok "容量与空间都够"

# ---------------- 7/7 确认 + 刷 ----------------
# 新镜像 LAN 固定 192.168.8.1（不能从源地址猜：NAS 内网源 192.168.77.111 会被误当成新地址）
NEWIP="192.168.8.1"

step "7/7 即将刷写"
cat <<EOF
   镜像  : $FILE
   目标盘: /dev/$PD  （${MODEL:-?}，整盘重写）
   当前  : ${DISTRIB_ID:-?} ${DISTRIB_RELEASE:-?}
   方式  : sysupgrade -n -F   （不保留配置）
   刷完  : 自动重启，地址变成 ${NEWIP:-192.168.8.1}（全新 ImmortalWrt 面板版）
   首次起: 会自动再重启一次，把 GPT 分区和 overlay 扩到整盘（约 1-2 分钟），期间别断电
   备份  : 未做（-n 不保留）；要留配置现在就 Ctrl-C，另开窗口跑 sysupgrade -b
EOF

if [ "${DRY:-0}" = "1" ]; then
  echo
  echo "== DRY 模式：六道关卡全部通过，未写盘（去掉 DRY=1 才会真刷）=="
  exit 0
fi

if [ "${YES:-0}" = "1" ]; then
  echo "   YES=1，直接开刷"
else
  # 计划任务 / 后台跑（stdin 不是终端）时必须显式 YES=1，否则 read 立刻 EOF，
  # 表现成"跑了但什么都没干"。这里直接说清楚，不再静默取消。
  if [ ! -t 0 ]; then
    die "7/7" "没有交互终端也没有 YES=1（计划任务里要写 YES=1 sh $0）—— 未写盘"
  fi
  printf "   校验全部通过，输入 y 开始刷机："
  read -r ANS
  case "${ANS:-}" in
    y|Y|yes|YES|Yes) echo "   开刷" ;;
    *) die "7/7" "没输入 y（收到：${ANS:-空}）—— 未写盘" ;;
  esac
fi

# 日志放 /tmp（tmpfs）：x86 整盘重写时 /root 在正被覆盖的旧盘上。
# 用子 shell 包一层，把 sysupgrade 的退出码写到 UP_RC，3 秒后判断是否提前失败。
UP_LOG="/tmp/x86-sysupgrade.log"
UP_RC="/tmp/x86-sysupgrade.rc"
: >"$UP_LOG" 2>/dev/null || die "7/7" "写不了升级日志 $UP_LOG —— 未刷写"
rm -f "$UP_RC" 2>/dev/null
WRAP='/sbin/sysupgrade -n -F "$1"; echo "$?" >"$2"'
if command -v setsid >/dev/null 2>&1; then
  setsid sh -c "$WRAP" x86-sysupgrade "$FILE" "$UP_RC" >"$UP_LOG" 2>&1 </dev/null &
else
  nohup sh -c "$WRAP" x86-sysupgrade "$FILE" "$UP_RC" >"$UP_LOG" 2>&1 </dev/null &
fi

sleep 3
echo
if [ -s "$UP_RC" ]; then
  URC=$(cat "$UP_RC" 2>/dev/null)
  case "$URC" in ''|*[!0-9]*) URC=1 ;; esac
  if [ "$URC" -ne 0 ]; then
    echo "XX sysupgrade 提前失败（rc=$URC），未提交升级。日志：$UP_LOG"
    tail -n 20 "$UP_LOG" 2>/dev/null
    exit 1
  fi
  echo "sysupgrade 已提交（rc=0），等待升级程序重启；日志：$UP_LOG"
else
  echo "sysupgrade 3 秒内未返回退出码（可能仍在后台运行），看日志：$UP_LOG"
fi
echo "SSH 随时会断（正常，别重连硬试），等 1-2 分钟后到 ${NEWIP:-新地址} 看面板。"
echo
echo "重启前可看进度（成功后 /tmp 日志随重启消失）："
echo "  tail -n 20 $UP_LOG"
echo "重启后逐项验收："
echo "  cat /etc/openwrt_release | head -3      # 应为 ImmortalWrt 24.10.6"
echo "  uci get network.lan.ipaddr              # ${NEWIP:-192.168.8.1}"
echo "  df -h /overlay                          # 首启重启后应已扩到整盘"
echo "  ls /etc/init.d | grep -E 'uhttpd|ttyd'  # 面板+网页终端在"
echo "  ip -4 addr | grep -E 'eth|br-lan'       # 前面口在 LAN、最后一个口是 WAN"

# __END_x86flash_v2__
