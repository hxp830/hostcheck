#!/bin/bash
# ============================================================
# MQTT Health Check 一键安装脚本
# 使用方法: curl -fsSL <URL> | sudo bash
# ============================================================

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 日志函数
info()    { echo -e "${BLUE}[INFO]${NC}  $1"; }
success() { echo -e "${GREEN}[OK]${NC}    $1"; }
warning() { echo -e "${YELLOW}[WARN]${NC}  $1"; }
error()   { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

echo ""
echo "============================================================"
echo "       MQTT Health Check 自动安装程序"
echo "============================================================"
echo ""

# ── 1. 权限检查 ──────────────────────────────────────────────
if [ "$EUID" -ne 0 ]; then
    error "请使用 root 权限运行此脚本: sudo bash $0"
fi

# ── 2. 依赖检查 ──────────────────────────────────────────────
info "检查依赖..."
for cmd in docker systemctl; do
    if ! command -v "$cmd" &>/dev/null; then
        error "未找到命令: $cmd，请先安装后再运行此脚本"
    fi
done
success "依赖检查通过"

# ── 3. 写入 /root/mqtt-healthcheck.sh ───────────────────────
info "创建健康检查脚本 /root/mqtt-healthcheck.sh ..."

cat > /root/mqtt-healthcheck.sh << 'HEALTHCHECK_EOF'
#!/bin/bash
# ============================================================
# MQTT 健康检查与自动修复脚本
# ============================================================

CONTAINER_NAME="mosquitto-mqtt"
MQTT_DATA="/root/mqtt-server/mosquitto/data"
LOG_FILE="/var/log/mqtt-healthcheck.log"
MAX_RETRIES=3
RETRY_COUNT=0

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# 检查容器是否在运行
check_container_running() {
    docker ps \
        --filter "name=$CONTAINER_NAME" \
        --filter "status=running" \
        --format "{{.Names}}" \
        | grep -q "$CONTAINER_NAME"
    return $?
}

# 检查 MQTT 服务是否响应（测试端口连通性）
check_mqtt_service() {
    timeout 5 bash -c "cat < /dev/null > /dev/tcp/localhost/1883" 2>/dev/null
    return $?
}

# 修复函数
fix_mqtt() {
    log "开始修复 MQTT 服务..."

    log "停止 MQTT 容器..."
    docker stop "$CONTAINER_NAME" 2>/dev/null || true

    # 备份并删除损坏的数据库
    if [ -f "${MQTT_DATA}/mosquitto.db" ]; then
        BACKUP_FILE="${MQTT_DATA}/mosquitto.db.backup.$(date +%Y%m%d_%H%M%S)"
        log "备份 MQTT 数据库 -> $BACKUP_FILE"
        cp "${MQTT_DATA}/mosquitto.db" "$BACKUP_FILE"

        log "删除旧数据库..."
        rm -f "${MQTT_DATA}/mosquitto.db"
    else
        log "未发现数据库文件，跳过备份步骤"
    fi

    # 修复权限
    log "修复目录权限..."
    chmod -R 777 "${MQTT_DATA}" 2>/dev/null || true
    chmod -R 777 /root/mqtt-server/mosquitto/log 2>/dev/null || true

    # 重启容器
    log "重启 MQTT 容器..."
    docker restart "$CONTAINER_NAME"

    sleep 5
    log "修复流程完成"
}

# ── 主逻辑 ──────────────────────────────────────────────────
log "===== 开始 MQTT 健康检查 ====="

while [ $RETRY_COUNT -lt $MAX_RETRIES ]; do

    # 检查容器是否运行，否则尝试启动
    if ! check_container_running; then
        log "容器未运行，尝试启动..."
        docker start "$CONTAINER_NAME" 2>/dev/null || true
        sleep 5
    fi

    # 检查服务端口
    if check_mqtt_service; then
        log "✓ MQTT 服务正常运行"
        exit 0
    else
        RETRY_COUNT=$((RETRY_COUNT + 1))
        log "✗ MQTT 服务无响应 (尝试 ${RETRY_COUNT}/${MAX_RETRIES})"

        if [ $RETRY_COUNT -lt $MAX_RETRIES ]; then
            log "等待 10 秒后重试..."
            sleep 10
        fi
    fi
done

# 多次失败后执行修复
log "多次检查失败，执行自动修复程序..."
fix_mqtt

sleep 10

if check_mqtt_service; then
    log "✓ 修复成功，MQTT 服务已恢复"
    exit 0
else
    log "✗ 修复失败，请手动检查容器状态"
    exit 1
fi
HEALTHCHECK_EOF

chmod +x /root/mqtt-healthcheck.sh
success "健康检查脚本已创建: /root/mqtt-healthcheck.sh"

# ── 4. 写入 systemd 服务文件 ─────────────────────────────────
info "创建 systemd 服务文件 /etc/systemd/system/mqtt-healthcheck.service ..."

cat > /etc/systemd/system/mqtt-healthcheck.service << 'SERVICE_EOF'
[Unit]
Description=MQTT Health Check and Auto Fix
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
ExecStart=/bin/bash /root/mqtt-healthcheck.sh
RemainAfterExit=yes
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
SERVICE_EOF

success "systemd 服务文件已创建"

# ── 5. 写入 systemd 定时器（每 5 分钟自动检查）──────────────
info "创建 systemd 定时器 /etc/systemd/system/mqtt-healthcheck.timer ..."

cat > /etc/systemd/system/mqtt-healthcheck.timer << 'TIMER_EOF'
[Unit]
Description=Run MQTT Health Check every 5 minutes
Requires=mqtt-healthcheck.service

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
Unit=mqtt-healthcheck.service

[Install]
WantedBy=timers.target
TIMER_EOF

success "定时器文件已创建（每 5 分钟自动巡检）"

# ── 6. 初始化日志文件 ────────────────────────────────────────
info "初始化日志文件 /var/log/mqtt-healthcheck.log ..."
touch /var/log/mqtt-healthcheck.log
chmod 644 /var/log/mqtt-healthcheck.log
success "日志文件就绪"

# ── 7. 启用并启动服务 ────────────────────────────────────────
info "重新加载 systemd 配置..."
systemctl daemon-reload

info "启用并启动服务..."
systemctl enable  mqtt-healthcheck.service
systemctl enable  mqtt-healthcheck.timer
systemctl start   mqtt-healthcheck.timer

# 立即执行一次健康检查
info "立即执行首次健康检查..."
systemctl start mqtt-healthcheck.service || true

# ── 8. 显示安装结果 ──────────────────────────────────────────
echo ""
echo "============================================================"
echo "               安装完成！"
echo "============================================================"
echo ""

success "服务状态:"
systemctl status mqtt-healthcheck.service --no-pager -l 2>/dev/null || true

echo ""
success "定时器状态:"
systemctl status mqtt-healthcheck.timer --no-pager 2>/dev/null || true

echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}  常用管理命令${NC}"
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
echo "  手动执行健康检查:"
echo "    systemctl start mqtt-healthcheck.service"
echo "    # 或直接运行脚本:"
echo "    bash /root/mqtt-healthcheck.sh"
echo ""
echo "  查看实时日志:"
echo "    tail -f /var/log/mqtt-healthcheck.log"
echo "    journalctl -u mqtt-healthcheck.service -f"
echo ""
echo "  查看定时器下次执行时间:"
echo "    systemctl list-timers mqtt-healthcheck.timer"
echo ""
echo "  停止/禁用服务:"
echo "    systemctl stop  mqtt-healthcheck.timer"
echo "    systemctl disable mqtt-healthcheck.timer"
echo ""
echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
