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

## 注意

- 会**整盘重写**，原配置与数据全部丢失，刷前先备份 `/etc/config`。
- 刷完 LAN = 192.168.8.1，账号 root / root，网卡 eth0 为 LAN、eth1 为 WAN（DHCP）。
- 只适用于 EFI 引导的 x86-64 机器。
