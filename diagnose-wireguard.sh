#!/usr/bin/env bash
# WireGuard 服务器端诊断脚本
# 用法: 在服务器 (164.90.150.35) 上以 root 运行
#   sudo bash diagnose-wireguard.sh
#
# 客户端症状: mac-claude-proxy 显示 active, 已发送 7.95 KiB, 但无法访问外网
# 目标: 找出服务器哪一环节阻断了流量回程

set -u

RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; BLU=$'\033[34m'; RST=$'\033[0m'
ok()   { printf "  %s[OK]%s   %s\n" "$GRN" "$RST" "$*"; }
bad()  { printf "  %s[FAIL]%s %s\n" "$RED" "$RST" "$*"; }
warn() { printf "  %s[WARN]%s %s\n" "$YLW" "$RST" "$*"; }
hdr()  { printf "\n%s==> %s%s\n" "$BLU" "$*" "$RST"; }

if [[ $EUID -ne 0 ]]; then
  echo "请用 root 运行: sudo bash $0"
  exit 1
fi

hdr "1. WireGuard 是否已安装并运行"
if command -v wg >/dev/null; then
  ok "wg 已安装: $(wg --version 2>&1 | head -1)"
else
  bad "wg 未安装, 运行: apt install -y wireguard wireguard-tools"
fi

if systemctl is-active --quiet wg-quick@wg0; then
  ok "wg-quick@wg0 正在运行"
else
  bad "wg-quick@wg0 未运行, 运行: systemctl enable --now wg-quick@wg0"
fi

hdr "2. WireGuard 接口状态"
if ip link show wg0 >/dev/null 2>&1; then
  ok "wg0 接口存在"
  ip -brief addr show wg0 | sed 's/^/    /'
  echo
  wg show wg0 | sed 's/^/    /'
else
  bad "wg0 接口不存在, 检查 /etc/wireguard/wg0.conf 和服务状态"
fi

hdr "3. IP 转发 (这是最常见的故障点)"
IPF=$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo 0)
if [[ "$IPF" == "1" ]]; then
  ok "net.ipv4.ip_forward = 1 (运行时)"
else
  bad "net.ipv4.ip_forward = $IPF  <-- 必须是 1, 否则服务器不转发包"
fi

if grep -qE '^\s*net\.ipv4\.ip_forward\s*=\s*1' /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null; then
  ok "ip_forward 已在 sysctl 配置文件中持久化"
else
  warn "ip_forward 未在 /etc/sysctl.conf 或 /etc/sysctl.d/ 中持久化, 重启后会丢失"
fi

hdr "4. 出口网卡 (WAN interface)"
WAN=$(ip route show default | awk '/default/ {print $5; exit}')
if [[ -n "$WAN" ]]; then
  ok "出口网卡: $WAN"
else
  bad "找不到默认路由的网卡"
fi

hdr "5. iptables NAT (MASQUERADE) 规则"
if iptables -t nat -C POSTROUTING -o "$WAN" -j MASQUERADE 2>/dev/null \
   || iptables -t nat -S POSTROUTING 2>/dev/null | grep -qE "MASQUERADE.*-o $WAN"; then
  ok "POSTROUTING MASQUERADE 规则存在 (出口: $WAN)"
else
  bad "缺少 MASQUERADE 规则 <-- 这会导致 VPN 包出了也回不来"
  echo "    当前 nat 表:"
  iptables -t nat -S POSTROUTING | sed 's/^/      /'
fi

hdr "6. iptables FORWARD 链"
FORWARD_POLICY=$(iptables -S FORWARD | awk '/^-P FORWARD/ {print $3}')
if [[ "$FORWARD_POLICY" == "ACCEPT" ]]; then
  ok "FORWARD 默认策略: ACCEPT"
else
  warn "FORWARD 默认策略: $FORWARD_POLICY  <-- 需要显式的 FORWARD 规则"
  if iptables -S FORWARD | grep -qE "wg0.*ACCEPT"; then
    ok "找到 wg0 相关的 FORWARD ACCEPT 规则"
  else
    bad "没有针对 wg0 的 FORWARD ACCEPT 规则"
  fi
fi

hdr "7. UFW 状态 (如果启用)"
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
  warn "UFW 已启用"
  ufw status | sed 's/^/    /'
  if grep -qE '^\s*DEFAULT_FORWARD_POLICY\s*=\s*"ACCEPT"' /etc/default/ufw; then
    ok "/etc/default/ufw: DEFAULT_FORWARD_POLICY=ACCEPT"
  else
    bad "/etc/default/ufw: DEFAULT_FORWARD_POLICY 不是 ACCEPT  <-- UFW 会阻断转发"
  fi
  if ufw status | grep -qE '51280/udp.*ALLOW'; then
    ok "UFW 允许 51280/udp"
  else
    bad "UFW 未放行 51280/udp"
  fi
else
  ok "UFW 未启用 (或未安装)"
fi

hdr "8. WireGuard 监听端口"
if ss -lun | grep -q ':51280'; then
  ok "udp/51280 正在监听"
else
  bad "udp/51280 未监听, 检查 wg0.conf 的 ListenPort"
fi

hdr "9. 配置文件检查 /etc/wireguard/wg0.conf"
if [[ -f /etc/wireguard/wg0.conf ]]; then
  ok "wg0.conf 存在"
  echo "    摘要 (已隐藏私钥):"
  sed -E 's/(PrivateKey\s*=\s*).*/\1<hidden>/' /etc/wireguard/wg0.conf | sed 's/^/      /'
else
  bad "/etc/wireguard/wg0.conf 不存在"
fi

hdr "10. 连通性测试"
if ping -c 2 -W 2 1.1.1.1 >/dev/null 2>&1; then
  ok "服务器本身可达 1.1.1.1"
else
  bad "服务器本身都 ping 不通 1.1.1.1, 先修服务器网络"
fi

echo
printf "%s诊断完成.%s 如果上面有 [FAIL], 直接运行修复脚本:\n" "$BLU" "$RST"
printf "  sudo bash fix-wireguard-server.sh\n"
