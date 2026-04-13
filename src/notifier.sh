#!/usr/bin/env bash
# =============================================================================
# notifier.sh - 告警通知模块
# =============================================================================

# 加载工具函数
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/utils.sh
source "${SCRIPT_DIR}/utils.sh"

# =============================================================================
# 发送 Webhook 通知
# @param $1 Webhook URL
# @param $2 消息内容 (JSON)
# @全局变量 WEBHOOK_TIMEOUT
# =============================================================================
send_webhook() {
    local webhook_url="$1"
    local payload="$2"
    local timeout="${WEBHOOK_TIMEOUT:-5}"
    
    if [[ -z "$webhook_url" ]]; then
        log_warn "Webhook URL 未配置"
        return 1
    fi
    
    # 使用 curl 发送 POST 请求
    local response
    response=$(curl -s -w "%{http_code}" -X POST \
        -H "Content-Type: application/json" \
        -d "$payload" \
        --connect-timeout "$timeout" \
        -m "$timeout" \
        "$webhook_url" 2>&1)
    
    local http_code="${response: -3}"
    local body="${response:0:${#response}-3}"
    
    if [[ "$http_code" == "200" ]] || [[ "$http_code" == "201" ]] || [[ "$http_code" == "204" ]]; then
        log_success "Webhook 通知发送成功 (HTTP $http_code)"
        return 0
    else
        log_error "Webhook 通知发送失败 (HTTP $http_code): $body"
        return 1
    fi
}

# =============================================================================
# 发送端点故障告警
# @param $1 端点名称
# @param $2 端点类型
# @param $3 端点地址/URL
# @param $4 状态码/错误信息
# @全局变量 WEBHOOK_URL
# =============================================================================
notify_endpoint_down() {
    local name="$1"
    local type="$2"
    local address="$3"
    local status_code="$4"
    
    log_error "端点故障: $name ($type) - $status_code"
    
    # 构建告警消息
    local payload
    payload=$(cat <<EOF
{
    "event": "endpoint_down",
    "name": "$name",
    "type": "$type",
    "address": "$address",
    "status": "DOWN",
    "status_code": "$status_code",
    "message": "端点检测失败",
    "timestamp": "$(get_timestamp)",
    "severity": "high"
}
EOF
)
    
    # 发送 Webhook
    if [[ -n "$WEBHOOK_URL" ]]; then
        send_webhook "$WEBHOOK_URL" "$payload"
    fi
    
    return 0
}

# =============================================================================
# 发送端点恢复通知
# @param $1 端点名称
# @param $2 端点类型
# @param $3 端点地址/URL
# @全局变量 WEBHOOK_URL
# =============================================================================
notify_endpoint_recovered() {
    local name="$1"
    local type="$2"
    local address="$3"
    
    log_success "端点恢复: $name ($type)"
    
    # 构建恢复消息
    local payload
    payload=$(cat <<EOF
{
    "event": "endpoint_recovered",
    "name": "$name",
    "type": "$type",
    "address": "$address",
    "status": "UP",
    "message": "端点已恢复正常",
    "timestamp": "$(get_timestamp)",
    "severity": "info"
}
EOF
)
    
    # 发送 Webhook
    if [[ -n "$WEBHOOK_URL" ]]; then
        send_webhook "$WEBHOOK_URL" "$payload"
    fi
    
    return 0
}

# =============================================================================
# 发送响应时间警告
# @param $1 端点名称
# @param $2 响应时间 (ms)
# @param $3 阈值 (ms)
# @param $4 警告级别 (warning/critical)
# @全局变量 WEBHOOK_URL
# =============================================================================
notify_slow_response() {
    local name="$1"
    local response_time="$2"
    local threshold="$3"
    local level="$4"
    
    local severity="medium"
    if [[ "$level" == "critical" ]]; then
        severity="high"
        log_error "端点响应缓慢: $name - ${response_time}ms (超过 ${level} 阈值: ${threshold}ms)"
    else
        log_warn "端点响应缓慢: $name - ${response_time}ms (超过 ${level} 阈值: ${threshold}ms)"
    fi
    
    # 构建告警消息
    local payload
    payload=$(cat <<EOF
{
    "event": "slow_response",
    "name": "$name",
    "response_time_ms": $response_time,
    "threshold_ms": $threshold,
    "level": "$level",
    "status": "UP",
    "message": "响应时间超过 ${level} 阈值",
    "timestamp": "$(get_timestamp)",
    "severity": "$severity"
}
EOF
)
    
    # 发送 Webhook
    if [[ -n "$WEBHOOK_URL" ]]; then
        send_webhook "$WEBHOOK_URL" "$payload"
    fi
    
    return 0
}

# =============================================================================
# 发送批量检测报告
# @param $1 检测结果摘要 (JSON)
# @全局变量 WEBHOOK_URL
# =============================================================================
send_check_summary() {
    local summary="$1"
    
    if [[ -z "$WEBHOOK_URL" ]]; then
        return 0
    fi
    
    # 构建摘要消息
    local total up down unknown
    total=$(echo "$summary" | grep -oP '"total": \K[0-9]+')
    up=$(echo "$summary" | grep -oP '"up": \K[0-9]+')
    down=$(echo "$summary" | grep -oP '"down": \K[0-9]+')
    unknown=$(echo "$summary" | grep -oP '"unknown": \K[0-9]+')
    
    local status="OK"
    local severity="info"
    if [[ "${down:-0}" -gt 0 ]]; then
        status="ISSUES"
        severity="high"
    fi
    
    local payload
    payload=$(cat <<EOF
{
    "event": "check_summary",
    "status": "$status",
    "summary": {
        "total": ${total:-0},
        "up": ${up:-0},
        "down": ${down:-0},
        "unknown": ${unknown:-0}
    },
    "message": "检测完成: ${up}/${total} 正常, ${down} 异常",
    "timestamp": "$(get_timestamp)",
    "severity": "$severity"
}
EOF
)
    
    send_webhook "$WEBHOOK_URL" "$payload"
}

# =============================================================================
# 发送摘要报告 (格式化 Slack 消息)
# @param $1 检测结果数组 (JSON)
# @全局变量 WEBHOOK_URL
# =============================================================================
send_slack_summary() {
    local results="$1"
    
    if [[ -z "$WEBHOOK_URL" ]]; then
        return 0
    fi
    
    # 计算统计
    local total up down
    total=$(echo "$results" | grep -o '"name"' | wc -l)
    up=$(echo "$results" | grep -o '"status": "UP"' | wc -l)
    down=$(echo "$results" | grep -o '"status": "DOWN"' | wc -l)
    
    local status_emoji="✅"
    local status_text="所有端点正常"
    if [[ "$down" -gt 0 ]]; then
        status_emoji="⚠️"
        status_text="$down 个端点异常"
    fi
    
    # 构建 Slack 格式消息
    local payload
    payload=$(cat <<EOF
{
    "text": "*Uptime Sentinel 检测报告* $status_emoji",
    "attachments": [
        {
            "color": "$( [[ "$down" -gt 0 ]] && echo "danger" || echo "good" )",
            "fields": [
                {
                    "title": "检测时间",
                    "value": "$(get_readable_time)",
                    "short": true
                },
                {
                    "title": "端点状态",
                    "value": "$status_text",
                    "short": true
                }
            ],
            "fields": [
                {
                    "title": "总端点数",
                    "value": "$total",
                    "short": true
                },
                {
                    "title": "正常",
                    "value": "$up",
                    "short": true
                },
                {
                    "title": "异常",
                    "value": "$down",
                    "short": true
                }
            ]
        }
    ]
}
EOF
)
    
    send_webhook "$WEBHOOK_URL" "$payload"
}

# =============================================================================
# 发送邮件通知 (需要 mail 命令)
# @param $1 收件人
# @param $2 主题
# @param $3 内容
# =============================================================================
send_email() {
    local recipient="$1"
    local subject="$2"
    local body="$3"
    
    if ! command_exists mail; then
        log_warn "mail 命令不可用,跳过邮件通知"
        return 1
    fi
    
    echo "$body" | mail -s "$subject" "$recipient"
    
    if [[ $? -eq 0 ]]; then
        log_success "邮件已发送至: $recipient"
        return 0
    else
        log_error "邮件发送失败"
        return 1
    fi
}

# =============================================================================
# 发送桌面通知 (macOS/ Linux)
# @param $1 通知标题
# @param $2 通知内容
# =============================================================================
send_desktop_notification() {
    local title="$1"
    local message="$2"
    
    if command_exists notify-send; then
        # Linux (libnotify)
        notify-send "$title" "$message" 2>/dev/null
    elif command_exists osascript; then
        # macOS
        osascript -e "display notification \"$message\" with title \"$title\"" 2>/dev/null
    else
        log_debug "桌面通知不可用"
    fi
}

# =============================================================================
# 记录告警状态 (防止重复告警)
# @param $1 端点名称
# @param $2 状态
# @返回 上次状态
# =============================================================================
get_alert_state() {
    local name="$1"
    local state_dir="${STATE_DIR:-./state}"
    local state_file="${state_dir}/alerts/${name}.state"
    
    if [[ -f "$state_file" ]]; then
        cat "$state_file"
    else
        echo "UNKNOWN"
    fi
}

save_alert_state() {
    local name="$1"
    local state="$2"
    local state_dir="${STATE_DIR:-./state}"
    
    mkdir -p "${state_dir}/alerts"
    echo "$state" > "${state_dir}/alerts/${name}.state"
}

# =============================================================================
# 检查是否需要发送告警 (状态变化时告警)
# @param $1 端点名称
# @param $2 当前状态
# @返回 0 表示需要告警, 1 表示不需要
# =============================================================================
should_alert() {
    local name="$1"
    local current_status="$2"
    local previous_status
    previous_status=$(get_alert_state "$name")
    
    # 状态变化时发送告警
    if [[ "$current_status" != "$previous_status" ]]; then
        save_alert_state "$name" "$current_status"
        return 0
    fi
    
    return 1
}

# 如果直接运行此脚本,则执行测试
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "=========================================="
    echo "  uptime-sentinel 通知模块测试"
    echo "=========================================="
    echo ""
    
    echo "测试 Webhook 通知..."
    WEBHOOK_URL="https://httpbin.org/post"
    
    # 测试端点故障通知
    notify_endpoint_down "Test Endpoint" "http" "https://test.example.com" "Connection timeout"
    
    # 测试端点恢复通知
    notify_endpoint_recovered "Test Endpoint" "http" "https://test.example.com"
    
    # 测试响应缓慢通知
    notify_slow_response "Test Endpoint" 2500 1000 "warning"
    notify_slow_response "Test Endpoint" 5000 3000 "critical"
    
    echo ""
    echo "测试完成"
fi
