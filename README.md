# dsh-firmware

定海 ImmortalWrt x86-64 固件与刷机脚本（公开下载源，国内 Gitee / 家宽下载站节点）。

## 当前固件（2027-01-02 发布）

| 文件 | 说明 | 大小 | sha256 |
|---|---|---|---|
| dinghai-generic-15.0.0-x86qemu-combined-efi.img.gz | 定海 ImmortalWrt 24.10.6 x86-64 面板版 15.0.0，EFI 整盘镜像 | 42498739 B | c158209e46761d324a6d2e357bc44a3cda19d7b98f264c04de0df1112c4f6247 |
| x86-fetch.sh | 计划任务入口：取 autoflash 并调起（下载强制 IPv4） | 2045 B | 9010f99cc48477ccaf93f5810fc39a2d6f6aa0f15445acd8f82fcccc701f6bf8 |
| x86-autoflash.sh | 全自动入口：测速选源、慢源换源、校验、回退、单实例锁 | 13448 B | 5f946da48982be34cbb7debf3554b50bb62660891314446a5c3ad0023f626155 |
| x86-flash.sh | 七道关卡刷写脚本（任一不符立即中止，零写盘） | 20682 B | 451a29feba4fc1fb70b1fcdf06c72f8eaec30d7c9ccd6cdc5b9688974f633324 |

镜像解压后 348421632 B，sha256 `3de33e95406dff4c28e2cd60fc6620f068552f9e6cdf96ec6016390fb0528bc9`。

镜像特性：

- ImmortalWrt 24.10.6 x86-64，LAN `192.168.8.1`，root/root，中文面板 + ttyd 网页终端（`http://192.168.8.1:7681`，只监听 br-lan）。
- 网口：≥2 口时前口全进 LAN、最后一个口做 WAN（WAN/WAN6 DHCP）；单口时 eth0 只做 LAN（删 wan/wan6）。
- 首启自动整盘扩容：GPT 扩到整盘 → 自动重启一次 → F2FS overlay 扩到整盘（8G 盘实测 7.9G）。
- 国内软件源 USTC，`dsh-opkg-mirror list` 可切 ustc/nju/pku/downloads.immortalwrt；面板三件套 + mihomo/jq。
- 已 QEMU 8G 盘双口实跑验收（面板 28s 200、ttyd 200、overlay 7.9G、eth1 拿 WAN DHCP、`DRY=1 sh x86-flash.sh` 全过）。

## 直链（镜像）

```
http://dl.88v.us.ci:8892/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/dinghai-generic-15.0.0-x86qemu-combined-efi.img.gz
https://dl.88v.us.ci:8889/%E5%9B%BA%E4%BB%B6%E5%BA%93/14-x86%E8%BD%AF%E8%B7%AF%E7%94%B1/dinghai-generic-15.0.0-x86qemu-combined-efi.img.gz
https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/dinghai-generic-15.0.0-x86qemu-combined-efi.img.gz
```

（Gitee raw 对大文件返回 403、jsDelivr 对 >20MB 文件返回 404，这两个源只用于小脚本；海外 VPS 两个地址已 404，已从脚本候选移除。）

## 手动刷机

设备上执行（会整盘重写，不保留配置）：

```
wget -4 -q -T 20 -O /tmp/x86-fetch.sh "http://dl.88v.us.ci:8892/固件库/14-x86软路由/x86-fetch.sh"
DRY=1 sh /tmp/x86-fetch.sh     # 只校验不刷
sh /tmp/x86-fetch.sh           # 真刷
```

也可以直接用 `x86-autoflash.sh`（`DRY=1 sh /root/x86-autoflash.sh` / `sh /root/x86-autoflash.sh`），或单独用 `x86-flash.sh`：

```
DRY=1 sh x86-flash.sh                 # 自动取镜像，只校验
sh x86-flash.sh <本地或URL镜像>       # 需 EXPECT_SHA=<64位sha256>
FORCE_ET=1 sh x86-flash.sh            # 忽略 EasyTier 在跑
```

`x86-autoflash.sh`：对下载源逐个实测 2 秒真实镜像（有源达到 500 KB/s 就停止继续测，选已测到的最高吞吐源）；下载完整镜像时带慢速看门（15 秒平均低于 50 KB/s 就杀掉换下一个源），校验字节数 + sha256；再下载 `x86-flash.sh` 并校验固定 sha256、哨兵和内置镜像常量；最后带 `YES=1` 调七道关卡，全部通过才 `sysupgrade -n -F`。设备端只有 busybox `wget`/`uclient-fetch`，不支持 Range 断点续传，所以不做多段并发下载。镜像源顺序：dl8892（家宽下载站 HTTP，主源）→ dl8889（HTTPS）→ Gitee → ghfast → jsDelivr → ghproxy → GitHub raw → 内网 NAS `192.168.77.111:8892`。

**所有下载都强制 IPv4（`-4`）**：2027-01-02 QEMU 客机实测，uclient-fetch 遇到有 AAAA 记录的域名会先连 IPv6，设备没有 IPv6 出口时报 `Failed to send request` / `SSL error ... reason(5)`；`-4` 后 dl8892/8889、GitHub raw、jsDelivr、ghproxy 全部正常。脚本会先探测 `wget` 是否支持 `-4`（busybox wget 不支持时自动不加）。

## 计划任务（自动找源刷机）

设备上 `crontab -e`，先删掉旧的 `/tmp/.f.lock` / `x86-autoflash.sh` 那几行，再贴这一行（整行不含 `%`，直接贴）：

```
* * * * * for u in "http://dl.88v.us.ci:8892/固件库/14-x86软路由/x86-fetch.sh" "https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-fetch.sh" "https://cdn.jsdelivr.net/gh/fanqie2025/dsh-firmware@master/x86-fetch.sh" "https://ghproxy.net/https://raw.githubusercontent.com/fanqie2025/dsh-firmware/master/x86-fetch.sh" "https://gitee.com/a721976657/dsh-firmware/raw/master/x86-fetch.sh"; do wget -4 -q -T 15 -O /tmp/x86-fetch.new "$u" 2>/dev/null; tail -n 1 /tmp/x86-fetch.new 2>/dev/null | grep -q "__END_x86fetch__" && mv -f /tmp/x86-fetch.new /tmp/x86-fetch.sh && break; rm -f /tmp/x86-fetch.new; done; [ -s /tmp/x86-fetch.sh ] && sh /tmp/x86-fetch.sh >>/tmp/x86-fetch.log 2>&1
```

- `x86-fetch.sh` 末行哨兵 `# __END_x86fetch__` 判断下载完整；它再取 `x86-autoflash.sh` 并校验 sha256（`5f946da4…`），然后以 `DRY=0` 调起（要只校验就把 `sh /tmp/x86-fetch.sh` 临时改成 `DRY=1 sh /tmp/x86-fetch.sh`）。
- 为什么不用 `%`：busybox crond 不认 `\%`，会把反斜杠原样传给 wget 导致 404；所以这一行用中文路径原文（uclient-fetch 配合 `-4` 实测可用），后面几个 ASCII 源兜底。
- 改过任何脚本都要同步更新本 README 和 `说明.md` 里的 sha256 / 计划任务行。
- 日志：`/tmp/x86-fetch.log`、`/tmp/x86-autoflash.log`、刷写日志 `/tmp/x86-sysupgrade.log`（都放 `/tmp`，整盘重写时 `/root` 在旧盘上，边写盘边落日志有污染风险）。

脚本特性：单实例锁 `/tmp/x86-autoflash.lock`（失败自动释放；提交刷写后写成 `submitted` 保留到重启，防止 cron 重入）；镜像已有且校验通过时跳过测速下载；最优源最终下载失败会按测速名次回退；所有源失败返回非 0，下一轮可重试。`x86-flash.sh` 拉起 `sysupgrade` 后等 3 秒读取其退出码：提前非 0 退出就报错并返回非 0，自动脚本会释放锁；返回 0 或 3 秒内还没返回才放行并写 `submitted` 锁。

## 注意

- 会**整盘重写**，原配置与数据全部丢失，刷前先备份 `/etc/config`。
- 刷完 LAN = 192.168.8.1，账号 root / root；首启会自动再重启一次扩容（约 1–2 分钟），期间别断电。
- 只适用于 EFI 引导的 x86-64 机器；SecureBoot 必须关闭；4Kn 盘（logical_block_size=4096）不支持。
- 下载镜像需要 `/root` 有 ≥ 50MB 空闲；`/tmp`（tmpfs）需 ≥ 60MB 给 `sysupgrade` 复制镜像。
- 2027-01-02 本机/客机实测源可用性：dl8892 ✓、dl8889 ✓、GitHub raw ✓、ghproxy ✓、jsDelivr（小脚本）✓、Gitee raw 小脚本时好时坏（大文件 403）、ghfast.top ✗。
