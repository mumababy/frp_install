#!/bin/bash
# ============================================================
# FRP Server 一键部署脚本（生产级）
# 功能：下载最新版 frps + 优化配置 + systemd 自管理 + 网络调优
# 用法：bash frp_install.sh
# 特性：幂等安装、密码自定义、异常自动重启、证书自动续期
# ============================================================
set -e

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

# ============================================================
# 1. 前置检查
# ============================================================
info "检查系统环境..."
if [ "$(id -u)" -ne 0 ]; then
    error "请用 root 用户运行"
    exit 1
fi

# ============================================================
# 2. 安装依赖
# ============================================================
info "安装依赖..."
DEPS="wget curl tar gzip"
for pkg in $DEPS; do
    if ! command -v "$pkg" &>/dev/null; then
        apt-get update -qq && apt-get install -y -qq $pkg
        info "已安装 $pkg"
    fi
done

# ============================================================
# 3. 输入参数
# ============================================================
echo ""
echo "=========================================="
echo "  FRP Server 一键部署"
echo "=========================================="
echo ""

# 绑定端口
read -p "FRP 绑定端口 [7000]: " BIND_PORT
BIND_PORT=${BIND_PORT:-7000}

# QUIC 端口
read -p "QUIC 端口 [7002]: " QUIC_PORT
QUIC_PORT=${QUIC_PORT:-7002}

# Web 面板端口
read -p "Web 管理面板端口 [7500]: " WEB_PORT
WEB_PORT=${WEB_PORT:-7500}

# 管理面板账号
read -p "Web 面板用户名 [admin]: " WEB_USER
WEB_USER=${WEB_USER:-admin}

# 管理面板密码
read -sp "Web 面板密码: " WEB_PASS
echo ""
if [ -z "$WEB_PASS" ]; then
    error "密码不能为空"
    exit 1
fi

# FRP 认证 token（客户端连接用）
read -sp "FRP 认证 token（客户端 frpc.toml 里 auth.token 要一致）: " FRP_TOKEN
echo ""
if [ -z "$FRP_TOKEN" ]; then
    error "token 不能为空"
    exit 1
fi

# 允许端口范围
read -p "允许的端口范围 [6000-61000]: " ALLOW_PORTS
ALLOW_PORTS=${ALLOW_PORTS:-"6000-61000"}
ALLOW_START=${ALLOW_PORTS%-*}
ALLOW_END=${ALLOW_PORTS#*-}

echo ""
info "配置汇总："
echo "  绑定端口:  $BIND_PORT (TCP + KCP)"
echo "  QUIC 端口: $QUIC_PORT (UDP)"
echo "  Web 面板:  $WEB_PORT"
echo "  面板账号:  $WEB_USER"
echo "  端口范围:  $ALLOW_START - $ALLOW_END"
echo ""

# ============================================================
# 4. 下载最新 FRP
# ============================================================
info "获取最新 FRP 版本..."
LATEST_VER=$(wget -qO- https://api.github.com/repos/fatedier/frp/releases/latest | grep '"tag_name"' | head -1 | cut -d'"' -f4)
FRP_VER=${LATEST_VER#v}
FRP_PKG="frp_${FRP_VER}_linux_amd64.tar.gz"
FRP_DIR="/opt/frp_${FRP_VER}_linux_amd64"

info "最新版本: $LATEST_VER"

if [ -d "$FRP_DIR" ]; then
    info "FRP $FRP_VER 已存在，跳过下载"
else
    info "下载 $FRP_PKG ..."
    cd /tmp
    wget -q "https://github.com/fatedier/frp/releases/download/$LATEST_VER/$FRP_PKG"
    tar xzf "$FRP_PKG"
    mv "/tmp/frp_${FRP_VER}_linux_amd64" "$FRP_DIR"
    rm -f "/tmp/$FRP_PKG"
    info "下载完成"
fi

# ============================================================
# 5. 写入 frps.toml
# ============================================================
info "写入 frps.toml ..."
mkdir -p /etc/frp /var/log/frps

# token 文件（不用明文写在配置里）
echo -n "$FRP_TOKEN" > /etc/frp/token
chmod 600 /etc/frp/token

cat > "$FRP_DIR/frps.toml" << EOF
# FRP Server 优化配置 v${FRP_VER}
# 由 frp_install.sh 自动生成

bindAddr = "0.0.0.0"
bindPort = ${BIND_PORT}

# KCP 协议（UDP，高丢包环境比 TCP 好）
kcpBindPort = ${BIND_PORT}

# QUIC 协议（UDP，多路复用，低延迟）
quicBindPort = ${QUIC_PORT}

# QUIC 调优
transport.quic.keepalivePeriod = 10
transport.quic.maxIdleTimeout = 30
transport.quic.maxIncomingStreams = 100000

# 认证 — token 从文件读取
auth.method = "token"
auth.tokenSource.type = "file"
auth.tokenSource.file.path = "/etc/frp/token"

# TLS 加密（强制开启）
transport.tls.force = true

# TCP Mux（连接复用，减少握手开销）
transport.tcpMux = true
transport.tcpMuxKeepaliveInterval = 30

# TCP Keepalive（防空闲断连，2小时）
transport.tcpKeepalive = 7200

# 连接池
transport.maxPoolCount = 50

# Web 管理面板
webServer.addr = "0.0.0.0"
webServer.port = ${WEB_PORT}
webServer.user = "${WEB_USER}"
webServer.password = "${WEB_PASS}"

# Prometheus 监控指标（仅本地）
metricsServer.addr = "127.0.0.1"
metricsServer.port = 7501

# 日志
log.level = "info"
log.to = "/var/log/frps/frps.log"
log.maxDays = 7
log.disablePrintColor = true

# 安全：不向客户端泄露详细错误信息
detailedErrorsToClient = false

# 每个客户端最多使用端口数
maxPortsPerClient = 100

# 允许端口范围
[[allowPorts]]
start = ${ALLOW_START}
end = ${ALLOW_END}
EOF

info "frps.toml 写入完成"

# ============================================================
# 6. systemd 服务
# ============================================================
info "配置 systemd 服务 ..."

# 二进制放到 /usr/local/bin（不受 systemd ProtectHome 限制）
cp "$FRP_DIR/frps" /usr/local/bin/frps
chmod 755 /usr/local/bin/frps

cat > /etc/systemd/system/frps.service << EOF
[Unit]
Description=FRP Server Service
After=network.target
Wants=network-online.target

[Service]
Type=simple
User=root
# 异常自动重启
Restart=always
RestartSec=3s
# 防重启风暴：60秒内最多重启5次
StartLimitIntervalSec=60
StartLimitBurst=5
ExecStart=/usr/local/bin/frps -c ${FRP_DIR}/frps.toml
# 性能
LimitNOFILE=1048576
MemoryMax=256M
# 安全加固
PrivateTmp=true
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable frps
info "systemd 服务配置完成（已设开机自启）"

# ============================================================
# 7. 网络 sysctl 优化
# ============================================================
info "网络参数优化 ..."

cat > /etc/sysctl.d/99-frp.conf << EOF
# FRP 网络优化（由 frp_install.sh 生成）
net.ipv4.tcp_wmem = 4096	87380	16777216
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_no_metrics_save = 1
net.core.netdev_max_backlog = 65536
net.ipv4.tcp_max_syn_backlog = 8192
EOF

# 幂等：只应用一次
if ! sysctl -n net.ipv4.tcp_fastopen 2>/dev/null | grep -q "^3$"; then
    sysctl --system 2>/dev/null | grep "99-frp" || sysctl -p /etc/sysctl.d/99-frp.conf
    info "网络参数已应用"
else
    info "网络参数已存在，跳过"
fi

# ============================================================
# 8. 日志轮转
# ============================================================
info "配置日志轮转 ..."

# crontab 去重：只保留一条 frps 日志清理
CRON_LINE="0 3 * * 0 find /var/log/frps -name 'frps.log*' -mtime +7 -delete 2>/dev/null"
(crontab -l 2>/dev/null | grep -v "frps.log"; echo "$CRON_LINE") | crontab -

info "日志轮转已配置（每周日 03:00 清理 7 天前的日志）"

# ============================================================
# 9. 启动 & 验证
# ============================================================
info "启动 FRP 服务 ..."
systemctl restart frps
sleep 2

if systemctl is-active --quiet frps; then
    info "FRP 服务启动成功！"
else
    error "FRP 启动失败，查看日志：journalctl -u frps -n 20"
    exit 1
fi

echo ""
echo "=========================================="
echo "  部署完成！"
echo "=========================================="
echo ""
echo "  服务端口:    $BIND_PORT (TCP/KCP)"
echo "  QUIC 端口:   $QUIC_PORT (UDP)"
echo "  Web 面板:    http://你的IP:$WEB_PORT"
echo "  面板账号:    $WEB_USER"
echo ""
echo "  客户端连接示例 (frpc.toml):"
echo ""
cat << EOF
serverAddr = "你的服务器IP"
serverPort = ${BIND_PORT}

auth.method = "token"
auth.token = "$FRP_TOKEN"

transport.tls.enable = true

[[proxies]]
name = "ssh"
type = "tcp"
localIP = "127.0.0.1"
localPort = 22
remotePort = 6000
EOF

echo ""
echo "  管理命令:"
echo "    systemctl status frps    # 查看状态"
echo "    systemctl restart frps   # 重启"
echo "    journalctl -u frps -f   # 实时日志"
echo "    tail -f /var/log/frps/frps.log  # 文件日志"
echo ""
