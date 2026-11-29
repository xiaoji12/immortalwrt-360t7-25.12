#!/usr/bin/env bash
#
# 编译前强断言（Fail-Fast）
# 在 make download / 耗时编译之前，校验最终 .config 是否满足硬性要求。
# 任何一项不满足 -> 立即退出 1，并打印缺失项，避免浪费 1~3 小时编译时间。
#
# 用法： bash scripts/assert-config.sh .config
#
set -uo pipefail

CFG="${1:-.config}"
FAIL=0
declare -a MISSING=()

ok()   { printf '  \033[1;32m✔\033[0m %-58s %s\n' "$1" "${2:-}"; }
bad()  { printf '  \033[1;31m✘\033[0m %-58s %s\n' "$1" "${2:-}"; MISSING+=("$1"); FAIL=1; }

# 断言 =y
need_y() {
  local key="$1"
  if grep -qx "${key}=y" "$CFG"; then ok "$key"; else bad "$key" "必须为 =y"; fi
}
# 断言 =y 或 =m
need_ym() {
  local key="$1" v
  v="$(grep -E "^${key}=" "$CFG" | tail -1 | cut -d= -f2- || true)"
  if [[ "$v" == "y" || "$v" == "m" ]]; then ok "$key" "=$v"; else bad "$key" "必须为 =y 或 =m（当前:${v:-未设置}）"; fi
}
# 断言不存在
need_absent() {
  local key="$1"
  if grep -qx "${key}=y" "$CFG"; then bad "$key" "必须为 未选中"; else ok "$key" "未选中"; fi
}

[[ -f "$CFG" ]] || { echo "找不到 $CFG"; exit 1; }

echo "================ 1. 目标平台 ================"
need_y CONFIG_TARGET_mediatek
need_y CONFIG_TARGET_mediatek_filogic
need_y CONFIG_TARGET_MULTI_PROFILE

echo
echo "================ 2. MTK 闭源无线驱动（红线） ================"
need_y  CONFIG_PACKAGE_kmod-mt_wifi
need_y  CONFIG_MTK_WIFI_DRIVER
need_ym CONFIG_MTK_MT_WIFI
need_ym CONFIG_MTK_MT_AP_SUPPORT
need_y  CONFIG_PACKAGE_mtwifi-cfg-ucode
need_y  CONFIG_PACKAGE_luci-app-mtwifi-cfg
need_y  CONFIG_MTK_CHIP_MT7981
need_y  CONFIG_MTK_CONNINFRA_APSOC_MT7981

echo
echo "================ 3. 硬件加速 HNAT / WED ================"
need_y  CONFIG_PACKAGE_kmod-mediatek_hnat
need_ym CONFIG_MTK_FAST_NAT_SUPPORT
need_ym CONFIG_MTK_WHNAT_SUPPORT
need_y  CONFIG_WED_HW_RRO_SUPPORT
need_y  CONFIG_PACKAGE_luci-app-turboacc-mtk

echo
echo "================ 4. 360T7 设备（至少一个 =y，且不得混入其它机型） ================"
DEV_COUNT=0
DEV_LIST=""
for d in qihoo_360t7 qihoo_360t7-ubi; do
  if grep -qx "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_${d}=y" "$CFG"; then
    ok "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_${d}"
    DEV_COUNT=$((DEV_COUNT + 1))
    DEV_LIST="${DEV_LIST} ${d}"
  else
    bad "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_${d}" "未选中"
  fi
done
[[ $DEV_COUNT -eq 2 ]] || bad "360T7 变体数量" "期望 2 个，实际 ${DEV_COUNT}"

OTHER_DEV="$(grep -E '^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_.*=y' "$CFG" \
  | grep -vE 'qihoo_360t7' | cut -d= -f1 || true)"
if [[ -n "$OTHER_DEV" ]]; then
  bad "混入了其它 MT7981 机型" "$(echo "$OTHER_DEV" | tr '\n' ' ')"
else
  ok "未混入其它 MT7981 机型"
fi

echo
echo "================ 5. 功能组件：PPPoE / IPv6 / DDNS / UPnP / FullCone ================"
need_y CONFIG_PACKAGE_ppp
need_y CONFIG_PACKAGE_ppp-mod-pppoe
need_y CONFIG_PACKAGE_kmod-pppoe
need_y CONFIG_PACKAGE_odhcp6c
need_y CONFIG_PACKAGE_odhcpd-ipv6only
need_y CONFIG_PACKAGE_luci-proto-ppp
need_y CONFIG_PACKAGE_luci-proto-ipv6

need_y CONFIG_PACKAGE_ddns-go
need_y CONFIG_PACKAGE_luci-app-ddns-go
need_y CONFIG_PACKAGE_luci-i18n-ddns-go-zh-cn

need_y CONFIG_PACKAGE_miniupnpd-nftables
need_y CONFIG_PACKAGE_luci-app-upnp
need_y CONFIG_PACKAGE_luci-i18n-upnp-zh-cn

need_y CONFIG_PACKAGE_kmod-nft-fullcone
need_y CONFIG_PACKAGE_kmod-nft-nat

echo
echo "================ 6. 禁止项：代理 / Docker / 网盘 ================"
# 只看“真正被选中的包”（=y），并排除 *_INCLUDE_* 子选项：
# 上游 luci feed 自带 luci-app-passwall 等源码，其 Config.in 会生成 INCLUDE_* 布尔项，
# 这些子选项即使 =y 也不会安装任何插件本体，不能作为“已集成代理”的依据。
HIT="$(grep -E '^CONFIG_PACKAGE_[A-Za-z0-9._+-]+=y$' "$CFG" \
  | grep -v '_INCLUDE_' \
  | grep -Ei '(passwall|ssr-plus|vssr|openclash|nikki|homeproxy|shadowsocks|v2ray|xray|trojan|sing-box|naiveproxy|hysteria|clash|docker|dockerd|containerd|alist|clouddrive|rclone)' \
  || true)"
if [[ -n "$HIT" ]]; then
  bad "存在被禁止的插件" "$(echo "$HIT" | tr '\n' ' ')"
else
  ok "无代理 / Docker / 网盘类插件被选中"
fi

# 逐个确认已知代理插件“未选中”
for p in luci-app-passwall luci-app-openclash luci-app-homeproxy luci-app-ssr-plus luci-app-nikki luci-app-vssr luci-app-bypass; do
  need_absent "CONFIG_PACKAGE_${p}"
done
# 反向确认：驱动没被替换成开源 mt76
if grep -qx 'CONFIG_PACKAGE_kmod-mt7915e=y' "$CFG" || grep -qx 'CONFIG_PACKAGE_kmod-mt76-core=y' "$CFG"; then
  bad "检测到开源 mt76 驱动" "与闭源 mt_wifi 冲突"
else
  ok "未启用开源 mt76 驱动"
fi

echo
echo "================ 汇总 ================"
echo "设备:${DEV_LIST:- 无}"
if [[ $FAIL -ne 0 ]]; then
  echo -e "\033[1;31m断言失败，缺失/不合规项 ${#MISSING[@]} 个：\033[0m"
  printf '  - %s\n' "${MISSING[@]}"
  echo
  echo "---- 相关配置现场（便于排查）----"
  grep -nE 'CONFIG_(TARGET_DEVICE_|PACKAGE_kmod-mt_wifi|MTK_MT_WIFI|PACKAGE_kmod-nft-fullcone|PACKAGE_miniupnpd|PACKAGE_ddns-go|PACKAGE_luci-app-ddns-go)' "$CFG" | head -40
  exit 1
fi
echo -e "\033[1;32m全部断言通过，允许进入下载与编译阶段。\033[0m"
