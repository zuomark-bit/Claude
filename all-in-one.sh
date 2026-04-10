#!/usr/bin/env bash
# all-in-one: audit + fix WireGuard + install Xray(VLESS-Reality x3) + print client URLs
# 用法: 在 164.90.150.35 上以 root 运行
#   sudo bash all-in-one.sh
#
# 幂等: 可以重复运行. 会备份已有的 xray 配置.
# 环境变量可覆盖默认值:
#   MAC_PUBKEY=... MAC_WG_IP=10.0.0.2 REALITY_DEST=www.microsoft.com sudo -E bash all-in-one.sh

set -u -o pipefail

RED=$'\033[31m'; GRN=$'\033[32m'; YLW=$'\033[33m'; BLU=$'\033[34m'; BLD=$'\033[1m'; RST=$'\033[0m'
step() { printf "\n%s%s>> %s%s\n" "$BLU" "$BLD" "$*" "$RST"; }
ok()   { printf "  %s[OK]%s %s\n" "$GRN" "$RST" "$*"; }
warn() { printf "  %s[!]%s  %s\n" "$YLW" "$RST" "$*"; }
err()  { printf "  %s[FAIL]%s %s\n" "$RED" "$RST" "$*"; }

[[ $EUID -eq 0 ]] || { echo "请以 root 运行: sudo bash $0"; exit 1; }

# 从上次 Mac 客户端截图读到的信息 — 如果你重新生成过密钥, 用环境变量覆盖
MAC_PUBKEY="${MAC_PUBKEY:-DTcSdde+gB2MKmvcG8szSJksWInYBppQRlC4YJCqKR8=}"
MAC_WG_IP="${MAC_WG_IP:-10.0.0.2}"
REALITY_DEST="${REALITY_DEST:-www.microsoft.com}"
SERVER_PUB_IP="${SERVER_PUB_IP:-$(curl -s --max-time 3 https://api.ipify.org || echo 164.90.150.35)}"

################################################################################
step "1/5  审计当前状态 (WireGuard / 监听端口 / 代理进程)"
################################################################################
echo "-- wg show --"
wg show 2>&1 | sed 's/^/    /' || true
echo
echo "-- 对外监听的 TCP/UDP 端口 --"
ss -lntup 2>&1 | awk 'NR==1 || ($5 !~ /127\.0\.0\.1|::1/)' | sed 's/^/    /'
echo
echo "-- 代理类进程 --"
ps -ef | grep -iE 'xray|v2ray|trojan|hysteria|sing-box|shadowsocks|naive' | grep -v grep | sed 's/^/    /' || echo "    (none)"

################################################################################
step "2/5  修复 WireGuard: ip_forward / NAT / mac peer 注册"
################################################################################
sysctl -w net.ipv4.ip_forward=1 >/dev/null
echo 'net.ipv4.ip_forward = 1' > /etc/sysctl.d/99-wireguard.conf
ok "net.ipv4.ip_forward = 1 已持久化"

WAN_IF=$(ip route show default | awk '/default/ {print $5; exit}')
[[ -n "$WAN_IF" ]] || { err "找不到默认出口网卡"; exit 1; }
ok "WAN 网卡: $WAN_IF"

# 幂等: 仅在缺失时添加 MASQUERADE (兼容两种写法)
if iptables -t nat -C POSTROUTING -o "$WAN_IF" -s 10.0.0.0/24 -j MASQUERADE 2>/dev/null \
|| iptables -t nat -C POSTROUTING -o "$WAN_IF" -j MASQUERADE 2>/dev/null; then
  ok "MASQUERADE 规则已存在"
else
  iptables -t nat -A POSTROUTING -o "$WAN_IF" -s 10.0.0.0/24 -j MASQUERADE
  ok "已添加 MASQUERADE (source 10.0.0.0/24)"
fi

iptables -C FORWARD -i wg0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -i wg0 -j ACCEPT
iptables -C FORWARD -o wg0 -j ACCEPT 2>/dev/null || iptables -A FORWARD -o wg0 -j ACCEPT
ok "FORWARD 规则就位"

WG_CONF=/etc/wireguard/wg0.conf
LISTEN_PORT=""
if [[ -f $WG_CONF ]]; then
  LISTEN_PORT=$(awk -F'=' 'tolower($1) ~ /^[[:space:]]*listenport/ {gsub(/[[:space:]]/,"",$2); print $2; exit}' $WG_CONF)
  ok "服务器 wg0 ListenPort = ${LISTEN_PORT:-<未设置>}"

  if grep -qF "$MAC_PUBKEY" "$WG_CONF"; then
    ok "Mac 客户端公钥已注册 ($MAC_PUBKEY)"
  else
    warn "Mac 客户端公钥未注册 — 现在追加"
    cp -a "$WG_CONF" "${WG_CONF}.bak.$(date +%s)"

    # 检查 IP 冲突
    if grep -qE "AllowedIPs.*${MAC_WG_IP}/32" "$WG_CONF"; then
      err "$MAC_WG_IP 已被其他 peer 占用, 手动编辑 $WG_CONF 解决后再试"
    else
      cat >> "$WG_CONF" <<EOF

[Peer]
# mac-claude-proxy (added by all-in-one.sh)
PublicKey  = $MAC_PUBKEY
AllowedIPs = ${MAC_WG_IP}/32
EOF
      chmod 600 "$WG_CONF"
      # 热加载, 不掉其他 peer
      if wg syncconf wg0 <(wg-quick strip wg0) 2>/dev/null; then
        ok "wg syncconf 完成, 新 peer 已加载"
      else
        warn "wg syncconf 失败, 尝试重启服务"
        systemctl restart wg-quick@wg0 && ok "wg-quick@wg0 已重启"
      fi
    fi
  fi
else
  err "$WG_CONF 不存在, 跳过 WireGuard 修复"
fi

# 持久化 iptables
if ! dpkg -s iptables-persistent >/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq || true
  echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections
  echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables-persistent >/dev/null 2>&1 || true
fi
mkdir -p /etc/iptables
iptables-save > /etc/iptables/rules.v4
ok "iptables 规则已持久化"

################################################################################
step "3/5  安装 Xray (官方安装脚本)"
################################################################################
if command -v xray >/dev/null 2>&1; then
  ok "xray 已安装: $(xray version 2>/dev/null | head -1)"
else
  if bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install >/tmp/xray-install.log 2>&1; then
    ok "xray 安装成功"
  else
    err "xray 安装失败, 日志: /tmp/xray-install.log"
    tail -20 /tmp/xray-install.log
    exit 1
  fi
fi

################################################################################
step "4/5  生成 VLESS-Reality 配置 (3 个端口)"
################################################################################
# 从候选列表中挑 3 个空闲 TCP 端口
CANDIDATES=(443 8443 2053 2083 2087 2096 8880 20443)
FREE_PORTS=()
for p in "${CANDIDATES[@]}"; do
  if ! ss -lntH "sport = :$p" 2>/dev/null | grep -q .; then
    FREE_PORTS+=("$p")
    [[ ${#FREE_PORTS[@]} -eq 3 ]] && break
  fi
done
if [[ ${#FREE_PORTS[@]} -lt 3 ]]; then
  err "在候选端口中只找到 ${#FREE_PORTS[*]:-0} 个空闲: ${FREE_PORTS[*]:-无}"
  err "候选: ${CANDIDATES[*]}"
  exit 1
fi
ok "选定端口: ${FREE_PORTS[*]}"

# 备份已有 xray 配置
XRAY_CFG=/usr/local/etc/xray/config.json
if [[ -f $XRAY_CFG ]]; then
  cp -a "$XRAY_CFG" "${XRAY_CFG}.bak.$(date +%s)"
  ok "已备份原 xray 配置"
fi
mkdir -p /usr/local/etc/xray

# 生成密钥/UUID/shortId
KEYPAIR=$(xray x25519)
PRIV=$(echo "$KEYPAIR" | awk '/Private/ {print $NF}')
PUB=$(echo "$KEYPAIR"  | awk '/Public/  {print $NF}')
UUID1=$(xray uuid); UUID2=$(xray uuid); UUID3=$(xray uuid)
SID=$(openssl rand -hex 8)

cat > "$XRAY_CFG" <<EOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [
    {
      "tag": "reality-1",
      "listen": "0.0.0.0",
      "port": ${FREE_PORTS[0]},
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "$UUID1", "flow": "xtls-rprx-vision"}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_DEST}:443",
          "xver": 0,
          "serverNames": ["${REALITY_DEST}"],
          "privateKey": "$PRIV",
          "shortIds": ["$SID"]
        }
      },
      "sniffing": {"enabled": true, "destOverride": ["http", "tls", "quic"]}
    },
    {
      "tag": "reality-2",
      "listen": "0.0.0.0",
      "port": ${FREE_PORTS[1]},
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "$UUID2", "flow": "xtls-rprx-vision"}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_DEST}:443",
          "xver": 0,
          "serverNames": ["${REALITY_DEST}"],
          "privateKey": "$PRIV",
          "shortIds": ["$SID"]
        }
      },
      "sniffing": {"enabled": true, "destOverride": ["http", "tls", "quic"]}
    },
    {
      "tag": "reality-3",
      "listen": "0.0.0.0",
      "port": ${FREE_PORTS[2]},
      "protocol": "vless",
      "settings": {
        "clients": [{"id": "$UUID3", "flow": "xtls-rprx-vision"}],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_DEST}:443",
          "xver": 0,
          "serverNames": ["${REALITY_DEST}"],
          "privateKey": "$PRIV",
          "shortIds": ["$SID"]
        }
      },
      "sniffing": {"enabled": true, "destOverride": ["http", "tls", "quic"]}
    }
  ],
  "outbounds": [
    {"tag": "direct",  "protocol": "freedom"},
    {"tag": "blocked", "protocol": "blackhole"}
  ]
}
EOF
ok "已写入 $XRAY_CFG"

systemctl enable xray >/dev/null 2>&1 || true
systemctl restart xray
sleep 1
if systemctl is-active --quiet xray; then
  ok "xray 服务运行中"
else
  err "xray 启动失败, 最近日志:"
  journalctl -u xray -n 30 --no-pager
  exit 1
fi

# 放行端口
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  for p in "${FREE_PORTS[@]}"; do ufw allow ${p}/tcp >/dev/null || true; done
  ok "UFW 已放行 ${FREE_PORTS[*]}/tcp"
fi
iptables-save > /etc/iptables/rules.v4

################################################################################
step "5/5  生成客户端订阅 URL"
################################################################################
OUTPUT=/root/reality-clients.txt
: > "$OUTPUT"

echo
printf "%sVLESS Reality 3 个节点 (所有平台共用同一批 URL)%s\n\n" "$BLD" "$RST"
for i in 0 1 2; do
  case $i in
    0) UUID=$UUID1 ;;
    1) UUID=$UUID2 ;;
    2) UUID=$UUID3 ;;
  esac
  NAME="DO-Reality-$((i+1))"
  URL="vless://${UUID}@${SERVER_PUB_IP}:${FREE_PORTS[$i]}?encryption=none&security=reality&sni=${REALITY_DEST}&fp=chrome&pbk=${PUB}&sid=${SID}&type=tcp&flow=xtls-rprx-vision#${NAME}"
  printf "%s[节点 %d] 端口 %s%s\n" "$BLD" $((i+1)) "${FREE_PORTS[$i]}" "$RST"
  echo "$URL"
  echo
  {
    printf "[节点 %d] 端口 %s\n" $((i+1)) "${FREE_PORTS[$i]}"
    echo "$URL"
    echo
  } >> "$OUTPUT"
done

cat <<EOT
${BLD}手动参数 (如果客户端需要逐项填写):${RST}
  地址      : ${SERVER_PUB_IP}
  端口      : ${FREE_PORTS[0]} / ${FREE_PORTS[1]} / ${FREE_PORTS[2]}
  UUID      : ${UUID1} / ${UUID2} / ${UUID3}
  流控 flow : xtls-rprx-vision
  传输 type : tcp
  加密方式  : none
  安全 sec  : reality
  SNI       : ${REALITY_DEST}
  指纹 fp   : chrome
  公钥 pbk  : ${PUB}
  短 ID sid : ${SID}

${BLD}各平台导入方式:${RST}
  iPhone / iPad / Mac (Shadowrocket)
    点 + → "类型" 选 "从剪贴板导入", 粘贴 URL
    同一条 URL 可以导入 3 次分别作为 3 个节点
  Mac / iOS (Quantumult X, Stash)
    相同方法, 从剪贴板导入
  Windows (v2rayN)
    服务器 → 从剪贴板导入批量 URL (会一次性导入 3 个)
  Windows / Mac / Linux (Clash Verge)
    新建配置 → 粘贴 URL
  Android (v2rayNG)
    + → 从剪贴板导入

${BLD}所有 URL 已保存到:${RST} $OUTPUT

${BLD}WireGuard 修复状态:${RST}
  - 服务器 ListenPort = ${LISTEN_PORT:-?}
  - Mac 客户端 (${MAC_WG_IP}) 的公钥已注册为 peer
  - 注意: 客户端 Peer 的端点 "对端" 必须是 ${SERVER_PUB_IP}:${LISTEN_PORT:-?}
  - 修复后, 去 WireGuard App 把 mac-claude-proxy 停用再启用一次让它重新握手

${BLD}如果 Mac 的 WG 公钥不是 ${MAC_PUBKEY}${RST}
  用你真实的公钥重跑:
    MAC_PUBKEY='你的公钥=' sudo -E bash $0
EOT
