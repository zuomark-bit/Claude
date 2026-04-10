#!/usr/bin/env bash
# WireGuard 服务器端一键修复脚本
# 用法: 在服务器 (164.90.150.35) 上以 root 运行
#   sudo bash fix-wireguard-server.sh
#
# 本脚本只修复"隧道通但上不了网"这一类问题, 不会覆盖现有密钥.
# 它会:
#   1. 开启并持久化 IPv4 转发
#   2. 自动检测出口网卡 (WAN)
#   3. 为 wg0 添加 iptables MASQUERADE + FORWARD 规则
#   4. 持久化 iptables 规则 (iptables-persistent)
#   5. 如果启用了 UFW, 配置转发策略并放行 51280/udp
#   6. 修正 /etc/wireguard/wg0.conf 的 PostUp/PostDown, 让重启后依然生效
#   7. 重启 wg-quick@wg0 并打印状态

set -euo pipefail

RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; BLU=$'\033[34m'; RST=$'\033[0m'
info() { printf "%s==>%s %s\n" "$BLU" "$RST" "$*"; }
ok()   { printf "  %s✓%s %s\n" "$GRN" "$RST" "$*"; }
warn() { printf "  %s!%s %s\n" "$YLW" "$RST" "$*"; }
die()  { printf "  %s✗%s %s\n" "$RED" "$RST" "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "请用 root 运行: sudo bash $0"

WG_IF="wg0"
WG_PORT="51280"
WG_CONF="/etc/wireguard/${WG_IF}.conf"

[[ -f "$WG_CONF" ]] || die "找不到 $WG_CONF, 请先按指南生成服务器配置"

# -------------------------------------------------------------------
info "1/7  开启 IPv4 转发"
# -------------------------------------------------------------------
sysctl -w net.ipv4.ip_forward=1 >/dev/null
ok "运行时已开启 net.ipv4.ip_forward=1"

SYSCTL_FILE="/etc/sysctl.d/99-wireguard.conf"
cat > "$SYSCTL_FILE" <<'EOF'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
sysctl --system >/dev/null
ok "持久化到 $SYSCTL_FILE"

# -------------------------------------------------------------------
info "2/7  检测出口网卡 (WAN interface)"
# -------------------------------------------------------------------
WAN_IF=$(ip route show default | awk '/default/ {print $5; exit}')
[[ -n "$WAN_IF" ]] || die "无法检测出口网卡, 检查 ip route show default"
ok "出口网卡: $WAN_IF"

# -------------------------------------------------------------------
info "3/7  配置 iptables NAT + FORWARD (当前会话)"
# -------------------------------------------------------------------
# 幂等: 先删再加
iptables -t nat -D POSTROUTING -o "$WAN_IF" -j MASQUERADE 2>/dev/null || true
iptables -D FORWARD -i "$WG_IF" -j ACCEPT 2>/dev/null || true
iptables -D FORWARD -o "$WG_IF" -j ACCEPT 2>/dev/null || true

iptables -t nat -A POSTROUTING -o "$WAN_IF" -j MASQUERADE
iptables -A FORWARD -i "$WG_IF" -j ACCEPT
iptables -A FORWARD -o "$WG_IF" -j ACCEPT
ok "iptables 规则已就位"

# -------------------------------------------------------------------
info "4/7  持久化 iptables 规则 (iptables-persistent / netfilter-persistent)"
# -------------------------------------------------------------------
if ! dpkg -s iptables-persistent >/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
  echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables-persistent >/dev/null
  ok "已安装 iptables-persistent"
fi
mkdir -p /etc/iptables
iptables-save  > /etc/iptables/rules.v4
ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true
ok "规则已保存到 /etc/iptables/rules.v4"

# -------------------------------------------------------------------
info "5/7  修正 wg0.conf 的 PostUp/PostDown 和 ListenPort"
# -------------------------------------------------------------------
cp -a "$WG_CONF" "${WG_CONF}.bak.$(date +%s)"
ok "已备份 $WG_CONF"

# 移除旧的 PostUp/PostDown/ListenPort 行, 稍后重新插入干净的版本
python3 - "$WG_CONF" "$WAN_IF" "$WG_IF" "$WG_PORT" <<'PY'
import re, sys, pathlib
path, wan, wif, port = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
text = pathlib.Path(path).read_text()

# 找到 [Interface] 段
lines = text.splitlines()
out, in_iface, iface_done = [], False, False
seen_listen = False
for line in lines:
    stripped = line.strip()
    if stripped.startswith('[') and stripped.endswith(']'):
        if in_iface and not iface_done:
            # 离开 [Interface], 补齐需要的键
            if not seen_listen:
                out.append(f"ListenPort = {port}")
            out.append(f"PostUp = iptables -A FORWARD -i {wif} -j ACCEPT; iptables -A FORWARD -o {wif} -j ACCEPT; iptables -t nat -A POSTROUTING -o {wan} -j MASQUERADE")
            out.append(f"PostDown = iptables -D FORWARD -i {wif} -j ACCEPT; iptables -D FORWARD -o {wif} -j ACCEPT; iptables -t nat -D POSTROUTING -o {wan} -j MASQUERADE")
            out.append("")
            iface_done = True
        in_iface = (stripped.lower() == '[interface]')
        out.append(line)
        continue
    if in_iface and not iface_done:
        low = stripped.lower()
        if low.startswith('postup') or low.startswith('postdown'):
            continue  # drop old
        if low.startswith('listenport'):
            out.append(f"ListenPort = {port}")
            seen_listen = True
            continue
    out.append(line)

if in_iface and not iface_done:
    if not seen_listen:
        out.append(f"ListenPort = {port}")
    out.append(f"PostUp = iptables -A FORWARD -i {wif} -j ACCEPT; iptables -A FORWARD -o {wif} -j ACCEPT; iptables -t nat -A POSTROUTING -o {wan} -j MASQUERADE")
    out.append(f"PostDown = iptables -D FORWARD -i {wif} -j ACCEPT; iptables -D FORWARD -o {wif} -j ACCEPT; iptables -t nat -D POSTROUTING -o {wan} -j MASQUERADE")

pathlib.Path(path).write_text("\n".join(out).rstrip() + "\n")
PY
chmod 600 "$WG_CONF"
ok "已重写 $WG_CONF 的 PostUp/PostDown (WAN=$WAN_IF, Port=$WG_PORT)"

# -------------------------------------------------------------------
info "6/7  UFW 配置 (如果启用)"
# -------------------------------------------------------------------
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  if ! grep -qE '^\s*DEFAULT_FORWARD_POLICY\s*=\s*"ACCEPT"' /etc/default/ufw; then
    sed -i 's/^DEFAULT_FORWARD_POLICY=.*/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw
    ok "修改 /etc/default/ufw 默认转发策略为 ACCEPT"
  fi
  ufw allow "${WG_PORT}/udp" >/dev/null || true
  ufw allow 22/tcp >/dev/null || true
  ufw reload >/dev/null || true
  ok "UFW 已放行 ${WG_PORT}/udp 和 22/tcp"
else
  ok "UFW 未启用, 跳过"
fi

# -------------------------------------------------------------------
info "7/7  重启 wg-quick@${WG_IF}"
# -------------------------------------------------------------------
systemctl enable wg-quick@${WG_IF} >/dev/null 2>&1 || true
systemctl restart wg-quick@${WG_IF}
sleep 1
if systemctl is-active --quiet wg-quick@${WG_IF}; then
  ok "wg-quick@${WG_IF} 已启动"
else
  die "wg-quick@${WG_IF} 启动失败, 查看: journalctl -u wg-quick@${WG_IF} -n 50"
fi

echo
info "当前 WireGuard 状态:"
wg show "$WG_IF" | sed 's/^/  /'
echo
info "修复完成 ✓"
echo "  现在去客户端 (mac-claude-proxy) 先停用再启用隧道, 然后测试:"
echo "    curl https://api.ipify.org      # 应该返回 164.90.150.35"
echo "    curl https://www.google.com     # 应该能连上"
echo
echo "  如果还不行, 在服务器上运行: sudo bash diagnose-wireguard.sh"
