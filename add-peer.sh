#!/usr/bin/env bash
# 添加一个新的 WireGuard peer (客户端) 到服务器
# 用法:
#   curl -fsSL <raw-url> | sudo bash -s -- <公钥> <内网IP> [名称]
# 例子:
#   curl -fsSL https://raw.githubusercontent.com/zuomark-bit/claude/claude/fix-wireguard-network-MXmTz/add-peer.sh \
#     | sudo bash -s -- 'DTcSdde+gB2MKmvcG8szSJksWInYBppQRlC4YJCqKR8=' 10.0.0.2 mac-claude-proxy
#
# 已在用的内网 IP:
#   10.0.0.1   服务器自己
#   10.0.0.10  既有 peer
#   10.0.0.11  既有 peer
#   10.0.0.12  既有 peer
#   10.0.0.13  既有 peer
# 可用推荐: 10.0.0.2 ~ 10.0.0.9, 或 10.0.0.14+

set -u -o pipefail

RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; RST=$'\033[0m'
ok()   { printf "  %s[OK]%s %s\n" "$GRN" "$RST" "$*"; }
warn() { printf "  %s[!]%s  %s\n" "$YLW" "$RST" "$*"; }
err()  { printf "  %s[FAIL]%s %s\n" "$RED" "$RST" "$*"; }

[[ $EUID -eq 0 ]] || { echo "请以 root 运行"; exit 1; }

PUBKEY="${1:-}"
WG_IP="${2:-}"
NAME="${3:-client-$(date +%s)}"

if [[ -z "$PUBKEY" || -z "$WG_IP" ]]; then
  cat >&2 <<EOF
用法: sudo bash $0 <公钥> <内网IP> [名称]

公钥示例: DTcSdde+gB2MKmvcG8szSJksWInYBppQRlC4YJCqKR8=
内网IP示例: 10.0.0.3

当前 peer 列表:
EOF
  wg show wg0 2>/dev/null | grep -E 'peer|allowed' >&2 || true
  exit 2
fi

# 基本校验
if [[ ! "$PUBKEY" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
  err "公钥格式看起来不对 (WireGuard base64 应该是 44 字符, 以 = 结尾)"
  err "实际输入: $PUBKEY"
  exit 1
fi
if [[ ! "$WG_IP" =~ ^10\.0\.0\.[0-9]+$ ]]; then
  err "内网 IP 必须在 10.0.0.0/24 里, 例如 10.0.0.3"
  exit 1
fi

WG_CONF=/etc/wireguard/wg0.conf
[[ -f "$WG_CONF" ]] || { err "$WG_CONF 不存在"; exit 1; }

# 幂等: 公钥已存在直接跳过
if grep -qF "$PUBKEY" "$WG_CONF"; then
  ok "公钥已在 wg0.conf 中, 无需重复添加"
  echo "--- 相关配置段 ---"
  awk -v k="$PUBKEY" '/^\[Peer\]/{blk=""; inp=1} inp{blk=blk $0 ORS} index($0,k){found=1} /^$/ && inp{if(found){printf "%s", blk; found=0}; inp=0; blk=""}' "$WG_CONF"
  exit 0
fi

# IP 冲突检查
if grep -qE "AllowedIPs\s*=\s*${WG_IP//./\\.}/32" "$WG_CONF"; then
  err "${WG_IP} 已被其他 peer 占用, 换一个 IP 再试"
  echo "当前已用 AllowedIPs:"
  grep -E 'AllowedIPs' "$WG_CONF" | sed 's/^/    /'
  exit 1
fi

cp -a "$WG_CONF" "${WG_CONF}.bak.$(date +%s)"
cat >> "$WG_CONF" <<EOF

[Peer]
# $NAME (added $(date -u +%Y-%m-%dT%H:%M:%SZ))
PublicKey  = $PUBKEY
AllowedIPs = ${WG_IP}/32
EOF
chmod 600 "$WG_CONF"
ok "已追加 [Peer] 段 ($NAME -> ${WG_IP}/32)"

# 热加载, 不掉其他 peer 的会话
if wg syncconf wg0 <(wg-quick strip wg0) 2>/dev/null; then
  ok "wg syncconf 完成, 新 peer 立即生效"
else
  warn "wg syncconf 失败, 回退到 systemctl restart wg-quick@wg0"
  systemctl restart wg-quick@wg0
fi

# 顺便确保 iptables 持久化 (避免某些环境下规则重启丢失)
iptables-save > /etc/iptables/rules.v4 2>/dev/null || true

# 读出 ListenPort 提醒客户端端点
LISTEN_PORT=$(awk -F'=' 'tolower($1) ~ /^[[:space:]]*listenport/ {gsub(/[[:space:]]/,"",$2); print $2; exit}' "$WG_CONF")
SERVER_PUB_IP=$(curl -s --max-time 3 https://api.ipify.org 2>/dev/null || echo 164.90.150.35)

echo
echo "========================================"
echo "客户端要填写的 Peer 参数:"
echo "  PublicKey (服务器公钥) = $(cat /etc/wireguard/server_public.key 2>/dev/null || wg show wg0 public-key)"
echo "  Endpoint (对端)        = ${SERVER_PUB_IP}:${LISTEN_PORT:-?}"
echo "  AllowedIPs (路由IP段)  = 0.0.0.0/0, ::/0"
echo "  客户端本机IP (Address) = ${WG_IP}/24"
echo "========================================"
echo
wg show wg0 | tail -5
