# 360T7 ImmortalWrt 25.12 云编译（MT7981B / 闭源无线）

奇虎 360T7（MT7981B，128MB NAND / 256MB RAM）专用 ImmortalWrt 固件自动编译仓库。
目标是 **Wi-Fi 信号尽可能强 + 系统极致精简**：只保留拨号上网、IPv6、DDNS、UPnP、FullCone NAT，其余一律不装。

> **状态**：CI 已全绿（[run #6](https://github.com/xiaoji12/immortalwrt-360t7-25.12/actions/runs/46312304623)，61 分钟，88 项编译前断言全通过）。
> 最新固件：[Release 360t7-6-1](https://github.com/xiaoji12/immortalwrt-360t7-25.12/releases/tag/360t7-6-1)。

## 一、技术底座

| 项目 | 取值 |
| --- | --- |
| 源码 | `https://github.com/chasey-dev/immortalwrt-mt798x-rebase` 分支 `25.12` |
| 内核 | Linux 6.12 + MTK 闭源无线驱动（`mt_wifi`） |
| `.config` 底板 | `defconfig/mt7981-ax3000.config`（上游自带 MT7981 闭源模板） |
| 目标机型 | `qihoo_360t7`、`qihoo_360t7-ubi` |
| 镜像格式 | 仅 `sysupgrade.itb`（UBI 布局，`KERNEL_IN_UBI=1`，`UBINIZE_OPTS=-E 5`） |
| 编译环境 | Ubuntu 24.04 GitHub Runner，依赖取自 ImmortalWrt 官方 README 的 Debian/Ubuntu 清单 |

> **红线**：`.config` 由上游闭源模板裁剪而来，绝不从零生成；不替换 `mt76`；不引入第三方 `turboacc` 源；不引入任何代理 feed。

## 二、固件包含什么

**基础**
- LuCI（中文界面：`luci-i18n-base-zh-cn`、`luci-i18n-firewall-zh-cn`）
- PPPoE 拨号：`ppp` / `ppp-mod-pppoe` / `kmod-pppoe` / `luci-proto-ppp`
- IPv6：`odhcp6c`（WAN 侧 DHCPv6-PD 客户端）+ `odhcpd-ipv6only`（LAN 侧 RA/DHCPv6 下发）+ `luci-proto-ipv6`
- DDNS：`ddns-go`（原生双栈，含 IPv4/IPv6）+ `luci-app-ddns-go`（中文）
- UPnP：`miniupnpd-nftables`（nftables 变体，fw4 兼容）+ `luci-app-upnp`（中文）
- FullCone NAT：`kmod-nft-fullcone`（上游 `package/network/utils/fullconenat-nft`，nft `fullcone` 表达式）
- 硬件加速：`kmod-mediatek_hnat` + `mtkhnat`/WED，UI 由 `luci-app-turboacc-mtk` 管理
- 无线调优：`luci-app-mtwifi-cfg`（MTK 闭源无线专用配置页）

**刻意不包含**
- 任何代理 / 科学上网插件（passwall、openclash、nikki、homeproxy、ssr-plus、v2ray、xray…）
- Docker、网盘（alist / rclone / clouddrive）、下载器、多媒体服务
- 第三方 `turboacc` 仓库（沿用上游自带的 `luci-app-turboacc-mtk` 与 HNAT）

## 三、机型与 U-Boot 对应关系

| Profile | 设备名 | 镜像 | preloader（仅供救砖参考） |
| --- | --- | --- | --- |
| `qihoo_360t7` | 360T7 | `...sysupgrade.itb` | `mt7981-bl2 spim-nand-ddr3-1866` |
| `qihoo_360t7-ubi` | 360T7 (UBI) | `...sysupgrade.itb` | `mt7981-bl2 spim-nand-ubi-ddr3-1866` |

两个变体都只产出 `sysupgrade.itb`，没有 factory 镜像，属于 UBI 布局。
**若不确定自己的 U-Boot 属于哪种分区布局，请优先核对 U-Boot 作者说明（如 H 大 108M/110M U-Boot）后再刷**；变体与分区不匹配会导致无法启动。

## 四、如何触发编译

1. 打开仓库 **Actions** → 左侧 `Build-360T7-ImmortalWrt-25.12` → **Run workflow**。
2. 可选输入：
   - `use_ccache`：启用 ccache 缓存（第二次编译显著加速，首次无收益）。
   - `publish_release`：编译成功后自动创建 Release（默认开启）。
3. 编译约 60–120 分钟（Runner 4 核）。成功后：
   - Actions Artifacts：`immortalwrt-360t7-<run>`，含 `*360t7*.itb`、`.manifest`、`sha256sums`、最终 `.config`；
   - Releases：同名 tag `360t7-<run>-<attempt>`。

流程内置 **编译前强断言**（`scripts/assert-config.sh`）：闭源无线、HNAT/WED、360T7 设备、DDNS/UPnP/FullCone 任一缺失，或检出代理类插件，立即失败并打印缺失项，不会进入数小时的编译。

## 五、脚本说明

- `scripts/customize.sh`：以模板为底板做「裁剪 + 追加」，只保留 360T7 两个变体，关闭代理残留符号与冗余包，开启 PPPoE/IPv6/DDNS/UPnP/FullCone。
- `scripts/assert-config.sh`：编译前断言，逐项打印 ✔/✘。
- `files/etc/uci-defaults/99-360t7-cn`：首次启动把无线地区码设为 `CN`（不改信道，避免强行写入不合法频宽）。

## 六、刷机后需要手动核验

1. **5G 地区码 / 信道**：`网络 → 无线 → 5G → 高级设置`，确认 Region 为 `CN`；信道建议 `149`、频宽 `80MHz`（160MHz 需 DFS，稳定性差）。
2. **FullCone 是否真的生效**：`防火墙 → 常规设置` 中 `FullCone NAT`（IPv4）应为启用；再用外部工具（如 NAT 类型检测）实测为 `FullCone`。
3. **FullCone 与硬件加速兼容性**：`网络 → Turbo ACC` 中 HNAT（`mediatek_hnat`）开启后复测 NAT 类型；若 UDP 映射退化为 Symmetric，需在 HNAT 与 FullCone 之间取舍（关 HNAT 换纯软转发）。
4. **IPv6 前缀委派**：`状态 → 概览` 查看 WAN 是否拿到 `/60`、`/56` 前缀，LAN 客户端是否能拿到公网 IPv6 并访问外网。
5. **DDNS**：`服务 → DDNS-Go` 中分别配置 IPv4（接口方式取 WAN）与 IPv6（取前缀/接口地址），确认解析记录随拨号更新。
