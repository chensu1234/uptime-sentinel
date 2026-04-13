#!/usr/bin/env bash
# =============================================================================
# sentinel-agent.sh - 轻量级单次检测工具
# 
# 用于快速检测单个端点的可用性
# =============================================================================

set -euo pipefail

# =============================================================================
# 配置
# =============================================================================
readonly SCRIPT_NAME="sentinel-agent"
readonly SCRIPT_VERSION="1.0.0"
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# 加载工具函数
# shellcheck source=src/utils.sh
source "${PROJECT_ROOT}/src/utils.sh"
# shellcheck source=src/checker.sh
source "${PROJECT_ROOT}/src/checker.sh"

# =============================================================================
# 显示帮助
# =============================================================================
show_help() {
    cat <<EOF
${COLOR_BOLD}sentinel-agent${COLOR_RESET} - 轻量级端点检测工具 v${SCRIPT_VERSION}

${COLOR_BOLD}用法:${COLOR_RESET}
    ${SCRIPT_NAME}.sh [选项]

${COLOR_BOLD}选项:${COLOR_RESET}
    检测类型:
    -t, --type <类型>       检测类型: http, tcp, udp, icmp
    -H, --host <地址>       目标主机
    -p, --port <端口>       端口号 (tcp/udp)
    -u, --url <URL>         HTTP URL (http)
    
    HTTP 选项:
    -m, --method <方法>     HTTP 方法 (默认: GET)
    -d, --data <数据>       请求体
    -e, --expected <状态>   期望状态码 (默认: 200)
    -P, --pattern <模式>    响应体匹配模式
    
    超时:
    --timeout <秒>          超时时间 (默认: 10)
    
    输出:
    -j, --json              JSON 格式输出
    -q, --quiet             静默模式 (仅返回状态码)
    -v, --verbose           详细输出
    
    其他:
    -h, --help              显示帮助
    -V, --version           显示版本

${COLOR_BOLD}示例:${COLOR_RESET}
    # 检测 HTTP 端点
    ${SCRIPT_NAME}.sh -t http -u https://example.com
    
    # 检测 TCP 端口
    ${SCRIPT_NAME}.sh -t tcp -H example.com -p 443
    
    # 检测 ICMP
    ${SCRIPT_NAME}.sh -t icmp -H 8.8.8.8
    
    # 检测并期望特定状态码
    ${SCRIPT_NAME}.sh -t http -u https://api.example.com/health -e 200 -P '"ok"'
    
    # JSON 输出
    ${SCRIPT_NAME}.sh -t http -u https://example.com -j

EOF
}

# =============================================================================
# 版本
# =============================================================================
show_version() {
    echo "${SCRIPT_NAME} v${SCRIPT_VERSION}"
}

# =============================================================================
# 解析参数
# =============================================================================
parse_args() {
    # 默认值
    CHECK_TYPE=""
    HOST=""
    PORT=""
    URL=""
    METHOD="GET"
    DATA=""
    EXPECTED_STATUS="200"
    EXPECTED_PATTERN=""
    TIMEOUT=10
    JSON_OUTPUT=false
    QUIET=false
    VERBOSE=false
    
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -t|--type)
                CHECK_TYPE="$2"
                shift 2
                ;;
            -H|--host)
                HOST="$2"
                shift 2
                ;;
            -p|--port)
                PORT="$2"
                shift 2
                ;;
            -u|--url)
                URL="$2"
                shift 2
                ;;
            -m|--method)
                METHOD="$2"
                shift 2
                ;;
            -d|--data)
                DATA="$2"
                shift 2
                ;;
            -e|--expected)
                EXPECTED_STATUS="$2"
                shift 2
                ;;
            -P|--pattern)
                EXPECTED_PATTERN="$2"
                shift 2
                ;;
            --timeout)
                TIMEOUT="$2"
                shift 2
                ;;
            -j|--json)
                JSON_OUTPUT=true
                shift
                ;;
            -q|--quiet)
                QUIET=true
                shift
                ;;
            -v|--verbose)
                VERBOSE=true
                shift
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            -V|--version)
                show_version
                exit 0
                ;;
            *)
                echo "未知选项: $1"
                show_help
                exit 1
                ;;
        esac
    done
}

# =============================================================================
# 验证参数
# =============================================================================
validate_args() {
    if [[ -z "$CHECK_TYPE" ]]; then
        echo "错误: 必须指定检测类型 (-t)"
        show_help
        exit 1
    fi
    
    case "$CHECK_TYPE" in
        "http"|"https")
            if [[ -z "$URL" ]]; then
                echo "错误: HTTP 检测必须指定 URL (-u)"
                exit 1
            fi
            ;;
        "tcp"|"udp")
            if [[ -z "$HOST" ]]; then
                echo "错误: TCP/UDP 检测必须指定主机 (-H)"
                exit 1
            fi
            if [[ -z "$PORT" ]]; then
                echo "错误: TCP/UDP 检测必须指定端口 (-p)"
                exit 1
            fi
            ;;
        "icmp")
            if [[ -z "$HOST" ]]; then
                echo "错误: ICMP 检测必须指定主机 (-H)"
                exit 1
            fi
            ;;
        *)
            echo "错误: 不支持的检测类型: $CHECK_TYPE"
            echo "支持的类型: http, tcp, udp, icmp"
            exit 1
            ;;
    esac
}

# =============================================================================
# 执行检测
# =============================================================================
run_check() {
    local start_time end_time response_time
    start_time=$(date +%s%3N)
    
    local status_code response_body result
    local check_status=$STATUS_DOWN
    
    case "$CHECK_TYPE" in
        "http"|"https")
            result=$(check_http "$URL" "$EXPECTED_STATUS" "$EXPECTED_PATTERN" "$TIMEOUT" "$METHOD" "" "$DATA")
            IFS='|' read -r status_code response_time check_status <<< "$result"
            ;;
            
        "tcp")
            response_time=$(get_tcp_time "$HOST" "$PORT" "$TIMEOUT" 2>/dev/null || echo "-1")
            if [[ "$response_time" != "-1" ]]; then
                status_code="OPEN"
                check_status=$STATUS_UP
            else
                status_code="CLOSED"
                check_status=$STATUS_DOWN
            fi
            ;;
            
        "udp")
            if check_udp "$HOST" "$PORT" "$TIMEOUT" 2>/dev/null; then
                status_code="OPEN"
                check_status=$STATUS_UP
            else
                status_code="CLOSED"
                check_status=$STATUS_DOWN
            fi
            response_time=0
            ;;
            
        "icmp")
            response_time=$(get_ping_time "$HOST" "$TIMEOUT" 2>/dev/null || echo "-1")
            if [[ "$response_time" != "-1" ]]; then
                status_code="OK"
                check_status=$STATUS_UP
            else
                status_code="TIMEOUT"
                check_status=$STATUS_DOWN
            fi
            ;;
    esac
    
    end_time=$(date +%s%3N)
    response_time=${response_time:-0}
    
    # 输出结果
    if [[ "$JSON_OUTPUT" == true ]]; then
        cat <<EOF
{
    "type": "$CHECK_TYPE",
    "host": "${HOST:-}",
    "port": "${PORT:-}",
    "url": "${URL:-}",
    "status": "$check_status",
    "status_code": "$status_code",
    "response_time_ms": ${response_time},
    "checked_at": "$(get_timestamp)"
}
EOF
    elif [[ "$QUIET" == true ]]; then
        if [[ "$check_status" == "$STATUS_UP" ]]; then
            exit 0
        else
            exit 1
        fi
    else
        # 人类可读输出
        local icon="🔴"
        local color="$COLOR_RED"
        
        if [[ "$check_status" == "$STATUS_UP" ]]; then
            icon="🟢"
            color="$COLOR_GREEN"
        fi
        
        echo -e "${icon} ${COLOR_BOLD}${CHECK_TYPE^^}${COLOR_RESET} 检测结果"
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        
        case "$CHECK_TYPE" in
            "http"|"https")
                echo "  URL:      $URL"
                echo "  方法:     $METHOD"
                echo "  期望状态: $EXPECTED_STATUS"
                ;;
            "tcp"|"udp")
                echo "  主机:     $HOST"
                echo "  端口:     $PORT"
                ;;
            "icmp")
                echo "  主机:     $HOST"
                ;;
        esac
        
        echo ""
        echo -e "  状态:     ${color}${check_status}${COLOR_RESET}"
        echo -e "  响应码:   $status_code"
        echo -e "  响应时间: $(format_response_time "$response_time")"
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    fi
    
    # 返回状态码
    if [[ "$check_status" == "$STATUS_UP" ]]; then
        return 0
    else
        return 1
    fi
}

# =============================================================================
# 主函数
# =============================================================================
main() {
    parse_args "$@"
    validate_args
    run_check
}

main "$@"
