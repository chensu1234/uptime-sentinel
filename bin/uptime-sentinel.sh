#!/usr/bin/env bash
# =============================================================================
# uptime-sentinel.sh - 服务可用性监控主程序
# 
# 分布式服务可用性监控工具
# 支持 HTTP/TCP/UDP/ICMP 协议监控、响应时间追踪、阈值告警和历史报告生成
# =============================================================================

set -euo pipefail

# =============================================================================
# 脚本元数据
# =============================================================================
readonly SCRIPT_NAME="uptime-sentinel"
readonly SCRIPT_VERSION="1.0.0"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# =============================================================================
# 默认配置
# =============================================================================
readonly DEFAULT_CONFIG="${PROJECT_ROOT}/config/endpoints.yml"
readonly DEFAULT_INTERVAL=60
readonly DEFAULT_TIMEOUT=10
readonly DEFAULT_LOG_DIR="${PROJECT_ROOT}/log"
readonly DEFAULT_REPORT_DIR="${PROJECT_ROOT}/report"

# =============================================================================
# 全局变量
# =============================================================================
CONFIG_FILE=""
CHECK_INTERVAL=""
TIMEOUT=""
WEBHOOK_URL=""
CHECK_ONCE=false
REPORT_ONLY=false
LOG_DIR="$DEFAULT_LOG_DIR"
REPORT_DIR="$DEFAULT_REPORT_DIR"

# 状态追踪
declare -A ENDPOINT_STATUS    # 端点状态缓存
declare -A LAST_CHECK_TIME   # 上次检测时间

# =============================================================================
# 加载依赖
# =============================================================================
# shellcheck source=src/utils.sh
source "${PROJECT_ROOT}/src/utils.sh"
# shellcheck source=src/checker.sh
source "${PROJECT_ROOT}/src/checker.sh"
# shellcheck source=src/reporter.sh
source "${PROJECT_ROOT}/src/reporter.sh"
# shellcheck source=src/notifier.sh
source "${PROJECT_ROOT}/src/notifier.sh"

# =============================================================================
# 使用说明
# =============================================================================
show_help() {
    cat <<EOF
${COLOR_BOLD}uptime-sentinel${COLOR_RESET} - 服务可用性监控工具 v${SCRIPT_VERSION}

${COLOR_BOLD}用法:${COLOR_RESET}
    ${SCRIPT_NAME}.sh [选项]

${COLOR_BOLD}选项:${COLOR_RESET}
    -c, --config <文件>     配置文件路径 (默认: ${DEFAULT_CONFIG})
    -i, --interval <秒>     检测间隔 (默认: ${DEFAULT_INTERVAL})
    -t, --timeout <秒>      连接超时 (默认: ${DEFAULT_TIMEOUT})
    -w, --webhook <URL>      Webhook 告警地址
    --check-once            单次检测后退出
    --report                生成报告后退出 (不启动监控)
    -h, --help              显示帮助
    -v, --version           显示版本

${COLOR_BOLD}示例:${COLOR_RESET}
    ${SCRIPT_NAME}.sh                              # 使用默认配置
    ${SCRIPT_NAME}.sh -c /path/to/config.yml       # 指定配置文件
    ${SCRIPT_NAME}.sh -i 30 -t 5                   # 30秒间隔, 5秒超时
    ${SCRIPT_NAME}.sh --check-once                 # 单次检测
    ${SCRIPT_NAME}.sh --webhook https://...        # 启用 Webhook

${COLOR_BOLD}配置文件格式:${COLOR_RESET}
    端点定义示例:
        - name: My Service
          type: http
          url: https://example.com/health
          expected_status: 200

EOF
}

# =============================================================================
# 显示版本
# =============================================================================
show_version() {
    echo "${SCRIPT_NAME} v${SCRIPT_VERSION}"
}

# =============================================================================
# 解析命令行参数
# =============================================================================
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -c|--config)
                CONFIG_FILE="$2"
                shift 2
                ;;
            -i|--interval)
                CHECK_INTERVAL="$2"
                shift 2
                ;;
            -t|--timeout)
                TIMEOUT="$2"
                shift 2
                ;;
            -w|--webhook)
                WEBHOOK_URL="$2"
                shift 2
                ;;
            --check-once)
                CHECK_ONCE=true
                shift
                ;;
            --report)
                REPORT_ONLY=true
                shift
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            -v|--version)
                show_version
                exit 0
                ;;
            *)
                log_error "未知选项: $1"
                show_help
                exit 1
                ;;
        esac
    done
    
    # 设置默认值
    CONFIG_FILE="${CONFIG_FILE:-${DEFAULT_CONFIG}}"
}

# =============================================================================
# 检查依赖
# =============================================================================
check_dependencies() {
    log_info "检查依赖..."
    
    # 检查必需的外部命令
    local required_cmds=("curl" "date" "grep" "sed" "awk")
    local missing=()
    
    for cmd in "${required_cmds[@]}"; do
        if ! command_exists "$cmd"; then
            missing+=("$cmd")
        fi
    done
    
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "缺少必需命令: ${missing[*]}"
        log_info "请安装缺失的工具后重试"
        exit 1
    fi
    
    # 检查可选命令
    if ! command_exists "timeout"; then
        log_warn "timeout 命令不可用,部分功能可能受影响 (macOS: brew install coreutils)"
    fi
    
    log_success "依赖检查完成"
}

# =============================================================================
# 验证配置文件
# =============================================================================
validate_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "配置文件不存在: $CONFIG_FILE"
        exit 1
    fi
    
    # 检查配置文件是否为空
    if [[ ! -s "$CONFIG_FILE" ]]; then
        log_error "配置文件为空: $CONFIG_FILE"
        exit 1
    fi
    
    log_info "配置文件: $CONFIG_FILE"
}

# =============================================================================
# 解析 YAML 配置文件
# 返回端点列表 (简化版 YAML 解析)
# =============================================================================
parse_config() {
    local config_file="$1"
    local in_endpoints=false
    local current_endpoint=""
    local endpoint_count=0
    local endpoints_json="["
    local first=true
    
    # 简化 YAML 解析
    # 注意: 这是基础解析,复杂 YAML 建议使用 yq 工具
    while IFS= read -r line; do
        # 跳过注释和空行
        if [[ "$line" =~ ^[[:space:]]*# ]] || [[ -z "${line// }" ]]; then
            continue
        fi
        
        # 检测端点列表开始
        if [[ "$line" =~ ^endpoints: ]]; then
            in_endpoints=true
            continue
        fi
        
        # 检测端点列表结束
        if [[ "$in_endpoints" == true ]] && [[ "$line" =~ ^[^-[:space:]] ]] && [[ ! "$line" =~ ^[[:space:]]*- ]]; then
            in_endpoints=false
        fi
        
        # 解析端点配置
        if [[ "$in_endpoints" == true ]]; then
            # 检测新端点开始
            if [[ "$line" =~ ^[[:space:]]*-[[:space:]]+name:[[:space:]]*(.+) ]]; then
                if [[ "$first" == false ]]; then
                    endpoints_json+=","
                fi
                endpoints_json+="{"
                first=false
                endpoint_count=$((endpoint_count + 1))
                
                # 提取名称
                local name
                name=$(echo "$line" | sed -E 's/^[[:space:]]*-[[:space:]]+name:[[:space:]]*["'\'']?([^"'\'']+)["'\'']?[[:space:]]*$/\1/' | tr -d '"'"'"')
                endpoints_json+="\"name\": \"$name\","
            fi
            
            # 解析键值对
            if [[ "$line" =~ ^[[:space:]]+(name|type|host|port|url|method|expected_status|expected_pattern|warning_threshold|critical_threshold|enabled):[[:space:]]*(.+) ]]; then
                local key="${BASH_REMATCH[1]}"
                local value="${BASH_REMATCH[2]}"
                
                # 清理值
                value=$(echo "$value" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr -d '"'"'"')
                
                # 处理布尔值
                if [[ "$value" == "true" ]]; then
                    endpoints_json+="\"$key\": true,"
                elif [[ "$value" == "false" ]]; then
                    endpoints_json+="\"$key\": false,"
                elif [[ "$value" =~ ^[0-9]+$ ]]; then
                    endpoints_json+="\"$key\": $value,"
                else
                    endpoints_json+="\"$key\": \"$value\","
                fi
            fi
            
            # 检测端点配置块结束 (下一项开始或缩进减少)
            if [[ "$line" =~ ^[[:space:]]*[^[:space:]-] ]] || [[ $endpoint_count -gt 0 && "$line" =~ ^[[:space:]]{0,1}[^[:space:]] ]]; then
                # 移除末尾逗号并闭合对象
                endpoints_json=$(echo "$endpoints_json" | sed 's/,$//')
                if [[ "$endpoints_json" != "[" ]]; then
                    endpoints_json+="}"
                fi
            fi
        fi
    done < "$config_file"
    
    # 闭合 JSON 数组
    endpoints_json=$(echo "$endpoints_json" | sed 's/,$//')
    endpoints_json+="]"
    
    echo "$endpoints_json"
}

# =============================================================================
# 从配置读取全局设置
# =============================================================================
load_global_config() {
    local config_file="$1"
    
    # 读取全局配置项
    local interval timeout webhook
    interval=$(grep -E "^check_interval:" "$config_file" | awk -F: '{print $2}' | tr -d ' ')
    timeout=$(grep -E "^timeout:" "$config_file" | awk -F: '{print $2}' | tr -d ' ')
    webhook=$(grep -E "^webhook_url:" "$config_file" | awk -F: '{print $2}' | tr -d ' "')
    
    CHECK_INTERVAL="${CHECK_INTERVAL:-${interval:-${DEFAULT_INTERVAL}}}"
    TIMEOUT="${TIMEOUT:-${timeout:-${DEFAULT_TIMEOUT}}}"
    WEBHOOK_URL="${WEBHOOK_URL:-${webhook:-}}"
    
    log_info "检测间隔: ${CHECK_INTERVAL}s, 超时: ${TIMEOUT}s"
}

# =============================================================================
# 检测单个端点
# =============================================================================
check_single_endpoint() {
    local endpoint_json="$1"
    
    local name type host port url method expected_status expected_pattern
    local warning_threshold critical_threshold endpoint_timeout enabled
    
    # 解析端点配置
    name=$(echo "$endpoint_json" | grep -oP '"name": "\K[^"]+' | head -1)
    type=$(echo "$endpoint_json" | grep -oP '"type": "\K[^"]+' | head -1)
    host=$(echo "$endpoint_json" | grep -oP '"host": "\K[^"]+' | head -1)
    port=$(echo "$endpoint_json" | grep -oP '"port": \K[0-9]+' | head -1)
    url=$(echo "$endpoint_json" | grep -oP '"url": "\K[^"]+' | head -1)
    method=$(echo "$endpoint_json" | grep -oP '"method": "\K[^"]+' | head -1)
    expected_status=$(echo "$endpoint_json" | grep -oP '"expected_status": \K[0-9]+' | head -1)
    expected_pattern=$(echo "$endpoint_json" | grep -oP '"expected_pattern": "\K[^"]+' | head -1)
    warning_threshold=$(echo "$endpoint_json" | grep -oP '"warning_threshold": \K[0-9]+' | head -1)
    critical_threshold=$(echo "$endpoint_json" | grep -oP '"critical_threshold": \K[0-9]+' | head -1)
    endpoint_timeout=$(echo "$endpoint_json" | grep -oP '"timeout": \K[0-9]+' | head -1)
    enabled=$(echo "$endpoint_json" | grep -oP '"enabled": \K[^,}]+' | head -1)
    
    # 设置默认值
    method="${method:-GET}"
    expected_status="${expected_status:-200}"
    endpoint_timeout="${endpoint_timeout:-${TIMEOUT}}"
    enabled="${enabled:-true}"
    
    # 跳过禁用的端点
    if [[ "$enabled" == "false" ]]; then
        return 1
    fi
    
    local status=$STATUS_DOWN
    local status_code=""
    local response_time=0
    local message=""
    
    # 根据类型执行检测
    case "$type" in
        "icmp")
            response_time=$(get_ping_time "$host" "$endpoint_timeout" 2>/dev/null || echo "-1")
            if [[ "$response_time" != "-1" ]]; then
                status=$STATUS_UP
                status_code="OK"
                message="响应时间: ${response_time}ms"
            else
                status=$STATUS_DOWN
                status_code="TIMEOUT"
                message="无法到达主机"
            fi
            ;;
            
        "tcp")
            response_time=$(get_tcp_time "$host" "${port:-80}" "$endpoint_timeout" 2>/dev/null || echo "-1")
            if [[ "$response_time" != "-1" ]]; then
                status=$STATUS_UP
                status_code="OPEN"
                message="端口 ${port:-80} 开放, 响应时间: ${response_time}ms"
            else
                status=$STATUS_DOWN
                status_code="CLOSED"
                message="端口 ${port:-80} 关闭"
            fi
            ;;
            
        "udp")
            if check_udp "$host" "${port:-53}" "$endpoint_timeout" 2>/dev/null; then
                status=$STATUS_UP
                status_code="OPEN"
                message="UDP 端口 ${port:-53} 开放"
            else
                status=$STATUS_DOWN
                status_code="CLOSED"
                message="UDP 端口 ${port:-53} 无响应"
            fi
            response_time=0
            ;;
            
        "http"|"https")
            local http_result
            http_result=$(check_http "$url" "$expected_status" "$expected_pattern" "$endpoint_timeout" "$method" "" "")
            IFS='|' read -r status_code response_time http_status <<< "$http_result"
            status="$http_status"
            
            if [[ "$status" == "$STATUS_UP" ]]; then
                message="HTTP $status_code, 响应时间: ${response_time}ms"
                
                # 检查响应时间阈值
                if [[ -n "$critical_threshold" ]] && [[ "$response_time" -gt "$critical_threshold" ]]; then
                    status="SLOW_CRITICAL"
                    message="$message (严重: 超过 ${critical_threshold}ms)"
                    notify_slow_response "$name" "$response_time" "$critical_threshold" "critical" &
                elif [[ -n "$warning_threshold" ]] && [[ "$response_time" -gt "$warning_threshold" ]]; then
                    status="SLOW"
                    message="$message (警告: 超过 ${warning_threshold}ms)"
                    notify_slow_response "$name" "$response_time" "$warning_threshold" "warning" &
                fi
            else
                message="HTTP $status_code"
                if [[ "$status_code" == *"PATTERN_MISMATCH"* ]]; then
                    message="$message (响应体不匹配)"
                fi
            fi
            ;;
            
        *)
            status=$STATUS_UNKNOWN
            status_code="UNSUPPORTED"
            message="不支持的类型: $type"
            ;;
    esac
    
    # 检查状态变化并发送告警
    if [[ "$status" == "$STATUS_DOWN" ]] || [[ "$status" == "$STATUS_UNKNOWN" ]]; then
        if should_alert "$name" "DOWN"; then
            notify_endpoint_down "$name" "$type" "${url:-${host}:${port}}" "$status_code" &
        fi
    elif [[ "$status" == "$STATUS_UP" ]]; then
        if should_alert "$name" "UP"; then
            notify_endpoint_recovered "$name" "$type" "${url:-${host}:${port}}" &
        fi
    fi
    
    # 输出结果
    cat <<EOF
{
    "name": "$name",
    "type": "$type",
    "host": "${host:-}",
    "port": "${port:-}",
    "url": "${url:-}",
    "status": "$status",
    "status_code": "$status_code",
    "response_time_ms": ${response_time:-0},
    "message": "$message",
    "checked_at": "$(get_timestamp)"
}
EOF
}

# =============================================================================
# 运行所有端点检测
# =============================================================================
run_checks() {
    local endpoints_json="$1"
    local results=()
    local first=true
    
    # 计算端点数量
    local endpoint_count
    endpoint_count=$(echo "$endpoints_json" | grep -o '"name"' | wc -l)
    
    if [[ "$endpoint_count" -eq 0 ]]; then
        log_error "配置文件中没有找到端点"
        return 1
    fi
    
    log_info "开始检测 $endpoint_count 个端点..."
    echo ""
    
    # 逐个检测端点
    local index=0
    while IFS= read -r endpoint_line; do
        [[ -z "$endpoint_line" ]] && continue
        
        # 解析单个端点的 JSON
        local endpoint_json
        endpoint_json=$(echo "$endpoint_line" | tr -d '\n' | tr -s ' ')
        
        [[ -z "$endpoint_json" ]] && continue
        
        # 检测并收集结果
        local result
        result=$(check_single_endpoint "$endpoint_json" 2>/dev/null)
        
        if [[ -n "$result" ]]; then
            results+=("$result")
        fi
        
        ((index++))
        # 显示进度
        if [[ $((index % 5)) -eq 0 ]] || [[ $index -eq $endpoint_count ]]; then
            echo -ne "\r  已检测: $index/$endpoint_count"
        fi
    done < <(echo "$endpoints_json" | grep -oP '\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}' | head -20)
    
    echo ""
    
    # 构建 JSON 数组
    local results_json="["
    first=true
    for result in "${results[@]}"; do
        if [[ "$first" == true ]]; then
            first=false
        else
            results_json+=","
        fi
        results_json+="$result"
    done
    results_json+="]"
    
    # 生成报告
    if [[ ${#results[@]} -gt 0 ]]; then
        local report_file
        report_file=$(generate_json_report "$results_json")
        log_success "报告已生成: $report_file"
        
        # 显示文本报告
        generate_text_report "$results_json"
        
        # 保存历史数据
        for result in "${results[@]}"; do
            local name status response_time
            name=$(echo "$result" | grep -oP '"name": "\K[^"]+')
            status=$(echo "$result" | grep -oP '"status": "\K[^"]+')
            response_time=$(echo "$result" | grep -oP '"response_time_ms": \K[0-9.-]+')
            save_history "$name" "$status" "$response_time"
        done
        
        # 发送摘要
        local summary
        summary=$(echo "{\"total\": ${#results[@]}, \"up\": $(echo "$results_json" | grep -o '"status": "UP"' | wc -l), \"down\": $(echo "$results_json" | grep -o '"status": "DOWN"' | wc -l), \"unknown\": $(echo "$results_json" | grep -o '"status": "UNKNOWN"' | wc -l)}")
        send_check_summary "$summary" &
    fi
    
    # 检查是否有故障端点
    local down_count
    down_count=$(echo "$results_json" | grep -o '"status": "DOWN"' | wc -l)
    
    if [[ $down_count -gt 0 ]]; then
        return 1
    fi
    return 0
}

# =============================================================================
# 主监控循环
# =============================================================================
run_monitor() {
    log_info "=========================================="
    log_info "  uptime-sentinel v${SCRIPT_VERSION} 启动"
    log_info "=========================================="
    log_info "检测间隔: ${CHECK_INTERVAL}s"
    log_info "Webhook: ${WEBHOOK_URL:-未配置}"
    log_info ""
    
    # 确保目录存在
    mkdir -p "$LOG_DIR" "$REPORT_DIR"
    
    local check_count=0
    local all_checks_passed=true
    
    while true; do
        check_count=$((check_count + 1))
        echo ""
        log_info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        log_info "第 $check_count 次检测 - $(get_readable_time)"
        log_info "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        
        # 解析配置
        local endpoints_json
        endpoints_json=$(parse_config "$CONFIG_FILE")
        load_global_config "$CONFIG_FILE"
        
        # 执行检测
        if run_checks "$endpoints_json"; then
            if [[ "$all_checks_passed" == false ]]; then
                log_info "所有端点已恢复正常"
                all_checks_passed=true
            fi
        else
            all_checks_passed=false
            log_error "部分端点检测失败"
        fi
        
        # 单次检测模式
        if [[ "$CHECK_ONCE" == true ]]; then
            break
        fi
        
        # 等待下次检测
        log_info "等待 ${CHECK_INTERVAL}s 后进行下次检测..."
        sleep "$CHECK_INTERVAL"
    done
}

# =============================================================================
# 主函数
# =============================================================================
main() {
    # 解析参数
    parse_args "$@"
    
    # 检查依赖
    check_dependencies
    
    # 验证配置
    validate_config
    
    # 确保日志和报告目录存在
    mkdir -p "$LOG_DIR" "$REPORT_DIR"
    
    # 启动监控
    run_monitor
}

# =============================================================================
# 程序入口
# =============================================================================
main "$@"
