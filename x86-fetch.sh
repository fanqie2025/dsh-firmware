#!/bin/sh
# 定海 x86 计划任务入口（2027-01-02 版，对应 ImmortalWrt 15.0.0 镜像）
# 由 crontab 每分钟调起：取 x86-autoflash.sh（校验固定 sha256）-> 调起它（默认刷机，DRY=1 只校验）
# 下载全部强制 IPv4（-4）：2027-01-02 QEMU 客机实测 uclient-fetch 先连 IPv6，没 IPv6 出口时会失败
LOG=/tmp/x86-autoflash.log
SHA=5f946da48982be34cbb7debf3554b50bb62660891314446a5c3ad0023f626155
AUTO=/tmp/x86-autoflash.sh
W4=""
if command -v wget >/dev/null 2>&1; then
  wget -4 -q -T 2 -O /dev/null "http://127.0.0.1:1/" 2>&1 | grep -qiE 'unrecognized|invalid option' || W4="-4"
fi

if [ "$(sha256sum "$AUTO" 2>/dev/null | awk '{print $1}')" != "$SHA" ]; then
  rm -f /tmp/x86-autoflash.new
  for u in \
    "http://dl.88v.us.ci:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/x86-autoflash.sh" \
    "https://dl.88v.us.ci:8889/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/x86-autoflash.sh" \
    "https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-autoflash.sh" \
    "https://cdn.jsdelivr.net/gh/fanqie2025/dsh-firmware@master/x86-autoflash.sh" \
    "https://ghproxy.net/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-autoflash.sh" \
    "https://gitee.com/a721976657/dsh-firmware/raw/master/x86-autoflash.sh" \
    "http://192.168.77.111:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/x86-autoflash.sh"; do
    echo "[$(date)] fetch try $u" >> "$LOG"
    wget $W4 -q -T 15 -O /tmp/x86-autoflash.new "$u" 2>>"$LOG"
    if [ "$(sha256sum /tmp/x86-autoflash.new 2>/dev/null | awk '{print $1}')" = "$SHA" ]; then
      mv -f /tmp/x86-autoflash.new "$AUTO"
      echo "[$(date)] fetch ok: $u" >> "$LOG"
      break
    fi
    rm -f /tmp/x86-autoflash.new
  done
fi
[ "$(sha256sum "$AUTO" 2>/dev/null | awk '{print $1}')" = "$SHA" ] || { echo "[$(date)] fetch fail: 所有源都没拿到 sha 对得上的 x86-autoflash.sh" >> "$LOG"; exit 1; }
DRY="${DRY:-0}" sh "$AUTO" >> "$LOG" 2>&1
# __END_x86fetch__
