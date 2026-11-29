#!/usr/bin/env bash
#
# 360T7 (MT7981B) ImmortalWrt 25.12 定制脚本
# ---------------------------------------------------------------
# 设计原则：
#   1. 必须以 chasey-dev/immortalwrt-mt798x-rebase:25.12 自带的
#      defconfig/mt7981-ax3000.config 作为 .config 底板（由 workflow 复制）。
#      本脚本只做「裁剪 + 追加」，绝不从零生成 .config。
#   2. 保留 MTK 闭源无线驱动（kmod-mt_wifi / MTK_MT_WIFI）、HNAT/WED。
#   3. 只保留 360T7 两个变体，关闭其余全部 MT7981 机型。
#   4. 不引入任何代理类插件与第三方 turboacc 源。
#
# 用法： bash scripts/customize.sh .config
# ---------------------------------------------------------------
set -euo pipefail

CFG="${1:-.config}"

log()  { printf '\033[1;34m[customize]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[customize][warn]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[customize][error]\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "$CFG" ]] || die "$CFG 不存在：请先复制 defconfig/mt7981-ax3000.config 到 .config"

# ---------- 0. 底板校验：必须是 MT7981 闭源模板 ----------
grep -qx 'CONFIG_TARGET_mediatek=y' "$CFG"            || die "底板缺失 CONFIG_TARGET_mediatek=y，拒绝继续（禁止从零生成 .config）"
grep -qx 'CONFIG_TARGET_mediatek_filogic=y' "$CFG"     || die "底板缺失 CONFIG_TARGET_mediatek_filogic=y"
grep -qx 'CONFIG_PACKAGE_kmod-mt_wifi=y' "$CFG"        || die "底板缺失 CONFIG_PACKAGE_kmod-mt_wifi=y，疑似不是 MTK 闭源模板"
grep -qE '^CONFIG_MTK_MT_WIFI=(y|m)$' "$CFG"           || die "底板缺失 CONFIG_MTK_MT_WIFI=y|m"

# 通用写入函数：存在则改值 / 若为 “is not set” 则替换 / 否则追加
set_opt() {
  local key="$1" val="$2"
  if grep -qE "^${key}=" "$CFG"; then
    sed -i -E "s@^${key}=.*@${key}=${val}@" "$CFG"
  elif grep -qE "^# ${key} is not set" "$CFG"; then
    sed -i -E "s@^# ${key} is not set@${key}=${val}@" "$CFG"
  else
    printf '%s=%s\n' "$key" "$val" >> "$CFG"
  fi
}

# 关闭选项（写成 “# KEY is not set” 形式，供 kconfig 正确识别）
unset_opt() {
  local key="$1"
  if grep -qE "^${key}=" "$CFG"; then
    sed -i -E "s@^${key}=.*@# ${key} is not set@" "$CFG"
  elif ! grep -qE "^# ${key} is not set" "$CFG"; then
    printf '# %s is not set\n' "$key" >> "$CFG"
  fi
}

# ---------- 1. 清除代理/科学上网相关的残留符号 ----------
log "移除代理类插件与相关 INCLUDE_* 符号"
sed -i -E \
  -e '/^CONFIG_PACKAGE_(luci-app-)?(passwall|ssr-plus|vssr|openclash|nikki|homeproxy|openwrt-passwall)[^=]*=/d' \
  -e '/^# CONFIG_PACKAGE_(luci-app-)?(passwall|ssr-plus|vssr|openclash|nikki|homeproxy)[^ ]* is not set/d' \
  -e '/^CONFIG_PACKAGE_.*_INCLUDE_(Xray|V2ray|Trojan|Shadowsocks|ShadowsocksR|Simple_Obfs|Haproxy|ChinaDNS|NaiveProxy|Hysteria)/d' \
  "$CFG"

# 显式关闭已知代理插件（上游 luci feed 自带源码，只是不选中；其 INCLUDE_* 子项与镜像无关）
for p in luci-app-passwall luci-app-openclash luci-app-homeproxy \
         luci-app-ssr-plus luci-app-nikki luci-app-vssr luci-app-bypass ; do
  unset_opt "CONFIG_PACKAGE_${p}"
done

# ---------- 2. 只保留 360T7 的两个变体 ----------
log "关闭除 360T7 之外的全部 MT7981 机型"
# 把所有 CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_xxx=y 改为 is not set
sed -i -E \
  's@^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_([A-Za-z0-9_.+-]+)=y@# CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_\1 is not set@' \
  "$CFG"
# 设备级默认包列表统一清空，交给 make defconfig 重新计算
sed -i -E '/^CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_/d' "$CFG"

cat >> "$CFG" <<'EOF'

#######################################################################
#            360T7 ONLY DEVICES (Qihoo 360T7 / 360T7 UBI)             #
#######################################################################
CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_qihoo_360t7=y
CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_qihoo_360t7=""
CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_qihoo_360t7-ubi=y
CONFIG_TARGET_DEVICE_PACKAGES_mediatek_filogic_DEVICE_qihoo_360t7-ubi=""
EOF

# ---------- 3. 精简：去掉与需求无关的包 ----------
log "精简非必需软件包"
# 说明：只是取消「显式选中」，若仍被其他包依赖，kconfig 会自动保留，不会破坏依赖树。
for pkg in \
  htop tcpdump nano libpcap libevdev libfido2 libudev-zero \
  openssh-keygen openssh-sftp-server openssl-util \
  luci-theme-argon luci-app-eqos-mtk luci-i18n-eqos-mtk-zh-cn \
  kmod-ata-core kmod-scsi-core ; do
  unset_opt "CONFIG_PACKAGE_${pkg}"
done

# 关闭 DEVEL（大量调试工具/符号，与“极致精简”相悖）
unset_opt "CONFIG_DEVEL"

# ---------- 4. 基础管理 / 拨号 / IPv6 ----------
log "启用 PPPoE 与 IPv6（含前缀委派所需的 odhcp6c/odhcpd）"
for opt in \
  CONFIG_PACKAGE_ppp \
  CONFIG_PACKAGE_ppp-mod-pppoe \
  CONFIG_PACKAGE_kmod-pppoe \
  CONFIG_PACKAGE_odhcp6c \
  CONFIG_PACKAGE_odhcpd-ipv6only \
  CONFIG_PACKAGE_luci-proto-ppp \
  CONFIG_PACKAGE_luci-proto-ipv6 ; do
  set_opt "$opt" y
done

# ---------- 5. UPnP：miniupnpd-nftables 变体 ----------
log "配置 UPnP（miniupnpd-nftables，适配 fw4/nftables）"
unset_opt "CONFIG_PACKAGE_miniupnpd"          # 旧的非变体名，25.12 已不存在
set_opt "CONFIG_PACKAGE_miniupnpd-nftables" y
set_opt "CONFIG_PACKAGE_luci-app-upnp" y
set_opt "CONFIG_PACKAGE_luci-i18n-upnp-zh-cn" y

# ---------- 6. DDNS：ddns-go（原生双栈 + 中文界面） ----------
log "配置 DDNS-Go"
set_opt "CONFIG_PACKAGE_ddns-go" y
set_opt "CONFIG_PACKAGE_luci-app-ddns-go" y
set_opt "CONFIG_PACKAGE_luci-i18n-ddns-go-zh-cn" y

# ---------- 7. FullCone NAT（nft 版，配合 fw4 原生支持） ----------
# 上游 package/network/utils/fullconenat-nft 提供 KernelPackage/nft-fullcone，
# 对应配置符号 CONFIG_PACKAGE_kmod-nft-fullcone；
# firewall4 补丁已默认写入 option fullcone '1'（/etc/config/firewall），装上即生效。
log "配置 FullCone NAT（kmod-nft-fullcone）"
set_opt "CONFIG_PACKAGE_kmod-nft-fullcone" y
set_opt "CONFIG_PACKAGE_kmod-nft-nat" y

# ---------- 8. 中文界面 & MTK 相关组件 ----------
log "启用中文语言包与 MTK 组件"
for opt in \
  CONFIG_PACKAGE_luci-i18n-base-zh-cn \
  CONFIG_PACKAGE_luci-i18n-firewall-zh-cn \
  CONFIG_PACKAGE_luci-app-turboacc-mtk \
  CONFIG_PACKAGE_luci-i18n-turboacc-mtk-zh-cn \
  CONFIG_PACKAGE_luci-app-mtwifi-cfg \
  CONFIG_PACKAGE_luci-i18n-mtwifi-cfg-zh-cn \
  CONFIG_PACKAGE_mtwifi-cfg-ucode \
  CONFIG_PACKAGE_mtkhqos_util \
  CONFIG_PACKAGE_zram-swap ; do
  set_opt "$opt" y
done

# 无线驱动 / 硬件加速关键项：显式确认（本就不应被裁剪）
for opt in \
  CONFIG_PACKAGE_kmod-mt_wifi \
  CONFIG_MTK_WIFI_DRIVER \
  CONFIG_MTK_MT_MAC \
  CONFIG_PACKAGE_kmod-mediatek_hnat \
  CONFIG_MTK_FAST_NAT_SUPPORT \
  CONFIG_WED_HW_RRO_SUPPORT ; do
  set_opt "$opt" y
done

# ---------- 9. 去重：同一 key 只保留最后一次赋值 ----------
# kconfig 对重复项取后者，但重复行会让 diff 与断言难以阅读，这里做一次收敛。
python3 - "$CFG" <<'PY'
import re, sys
p = sys.argv[1]
lines = open(p, encoding='utf-8').read().splitlines()
out, idx = [], {}
for l in lines:
    m = re.match(r'^(?:# )?(CONFIG_[A-Za-z0-9_]+)(?:=| is not set)', l)
    if m:
        k = m.group(1)
        if k in idx:
            out[idx[k]] = None
        idx[k] = len(out)
        out.append(l)
    else:
        out.append(l)
open(p, 'w', encoding='utf-8').write("\n".join(x for x in out if x is not None) + "\n")
PY

log "定制完成：$(wc -l < "$CFG") 行配置"
