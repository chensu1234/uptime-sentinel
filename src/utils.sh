#!/usr/bin/env bash
# =============================================================================
# utils.sh - 通用工具函数库
# =============================================================================

# 颜色定义
readonly COLOR_RED='\033[0;31m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_BLUE='\033[0;34m'
readonly COLOR_MAGENTA='\033[0;35m'
readonly COLOR_CYAN='\033[0;36m'
readonly COLOR_RESET='\033[0m'
readonly COLOR_BOLD='\033[1m'

# 日志级别
readonly LOG_INFO="INFO"
readonly LOG_WARN="WARN"
readonly LOG_ERROR="ERROR"
readonly LOG_SUCCESS="SUCCESS"
readonly LOG_DEBUG="DEBUG"

# -----------------------------------------------------------------------------
# 日志函数
# @param $1 日志级别
# @param $2 日志消息
# @全局变量 LOG_DIR
# -----------------------------------------------------------------------------
log_message() {
    local level="$1"
    local message="$2"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    # 控制台输出
    case "$level" in
        "$LOG_ERROR")
            echo -e "${COLOR_RED}[$timestamp] [$level] $message${COLOR_RESET}"
            ;;
        "$LOG_WARN")
            echo -e "${COLOR_YELLOW}[$timestamp] [$level] $message${COLOR_RESET}"
            ;;
        "$LOG_SUCCESS")
            echo -e "${COLOR_GREEN}[$timestamp] [$level] $message${COLOR_RESET}"
            ;;
        "$LOG_DEBUG")
            echo -e "${COLOR_CYAN}[$timestamp] [$level] $message${COLOR_RESET}"
            ;;
        *)
            echo -e "${COLOR_BLUE}[$timestamp] [$level]${COLOR_RESET} $message"
            ;;
    esac
    
    # 文件输出 (如果配置了日志目录)
    if [[ -n "$LOG_DIR" ]] && [[ -d "$LOG_DIR" ]]; then
        echo "[$timestamp] [$level] $message" >> "$LOG_DIR/uptime-sentinel.log"
    fi
}

# 日志别名函数
log_info()    { log_message "$LOG_INFO" "$1"; }
log_warn()    { log_message "$LOG_WARN" "$1"; }
log_error()   { log_message "$LOG_ERROR" "$1"; }
log_success() { log_message "$LOG_SUCCESS" "$1"; }
log_debug()   { log_message "$LOG_DEBUG" "$1"; }

# -----------------------------------------------------------------------------
# 检查命令是否存在
# @param $1 命令名称
# @return 0 表示存在, 1 表示不存在
# -----------------------------------------------------------------------------
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# -----------------------------------------------------------------------------
# 检查依赖工具
# @全局变量 DEPENDENCIES
# -----------------------------------------------------------------------------
check_dependencies() {
    local missing=()
    local deps=("curl" "date" "timeout" "grep" "awk" "sed")
    
    for dep in "${deps[@]}"; do
        if ! command_exists "$dep"; then
            missing+=("$dep")
        fi
    done
    
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "缺少依赖: ${missing[*]}"
        log_info "请安装缺失的工具后重试"
        return 1
    fi
    
    return 0
}

# -----------------------------------------------------------------------------
# 获取时间戳 (ISO 8601 格式)
# -----------------------------------------------------------------------------
get_timestamp() {
    date '+%Y-%m-%dT%H:%M:%SZ' -u
}

# -----------------------------------------------------------------------------
# 获取人类可读时间
# -----------------------------------------------------------------------------
get_readable_time() {
    date '+%Y-%m-%d %H:%M:%S'
}

# -----------------------------------------------------------------------------
# 解析 YAML 配置 (简化版)
# 支持基本格式: key: value 和 list item: value
# @param $1 YAML 文件路径
# @param $2 要查找的键
# @return 找到的值
# -----------------------------------------------------------------------------
parse_yaml_value() {
    local yaml_file="$1"
    local key="$2"
    
    if [[ ! -f "$yaml_file" ]]; then
        echo ""
        return 1
    fi
    
    # 提取值 (处理基本 YAML 格式)
    grep -E "^\s*${key}:\s*" "$yaml_file" | head -1 | sed -E "s/^\s*${key}:\s*//" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//'
}

# -----------------------------------------------------------------------------
# 检查服务是否在数组中
# @param $1 要查找的值
# @param $2... 数组元素
# @return 0 表示找到, 1 表示未找到
# -----------------------------------------------------------------------------
contains() {
    local element="$1"
    shift
    local array=("$@")
    
    for item in "${array[@]}"; do
        if [[ "$item" == "$element" ]]; then
            return 0
        fi
    done
    return 1
}

# -----------------------------------------------------------------------------
# 格式化响应时间
# @param $1 毫秒数
# @return 格式化后的字符串
# -----------------------------------------------------------------------------
format_response_time() {
    local ms="$1"
    
    if (( ms < 1000 )); then
        echo "${ms}ms"
    else
        echo "$(awk "BEGIN {printf \"%.2f\", $ms/1000}")s"
    fi
}

# -----------------------------------------------------------------------------
# 生成唯一 ID
# -----------------------------------------------------------------------------
generate_id() {
    echo "$(date '+%s')-$$-$(head -c 4 /dev/urandom | xxd -p)"
}

# -----------------------------------------------------------------------------
# 清理字符串 (移除首尾空白)
# @param $1 字符串
# @return 清理后的字符串
# -----------------------------------------------------------------------------
trim() {
    echo "$1" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//'
}

# -----------------------------------------------------------------------------
# 检查数值是否在范围内
# @param $1 数值
# @param $2 最小值
# @param $3 最大值
# @return 0 表示在范围内, 1 表示不在
# -----------------------------------------------------------------------------
in_range() {
    local value=$1
    local min=$2
    local max=$3
    
    if (( value >= min && value <= max )); then
        return 0
    fi
    return 1
}

# -----------------------------------------------------------------------------
# 发送 HTTP 请求 (使用 curl)
# 返回: 状态码|响应时间(ms)|响应体
# @全局变量 CURL_TIMEOUT
# -----------------------------------------------------------------------------
http_request() {
    local method="${1:-GET}"
    local url="$2"
    local headers="${3:-}"
    local body="${4:-}"
    
    local start_time end_time response_time
    local http_code response_body temp_file
    
    # 创建临时文件存储响应
    temp_file=$(mktemp)
    
    # 构建 curl 命令
    local curl_cmd="curl -s -w '\n%{http_code}' -X '$method' '$url'"
    
    # 添加 headers
    if [[ -n "$headers" ]]; then
        while IFS= read -r header; do
            curl_cmd="$curl_cmd -H '$header'"
        done <<< "$headers"
    fi
    
    # 添加 body
    if [[ -n "$body" ]]; then
        curl_cmd="$curl_cmd -d '$body'"
    fi
    
    # 添加超时
    curl_cmd="$curl_cmd -m ${CURL_TIMEOUT:-10}"
    
    # 添加输出重定向
    curl_cmd="$curl_cmd -o '$temp_file'"
    
    # 执行请求并计时
    start_time=$(date +%s%3N)
    
    # 捕获 curl 输出
    local curl_output
    curl_output=$(eval "$curl_cmd" 2>&1)
    local curl_exit_code=$?
    
    end_time=$(date +%s%3N)
    response_time=$((end_time - start_time))
    
    if [[ $curl_exit_code -ne 0 ]]; then
        rm -f "$temp_file"
        echo "ERROR|${response_time}|curl failed: $curl_output"
        return 1
    fi
    
    # 分离状态码和响应体
    http_code=$(tail -1 "$temp_file")
    response_body=$(sed '$d' "$temp_file")
    
    rm -f "$temp_file"
    
    echo "${http_code}|${response_time}|${response_body}"
    return 0
}

# -----------------------------------------------------------------------------
# 显示进度条
# @param $1 当前进度 (0-100)
# @param $2 总进度 (100)
# @param $3 描述文字
# -----------------------------------------------------------------------------
show_progress() {
    local current=$1
    local total=$2
    local desc="${3:-}"
    local percentage=$((current * 100 / total))
    local filled=$((percentage / 2))
    local empty=$((50 - filled))
    
    printf "\r["
    printf "%${filled}s" | tr ' ' '='
    printf "%${empty}s" | tr ' ' '-'
    printf "] %d%% %s" "$percentage" "$desc"
    
    if [[ $current -eq $total ]]; then
        echo ""
    fi
}

# 导出工具函数
export -f log_message log_info log_warn log_error log_success log_debug
export -f command_exists check_dependencies get_timestamp get_readable_time
export -f parse_yaml_value contains format_response_time generate_id trim
export -f in_range http_request show_progress
