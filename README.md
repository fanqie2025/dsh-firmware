# dsh-firmware

OpenWrt x86-64 固件与刷机脚本（公开下载源，国内 Gitee 节点）。

## 当前固件

| 文件 | 说明 | 大小 | sha256 |
|---|---|---|---|
| openwrt-24.10.8-x86-64-192.168.8.1-zh-argon.img.gz | OpenWrt 24.10.8 x86-64，LAN 192.168.8.1，root/root，中文 + Argon 主题 | 16317782 B | ece66555ef9571a13bfb1f979ae9d3528d3af58996f1db5f1875d76bbe5afb75 |

解压后 126123520 B，sha256 `111a61126347f9370430432164fd5e3668124938b2692b81126a7fa7878579e5`。

## 直链

```
https://gitee.com/a721976657/dsh-firmware/raw/master/openwrt-24.10.8-x86-64-192.168.8.1-zh-argon.img.gz
```

## 刷机

设备上执行：

```
wget -O /tmp/fw.img.gz "https://gitee.com/a721976657/dsh-firmware/raw/master/openwrt-24.10.8-x86-64-192.168.8.1-zh-argon.img.gz"
sha256sum /tmp/fw.img.gz          # 必须等于上面的 sha256
gzip -dc /tmp/fw.img.gz > /tmp/fw.img
sysupgrade -n -F /tmp/fw.img
```

或使用本仓 x86-flash.sh（七道关卡：系统/目标盘/SecureBoot/EasyTier/镜像校验/容量/确认）。

## 全自动刷机（测速选源）

`x86-autoflash.sh` 是生产用的自动入口：对下载源逐个实测 2 秒真实镜像（有源达到 500 KB/s 就停止继续测，选已测到的最高吞吐源）；下载完整镜像时带慢速看门（15 秒平均低于 50 KB/s 就杀掉换下一个源，不干等 600 秒），校验字节数 + sha256；再下载 `x86-flash.sh` 并校验固定 sha256、哨兵和内置镜像常量；最后带 `YES=1` 调七道关卡，全部通过才 `sysupgrade -n -F`。镜像源含 家宽下载站 HTTP、海外 VPS（`http://107.150.5.52:50808/dl/x86` 与 `https://dinghai.52113148.xyz/dl/x86`）、ghfast/jsDelivr/ghproxy/GitHub 与 8889/NAS。设备端只有 busybox `wget`/`uclient-fetch`，不支持 Range 断点续传，所以不做多段并发下载（16 MB 单流够用）。

设备上执行（会整盘重写，不保留配置）：

```
wget -q -T 20 -O /root/x86-autoflash.sh "http://dl.88v.us.ci:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/x86-autoflash.sh"
sh /root/x86-autoflash.sh
```

只校验不刷：

```
DRY=1 sh /root/x86-autoflash.sh
```

EasyTier 正在跑时脚本会按原规则中止；确认要强刷才用 `FORCE_ET=1 sh /root/x86-autoflash.sh`。

计划任务（必须删掉旧的 `/tmp/.f.lock` 那条，避免两套脚本并发）。推荐用下面这一行「多源自取 + 校验」：按顺序试 下载站 HTTP → 海外 VPS（直连 50808 / CF 域名）→ Gitee → ghfast → jsDelivr → ghproxy → GitHub，第一个 sha256 对上的就用，全部失败就等下一分钟重试：

```
* * * * * for u in "http://dl.88v.us.ci:8892/\%E5\%9B\%BA\%E4\%BB\%B6\%E5\%BA\%93/14-x86\%E8\%BD\%AF\%E8\%B7\%AF\%E7\%94\%B1/x86-autoflash.sh" "http://107.150.5.52:50808/dl/x86/x86-autoflash.sh" "https://dinghai.52113148.xyz/dl/x86/x86-autoflash.sh" "https://gitee.com/a721976657/dsh-firmware/raw/master/x86-autoflash.sh" "https://ghfast.top/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-autoflash.sh" "https://cdn.jsdelivr.net/gh/fanqie2025/dsh-firmware@master/x86-autoflash.sh" "https://ghproxy.net/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-autoflash.sh" "https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-autoflash.sh"; do echo "[$(date)] try $u" >>/tmp/x86-autoflash.log; wget -q -T 15 -O /tmp/x86-autoflash.new "$u" 2>>/tmp/x86-autoflash.log; [ "$(sha256sum /tmp/x86-autoflash.new 2>/dev/null | awk '{print $1}')" = "2b29bff7f70247a8bdfb4f609e08b6fbb0d4ad4d876a6a69a06513d1f1843d28" ] && break; rm -f /tmp/x86-autoflash.new; done; [ -s /tmp/x86-autoflash.new ] && mv -f /tmp/x86-autoflash.new /tmp/x86-autoflash.sh && sh /tmp/x86-autoflash.sh >>/tmp/x86-autoflash.log 2>&1
```

- crontab 里 `%` 必须写成 `\%`（crond 会把没转义的 `%` 当换行截断命令），上面这行已经转义好，直接贴进 `crontab -e`。
- 2026-12-31 实测：顾客网络 HTTPS 被劫持时（jsDelivr / raw.githubusercontent 报 `Server hostname does not match SSL certificate`），只写两个 HTTPS 源的旧计划任务会每分钟静默失败、`/tmp/x86-autoflash.sh` 永远不生成；下载站 HTTP（`dl.88v.us.ci:8892`）能下，所以把 HTTP 源放第一个，并靠 sha256 校验挡住坏文件/劫持页。
- 改过 `x86-autoflash.sh` 要同步更新这行里的 sha256 和上面文件表。
- 脚本已经放到设备上时，也可以用短的一行：`* * * * * sh /root/x86-autoflash.sh >>/tmp/x86-autoflash.log 2>&1`

升级日志固定写到 `/tmp/x86-sysupgrade.log`（计划任务日志也请放 `/tmp`）：x86 刷机是整盘重写，`/root` 在正被覆盖的旧盘上，边写盘边落日志有污染新镜像的风险。`x86-flash.sh` 拉起 `sysupgrade` 后等 3 秒读取其退出码：提前非 0 退出就报错并返回非 0，自动脚本会释放锁；返回 0 或 3 秒内还没返回才放行并写 `submitted` 锁。`/tmp` 日志在成功重启后会消失，失败未重启时可用 `tail -n 20 /tmp/x86-sysupgrade.log` 查看。

脚本特性：单实例锁 `/tmp/x86-autoflash.lock`（失败自动释放；提交刷写后写成 `submitted` 保留到重启，防止 cron 重入）；镜像已有且校验通过时跳过测速下载；最优源最终下载失败会按测速名次回退；所有源失败返回非 0，下一轮可重试。已在跑旧版计划任务的机器，需把 crontab 里的 `>>/root/x86-autoflash.log` 改成 `>>/tmp/x86-autoflash.log`。

## 注意

- 会**整盘重写**，原配置与数据全部丢失，刷前先备份 `/etc/config`。
- 刷完 LAN = 192.168.8.1，账号 root / root，网卡 eth0 为 LAN、eth1 为 WAN（DHCP）。
- 只适用于 EFI 引导的 x86-64 机器。
