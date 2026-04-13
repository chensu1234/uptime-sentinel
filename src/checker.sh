#!/usr/bin/env bash
# =============================================================================
# checker.sh - 端点检测核心逻辑
# =============================================================================

# 加载工具函数
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=src/utils.sh
source "${SCRIPT_DIR}/utils.sh"

# =============================================================================
# 检测结果状态常量
# =============================================================================
readonly STATUS_UP="UP"
readonly STATUS_DOWN="DOWN"
readonly STATUS_UNKNOWN="UNKNOWN"

# =============================================================================
# ICMP Ping 检测
# @param $1 目标主机
# @param $2 超时时间(秒)
# @return 0 表示可达, 非0 表示不可达
# =============================================================================
check_icmp() {
    local host="$1"
    local timeout="${2:-5}"
    
    # 使用 ping 命令检测
    # -c 1: 只发送一个包
    # -W: 超时时间(秒)
    if ping -c 1 -W "$timeout" "$host" > /dev/null 2>&1; then
        return 0
    else
        return 1
    fi
}

# 获取 ping 响应时间
# @param $1 目标主机
# @param $2 超时时间(秒)
# @return 响应时间(ms) 或 -1 表示失败
get_ping_time() {
    local host="$1"
    local timeout="${2:-5}"
    
    local ping_output
    ping_output=$(ping -c 1 -W "$timeout" "$host" 2>&1)
    
    if [[ $? -ne 0 ]]; then
        echo "-1"
        return
    fi
    
    # 解析响应时间 (Linux 格式: time=xx.xx ms)
    local time_ms
    time_ms=$(echo "$ping_output" | grep -oP 'time=\K[\d.]+' | head -1)
    
    if [[ -z "$time_ms" ]]; then
        echo "-1"
    else
        # 转换为整数
        awk "BEGIN {printf \"%.0f\", $time_ms}"
    fi
}

# =============================================================================
# TCP 端口检测
# @param $1 目标主机
# @param $2 端口号
# @param $3 超时时间(秒)
# @return 0 表示端口开放, 非0 表示端口关闭
# =============================================================================
check_tcp() {
    local host="$1"
    local port="$2"
    local timeout="${3:-5}"
    
    # 使用 bash 内建功能检测端口
    # 通过 /dev/tcp (仅 bash 支持)
    if (echo > /dev/tcp/"$host"/"$port") > /dev/null 2>&1; then
        return 0
    else
        return 1
    fi
}

# 获取 TCP 连接时间
# @param $1 目标主机
# @param $2 端口号
# @param $3 超时时间(秒)
# @return 连接时间(ms) 或 -1 表示失败
get_tcp_time() {
    local host="$1"
    local port="$2"
    local timeout="${3:-5}"
    
    local start_time end_time
    start_time=$(date +%s%3N)
    
    if (echo > /dev/tcp/"$host"/"$port") > /dev/null 2>&1; then
        end_time=$(date +%s%3N)
        echo $((end_time - start_time))
    else
        echo "-1"
    fi
}

# =============================================================================
# UDP 端口检测
# @param $1 目标主机
# @param $2 端口号
# @param $3 超时时间(秒)
# @return 0 表示端口可能开放, 非0 表示无法连接
# =============================================================================
check_udp() {
    local host="$1"
    local port="$2"
    local timeout="${3:-5}"
    
    # 使用 nc (netcat) 检测 UDP 端口
    if command_exists nc; then
        if timeout "$timeout" nc -u -z "$host" "$port" > /dev/null 2>&1; then
            return 0
        else
            return 1
        fi
    elif command_exists nmap; then
        # 使用 nmap 作为后备
        if nmap -sU -p "$port" --host-timeout="$timeout"s "$host" 2>/dev/null | grep -q "open"; then
            return 0
        else
            return 1
        fi
    else
        # 尝试使用 bash udp 端口检测
        timeout "$timeout" bash -c "echo > /dev/udp/$host/$port" 2>/dev/null
        return $?
    fi
}

# =============================================================================
# HTTP/HTTPS 检测
# @param $1 URL
# @param $2 期望状态码
# @param $3 期望匹配模式 (可选)
# @param $4 超时时间(秒)
# @param $5 HTTP 方法
# @param $6 请求头 (多行字符串)
# @param $7 请求体
# @全局变量 CURL_TIMEOUT
# @return 格式: STATUS_CODE|RESPONSE_TIME|STATUS
# =============================================================================
check_http() {
    local url="$1"
    local expected_status="${2:-200}"
    local expected_pattern="${3:-}"
    local timeout="${4:-10}"
    local method="${5:-GET}"
    local headers="${6:-}"
    local body="${7:-}"
    
    local response temp_file http_code response_body response_time
    local start_time end_time status=$STATUS_DOWN
    
    # 创建临时文件
    temp_file=$(mktemp)
    CURL_TIMEOUT="$timeout"
    
    # 构建 curl 命令
    local curl_args=(
        "-s"                           # 静默模式
        "-w" "%{http_code}"            # 输出状态码
        "-X" "$method"                 # HTTP 方法
        "-o" "$temp_file"              # 输出到文件
        "-m" "$timeout"                # 超时时间
        "--connect-timeout" "$timeout"
        "-L"                           #跟随重定向
    )
    
    # 添加 headers
    if [[ -n "$headers" ]]; then
        while IFS= read -r header; do
            curl_args+=("-H" "$header")
        done <<< "$headers"
    fi
    
    # 添加 body
    if [[ -n "$body" ]]; then
        curl_args+=("-d" "$body")
    fi
    
    # 添加 URL
    curl_args+=("$url")
    
    # 记录开始时间
    start_time=$(date +%s%3N)
    
    # 执行请求
    local curl_output
    http_code=$(curl "${curl_args[@]}" 2>&1)
    local curl_exit=$?
    
    # 记录结束时间
    end_time=$(date +%s%3N)
    response_time=$((end_time - start_time))
    
    # 读取响应体
    response_body=$(cat "$temp_file" 2>/dev/null)
    rm -f "$temp_file"
    
    # 判断结果
    if [[ $curl_exit -ne 0 ]]; then
        status=$STATUS_DOWN
        http_code="ERROR"
    elif [[ "$http_code" == "$expected_status" ]]; then
        # 状态码匹配, 检查响应体模式
        if [[ -n "$expected_pattern" ]]; then
            if echo "$response_body" | grep -q "$expected_pattern"; then
                status=$STATUS_UP
            else
                status=$STATUS_DOWN
                http_code="${http_code}_PATTERN_MISMATCH"
            fi
        else
            status=$STATUS_UP
        fi
    else
        status=$STATUS_DOWN
    fi
    
    echo "${http_code}|${response_time}|${status}"
}

# =============================================================================
# 执行完整端点检测
# @param $1 端点配置 (JSON 格式字符串)
# @返回 检测结果 JSON
# =============================================================================
check_endpoint() {
    local endpoint_json="$1"
    
    local name type host port url method expected_status expected_pattern
    local warning_threshold critical_threshold timeout enabled
    local result status status_code response_time message
    
    # 解析 JSON (使用 grep 和 sed 进行简单解析)
    # 注意: 这是简化版解析, 生产环境建议使用 jq
    name=$(echo "$endpoint_json" | grep -oP '"name"\s*:\s*"\K[^"]+' | head -1)
    type=$(echo "$endpoint_json" | grep -oP '"type"\s*:\s*"\K[^"]+' | head -1)
    host=$(echo "$endpoint_json" | grep -oP '"host"\s*:\s*"\K[^"]+' | head -1)
    port=$(echo "$endpoint_json" | grep -oP '"port"\s*:\s*\K[0-9]+' | head -1)
    url=$(echo "$endpoint_json" | grep -oP '"url"\s*:\s*"\K[^"]+' | head -1)
    method=$(echo "$endpoint_json" | grep -oP '"method"\s*:\s*"\K[^"]+' | head -1)
    expected_status=$(echo "$endpoint_json" | grep -oP '"expected_status"\s*:\s*\K[0-9]+' | head -1)
    expected_pattern=$(echo "$endpoint_json" | grep -oP '"expected_pattern"\s*:\s*"\K[^"]+' | head -1)
    warning_threshold=$(echo "$endpoint_json" | grep -oP '"warning_threshold"\s*:\s*\K[0-9]+' | head -1)
    critical_threshold=$(echo "$endpoint_json" | grep -oP '"critical_threshold"\s*:\s*\K[0-9]+' | head -1)
    timeout=$(echo "$endpoint_json" | grep -oP '"timeout"\s*:\s*\K[0-9]+' | head -1)
    enabled=$(echo "$endpoint_json" | grep -oP '"enabled"\s*:\s*\K[^,}]+' | head -1)
    
    # 设置默认值
    method="${method:-GET}"
    expected_status="${expected_status:-200}"
    timeout="${timeout:-10}"
    enabled="${enabled:-true}"
    
    # 跳过禁用的端点
    if [[ "$enabled" == "false" ]]; then
        return 0
    fi
    
    log_debug "检测端点: $name (类型: $type)"
    
    # 根据类型执行检测
    case "$type" in
        "icmp")
            response_time=$(get_ping_time "$host" "$timeout")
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
            response_time=$(get_tcp_time "$host" "${port:-80}" "$timeout")
            if [[ "$response_time" != "-1" ]]; then
                status=$STATUS_UP
                status_code="OPEN"
                message="端口 ${port:-80} 开放, 响应时间: ${response_time}ms"
            else
                status=$STATUS_DOWN
                status_code="CLOSED"
                message="端口 ${port:-80} 关闭或无法连接"
            fi
            ;;
            
        "udp")
            if check_udp "$host" "${port:-53}" "$timeout"; then
                status=$STATUS_UP
                status_code="OPEN"
                message="UDP 端口 ${port:-53} 可能开放"
            else
                status=$STATUS_DOWN
                status_code="CLOSED"
                message="UDP 端口 ${port:-53} 关闭或无响应"
            fi
            response_time="0"
            ;;
            
        "http"|"https")
            # 构建 headers 字符串
            local headers_str=""
            # 注意: 实际使用时需要更复杂的 header 解析
            
            # 执行 HTTP 检测
            local http_result
            http_result=$(check_http "$url" "$expected_status" "$expected_pattern" "$timeout" "$method" "$headers_str" "")
            
            IFS='|' read -r status_code response_time http_status <<< "$http_result"
            
            status="$http_status"
            if [[ "$status" == "$STATUS_UP" ]]; then
                message="HTTP $status_code, 响应时间: ${response_time}ms"
                
                # 检查响应时间阈值
                if [[ -n "$critical_threshold" ]] && [[ "$response_time" -gt "$critical_threshold" ]]; then
                    message="$message (超过严重阈值: ${critical_threshold}ms)"
                elif [[ -n "$warning_threshold" ]] && [[ "$response_time" -gt "$warning_threshold" ]]; then
                    message="$message (超过警告阈值: ${warning_threshold}ms)"
                fi
            else
                message="HTTP $status_code"
                if [[ "$status_code" == *"PATTERN_MISMATCH"* ]]; then
                    message="$message (响应体不匹配: $expected_pattern)"
                fi
            fi
            ;;
            
        *)
            log_warn "未知端点类型: $type"
            status=$STATUS_UNKNOWN
            status_code="UNKNOWN_TYPE"
            message="不支持的类型: $type"
            ;;
    esac
    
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
# 并行检测多个端点
# @param $1 端点配置数组 (JSON 数组)
# @返回 检测结果数组 (JSON 数组)
# =============================================================================
check_endpoints_parallel() {
    local endpoints_json="$1"
    local results=()
    local pids=()
    local temp_files=()
    
    # 解析端点列表
    local endpoint_count
    endpoint_count=$(echo "$endpoints_json" | grep -o '"name"' | wc -l)
    
    log_info "开始并行检测 $endpoint_count 个端点..."
    
    # 逐个启动检测 (这里简化处理,实际可使用 GNU parallel)
    for i in $(seq 1 "$endpoint_count"); do
        # 提取单个端点的 JSON (简化处理)
        local endpoint_json
        endpoint_json=$(echo "$endpoints_json" | sed -n "${i}p")
        
        # 创建临时文件存储结果
        local temp_file
        temp_file=$(mktemp)
        temp_files+=("$temp_file")
        
        # 后台执行检测
        check_endpoint "$endpoint_json" > "$temp_file" 2>&1 &
        pids+=($!)
    done
    
    # 等待所有检测完成
    local all_up=true
    for i in "${!pids[@]}"; do
        wait "${pids[$i]}" 2>/dev/null
        
        # 读取结果
        if [[ -s "${temp_files[$i]}" ]]; then
            local result
            result=$(cat "${temp_files[$i]}")
            results+=("$result")
            
            # 检查状态
            if ! echo "$result" | grep -q '"status": "UP"'; then
                all_up=false
            fi
        fi
        
        # 清理临时文件
        rm -f "${temp_files[$i]}"
    done
    
    # 输出结果
    echo "["
    local first=true
    for result in "${results[@]}"; do
        if [[ "$first" == "true" ]]; then
            first=false
        else
            echo ","
        fi
        echo -n "$result"
    done
    echo "]"
    
    # 返回状态
    if [[ "$all_up" == "true" ]]; then
        return 0
    else
        return 1
    fi
}

# =============================================================================
# 主函数: 运行单元测试
# =============================================================================
run_tests() {
    echo "=========================================="
    echo "  uptime-sentinel 检测模块单元测试"
    echo "=========================================="
    echo ""
    
    local tests_passed=0
    local tests_failed=0
    
    # 测试 1: ICMP 检测
    echo -n "测试 1: ICMP 检测 (8.8.8.8)... "
    if check_icmp "8.8.8.8" 5; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET}"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET}"
        ((tests_failed++))
    fi
    
    # 测试 2: Ping 响应时间
    echo -n "测试 2: Ping 响应时间 (8.8.8.8)... "
    local ping_time
    ping_time=$(get_ping_time "8.8.8.8" 5)
    if [[ "$ping_time" != "-1" ]] && [[ "$ping_time" -gt 0 ]]; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET} (响应时间: ${ping_time}ms)"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET}"
        ((tests_failed++))
    fi
    
    # 测试 3: TCP 检测 (github.com:443)
    echo -n "测试 3: TCP 检测 (github.com:443)... "
    if check_tcp "github.com" 443 10; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET}"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET}"
        ((tests_failed++))
    fi
    
    # 测试 4: HTTP 检测 (httpbin.org)
    echo -n "测试 4: HTTP 检测 (httpbin.org/status/200)... "
    local http_result
    http_result=$(check_http "https://httpbin.org/status/200" 200 "" 10 "GET" "" "")
    local http_status
    http_status=$(echo "$http_result" | cut -d'|' -f3)
    if [[ "$http_status" == "$STATUS_UP" ]]; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET}"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET} (结果: $http_result)"
        ((tests_failed++))
    fi
    
    # 测试 5: HTTP 检测失败情况 (httpbin.org/status/500)
    echo -n "测试 5: HTTP 失败检测 (httpbin.org/status/500)... "
    http_result=$(check_http "https://httpbin.org/status/500" 200 "" 10 "GET" "" "")
    http_status=$(echo "$http_result" | cut -d'|' -f3)
    if [[ "$http_status" == "$STATUS_DOWN" ]]; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET}"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET} (结果: $http_result)"
        ((tests_failed++))
    fi
    
    # 测试 6: 工具函数测试
    echo -n "测试 6: 工具函数 format_response_time... "
    local formatted
    formatted=$(format_response_time 1500)
    if [[ "$formatted" == "1.50s" ]] || [[ "$formatted" == "1500ms" ]]; then
        echo -e "${COLOR_GREEN}通过${COLOR_RESET}"
        ((tests_passed++))
    else
        echo -e "${COLOR_RED}失败${COLOR_RESET} (结果: $formatted)"
        ((tests_failed++))
    fi
    
    # 输出总结
    echo ""
    echo "=========================================="
    echo "  测试结果: $tests_passed 通过, $tests_failed 失败"
    echo "=========================================="
    
    if [[ $tests_failed -eq 0 ]]; then
        return 0
    else
        return 1
    fi
}

# 如果直接运行此脚本,则执行单元测试
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    run_tests
fi
