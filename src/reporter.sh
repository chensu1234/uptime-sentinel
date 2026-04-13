#!/usr/bin/env bash
# =============================================================================
# reporter.sh - 报告生成模块
# =============================================================================

# 加载工具函数
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/utils.sh
source "${SCRIPT_DIR}/utils.sh"

# =============================================================================
# 生成 JSON 格式检测报告
# @param $1 检测结果数组 (JSON)
# @全局变量 REPORT_DIR
# @返回 报告文件路径
# =============================================================================
generate_json_report() {
    local results_json="$1"
    local report_dir="${REPORT_DIR:-./report}"
    
    # 确保报告目录存在
    mkdir -p "$report_dir"
    
    # 生成文件名
    local timestamp
    timestamp=$(date '+%Y%m%d_%H%M%S')
    local report_file="${report_dir}/report_${timestamp}.json"
    
    # 计算统计信息
    local total up_count down_count unknown_count
    local total_response_time response_count avg_response_time
    
    total=$(echo "$results_json" | grep -o '"name"' | wc -l)
    up_count=$(echo "$results_json" | grep -o '"status": "UP"' | wc -l)
    down_count=$(echo "$results_json" | grep -o '"status": "DOWN"' | wc -l)
    unknown_count=$(echo "$results_json" | grep -o '"status": "UNKNOWN"' | wc -l)
    
    # 计算平均响应时间
    total_response_time=$(echo "$results_json" | grep -oP '"response_time_ms": \K[0-9.-]+' | awk '{sum+=$1} END {print sum}')
    response_count=$(echo "$results_json" | grep -oP '"response_time_ms": \K[0-9.-]+' | grep -v '^-1$' | wc -l)
    
    if [[ "$response_count" -gt 0 ]]; then
        avg_response_time=$(awk "BEGIN {printf \"%.0f\", $total_response_time / $response_count}")
    else
        avg_response_time=0
    fi
    
    # 构建报告 JSON
    cat <<EOF > "$report_file"
{
    "generated_at": "$(get_timestamp)",
    "report_type": "uptime-check",
    "summary": {
        "total": $total,
        "up": $up_count,
        "down": $down_count,
        "unknown": $unknown_count,
        "uptime_percentage": $(awk "BEGIN {printf \"%.2f\", ($up_count * 100) / ($total > 0 ? $total : 1)}"),
        "avg_response_time_ms": $avg_response_time
    },
    "checks": $results_json
}
EOF
    
    echo "$report_file"
}

# =============================================================================
# 生成文本格式检测报告
# @param $1 检测结果数组 (JSON)
# @返回 报告内容
# =============================================================================
generate_text_report() {
    local results_json="$1"
    
    local total up_count down_count unknown_count
    total=$(echo "$results_json" | grep -o '"name"' | wc -l)
    up_count=$(echo "$results_json" | grep -o '"status": "UP"' | wc -l)
    down_count=$(echo "$results_json" | grep -o '"status": "DOWN"' | wc -l)
    unknown_count=$(echo "$results_json" | grep -o '"status": "UNKNOWN"' | wc -l)
    
    echo "=========================================="
    echo "      UPTIME SENTINEL - 检测报告"
    echo "=========================================="
    echo ""
    echo "生成时间: $(get_readable_time)"
    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "📊 统计概览"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  总端点数:  $total"
    echo "  🟢 正常:   $up_count"
    echo "  🔴 异常:   $down_count"
    echo "  🟡 未知:   $unknown_count"
    echo ""
    
    # 逐个端点显示
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "🔍 端点详情"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    
    # 使用简单方式解析 JSON 并显示
    local current_line=0
    local endpoint_names=()
    local endpoint_statuses=()
    local endpoint_times=()
    local endpoint_messages=()
    
    # 解析端点名称
    while IFS= read -r line; do
        local name
        name=$(echo "$line" | grep -oP '"name": "\K[^"]+')
        if [[ -n "$name" ]]; then
            endpoint_names+=("$name")
        fi
    done <<< "$results_json"
    
    # 解析状态
    while IFS= read -r line; do
        local status
        status=$(echo "$line" | grep -oP '"status": "\K[^"]+')
        if [[ -n "$status" ]]; then
            endpoint_statuses+=("$status")
        fi
    done <<< "$results_json"
    
    # 解析响应时间
    while IFS= read -r line; do
        local time
        time=$(echo "$line" | grep -oP '"response_time_ms": \K[0-9.-]+')
        if [[ -n "$time" ]] && [[ "$time" != "-1" ]]; then
            endpoint_times+=("${time}ms")
        else
            endpoint_times+=("N/A")
        fi
    done <<< "$results_json"
    
    # 解析消息
    while IFS= read -r line; do
        local msg
        msg=$(echo "$line" | grep -oP '"message": "\K[^"]+')
        if [[ -n "$msg" ]]; then
            endpoint_messages+=("$msg")
        fi
    done <<< "$results_json"
    
    # 显示每个端点
    local index=0
    for name in "${endpoint_names[@]}"; do
        local status="${endpoint_statuses[$index]:-UNKNOWN}"
        local time="${endpoint_times[$index]:-N/A}"
        local msg="${endpoint_messages[$index]:-}"
        
        local status_icon="🟡"
        local status_color="$COLOR_YELLOW"
        
        case "$status" in
            "UP")
                status_icon="🟢"
                status_color="$COLOR_GREEN"
                ;;
            "DOWN")
                status_icon="🔴"
                status_color="$COLOR_RED"
                ;;
            *)
                status_icon="🟡"
                status_color="$COLOR_YELLOW"
                ;;
        esac
        
        echo -e "${status_icon} ${name}"
        echo -e "   状态: ${status_color}${status}${COLOR_RESET}"
        echo -e "   响应: $time"
        [[ -n "$msg" ]] && echo -e "   信息: $msg"
        echo ""
        
        ((index++))
    done
    
    echo "=========================================="
    echo "          报告生成完成"
    echo "=========================================="
}

# =============================================================================
# 生成简洁报告 (一行一个端点)
# @param $1 检测结果数组 (JSON)
# @返回 报告内容
# =============================================================================
generate_compact_report() {
    local results_json="$1"
    
    echo "=========================================="
    echo "      UPTIME SENTINEL - 状态概览"
    echo "=========================================="
    echo ""
    echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
    echo ""
    
    while IFS= read -r line; do
        local name status response_time message
        name=$(echo "$line" | grep -oP '"name": "\K[^"]+' | head -1)
        status=$(echo "$line" | grep -oP '"status": "\K[^"]+' | head -1)
        response_time=$(echo "$line" | grep -oP '"response_time_ms": \K[0-9.-]+' | head -1)
        
        if [[ -z "$name" ]]; then continue; fi
        
        local icon="🟡"
        case "$status" in
            "UP") icon="🟢" ;;
            "DOWN") icon="🔴" ;;
        esac
        
        if [[ -n "$response_time" ]] && [[ "$response_time" != "-1" ]]; then
            echo -e "$icon $name: $status (${response_time}ms)"
        else
            echo -e "$icon $name: $status"
        fi
    done <<< "$results_json"
    
    echo ""
}

# =============================================================================
# 保存历史检测数据
# @param $1 端点名称
# @param $2 状态
# @param $3 响应时间 (ms)
# @全局变量 REPORT_DIR
# =============================================================================
save_history() {
    local name="$1"
    local status="$2"
    local response_time="$3"
    local history_dir="${REPORT_DIR:-./report}/history"
    
    mkdir -p "$history_dir"
    
    # 使用端点名称作为文件名 (sanitized)
    local safe_name
    safe_name=$(echo "$name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local history_file="${history_dir}/${safe_name}.csv"
    
    # 如果文件不存在,创建表头
    if [[ ! -f "$history_file" ]]; then
        echo "timestamp,status,response_time_ms" >> "$history_file"
    fi
    
    # 添加记录
    echo "$(get_timestamp),$status,${response_time:-0}" >> "$history_file"
    
    # 限制历史记录数量 (保留最近 10000 条)
    local line_count
    line_count=$(wc -l < "$history_file")
    if [[ $line_count -gt 10000 ]]; then
        tail -n 10000 "$history_file" > "${history_file}.tmp" && mv "${history_file}.tmp" "$history_file"
    fi
}

# =============================================================================
# 生成可用率统计报告
# @param $1 端点名称
# @param $2 统计时长 (小时)
# @全局变量 REPORT_DIR
# @返回 统计信息
# =============================================================================
generate_uptime_stats() {
    local name="$1"
    local hours="${2:-24}"
    local safe_name
    safe_name=$(echo "$name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local history_file="${REPORT_DIR:-./report}/history/${safe_name}.csv"
    
    if [[ ! -f "$history_file" ]]; then
        echo "无历史数据"
        return
    fi
    
    # 计算时间范围
    local start_time
    start_time=$(date -d "${hours} hours ago" '+%Y-%m-%dT%H:%M:%SZ' -u 2>/dev/null || date -v-${hours}H '+%Y-%m-%dT%H:%M:%SZ' -u)
    
    # 筛选时间范围内的数据
    local records
    records=$(grep -E ",UP,|,DOWN,|,UNKNOWN," "$history_file" 2>/dev/null | awk -F',' -v start="$start_time" '$1 >= start')
    
    if [[ -z "$records" ]]; then
        echo "在最近 ${hours} 小时内无数据"
        return
    fi
    
    local total_checks up_count down_count
    total_checks=$(echo "$records" | wc -l)
    up_count=$(echo "$records" | grep -c ",UP," || echo 0)
    down_count=$(echo "$records" | grep -c ",DOWN," || echo 0)
    
    local uptime_percentage
    uptime_percentage=$(awk "BEGIN {printf \"%.2f\", ($up_count * 100) / ($total_checks > 0 ? $total_checks : 1)}")
    
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "📈 ${name} - 最近 ${hours} 小时统计"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  总检测次数: $total_checks"
    echo "  正常次数:   $up_count"
    echo "  异常次数:   $down_count"
    echo "  可用率:     ${uptime_percentage}%"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# =============================================================================
# 导出历史数据为 CSV
# @param $1 端点名称
# @param $2 输出文件路径
# @返回 导出的记录数
# =============================================================================
export_history_csv() {
    local name="$1"
    local output_file="$2"
    local safe_name
    safe_name=$(echo "$name" | sed 's/[^a-zA-Z0-9_-]/_/g')
    local history_file="${REPORT_DIR:-./report}/history/${safe_name}.csv"
    
    if [[ ! -f "$history_file" ]]; then
        log_error "找不到历史数据: $name"
        return 1
    fi
    
    cp "$history_file" "$output_file"
    local line_count
    line_count=$(wc -l < "$output_file")
    echo $((line_count - 1))  # 减去表头
}

# =============================================================================
# 清理过期报告
# @param $1 保留天数
# @全局变量 REPORT_DIR
# =============================================================================
cleanup_old_reports() {
    local keep_days="${1:-30}"
    local report_dir="${REPORT_DIR:-./report}"
    
    if [[ -d "$report_dir" ]]; then
        # 清理 JSON 报告
        find "$report_dir" -name "report_*.json" -mtime "+$keep_days" -delete 2>/dev/null
        log_info "已清理 ${keep_days} 天前的旧报告"
    fi
}

# 如果直接运行此脚本,则执行测试
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "=========================================="
    echo "  uptime-sentinel 报告模块测试"
    echo "=========================================="
    echo ""
    
    # 创建模拟检测数据
    local mock_results
    mock_results='[
        {
            "name": "Test Endpoint 1",
            "type": "http",
            "status": "UP",
            "response_time_ms": 150,
            "checked_at": "2024-01-15T10:00:00Z"
        },
        {
            "name": "Test Endpoint 2",
            "type": "tcp",
            "status": "DOWN",
            "response_time_ms": -1,
            "checked_at": "2024-01-15T10:00:00Z"
        }
    ]'
    
    REPORT_DIR="/tmp/test_report"
    mkdir -p "$REPORT_DIR"
    
    echo "测试 1: 生成文本报告"
    generate_text_report "$mock_results"
    
    echo ""
    echo "测试 2: 生成 JSON 报告"
    local json_file
    json_file=$(generate_json_report "$mock_results")
    echo "报告已生成: $json_file"
    cat "$json_file"
    
    echo ""
    echo "测试 3: 生成简洁报告"
    generate_compact_report "$mock_results"
    
    echo ""
    echo "测试完成"
fi
