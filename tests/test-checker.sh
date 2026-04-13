#!/usr/bin/env bash
# =============================================================================
# test-checker.sh - 单元测试脚本
# =============================================================================

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
readonly TEST_LOG="/tmp/uptime-sentinel-test-$$.log"

# 颜色定义
readonly COLOR_RED='\033[0;31m'
readonly COLOR_GREEN='\033[0;32m'
readonly COLOR_YELLOW='\033[0;33m'
readonly COLOR_RESET='\033[0m'

# 测试统计
TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

# -----------------------------------------------------------------------------
# 测试辅助函数
# -----------------------------------------------------------------------------
log_test() {
    echo "[TEST] $1"
}

pass() {
    echo -e "${COLOR_GREEN}  ✓ PASS${COLOR_RESET}"
    ((TESTS_PASSED++))
}

fail() {
    echo -e "${COLOR_RED}  ✗ FAIL${COLOR_RESET}: $1"
    ((TESTS_FAILED++))
}

assert_equals() {
    local expected="$1"
    local actual="$2"
    local message="${3:-}"
    
    ((TESTS_RUN++))
    
    if [[ "$expected" == "$actual" ]]; then
        pass "$message"
        return 0
    else
        fail "$message (期望: '$expected', 实际: '$actual')"
        return 1
    fi
}

assert_success() {
    local cmd="$1"
    local message="${2:-}"
    
    ((TESTS_RUN++))
    
    if eval "$cmd" > /dev/null 2>&1; then
        pass "$message"
        return 0
    else
        fail "$message (命令失败: $cmd)"
        return 1
    fi
}

assert_failure() {
    local cmd="$1"
    local message="${2:-}"
    
    ((TESTS_RUN++))
    
    if eval "$cmd" > /dev/null 2>&1; then
        fail "$message (命令应该失败但成功了)"
        return 1
    else
        pass "$message"
        return 0
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local message="${3:-}"
    
    ((TESTS_RUN++))
    
    if echo "$haystack" | grep -q "$needle"; then
        pass "$message"
        return 0
    else
        fail "$message ('$haystack' 不包含 '$needle')"
        return 1
    fi
}

# -----------------------------------------------------------------------------
# 加载被测试模块
# -----------------------------------------------------------------------------
load_modules() {
    log_test "加载模块..."
    
    # shellcheck source=src/utils.sh
    source "${PROJECT_ROOT}/src/utils.sh" || { echo "无法加载 utils.sh"; exit 1; }
    # shellcheck source=src/checker.sh
    source "${PROJECT_ROOT}/src/checker.sh" || { echo "无法加载 checker.sh"; exit 1; }
    # shellcheck source=src/reporter.sh
    source "${PROJECT_ROOT}/src/reporter.sh" || { echo "无法加载 reporter.sh"; exit 1; }
    # shellcheck source=src/notifier.sh
    source "${PROJECT_ROOT}/src/notifier.sh" || { echo "无法加载 notifier.sh"; exit 1; }
    
    echo ""
}

# -----------------------------------------------------------------------------
# 测试工具函数
# -----------------------------------------------------------------------------
test_utils() {
    echo "=========================================="
    echo "  测试工具函数"
    echo "=========================================="
    echo ""
    
    # 测试 get_timestamp
    ((TESTS_RUN++))
    local timestamp
    timestamp=$(get_timestamp)
    if [[ "$timestamp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
        pass "get_timestamp 返回 ISO 8601 格式"
    else
        fail "get_timestamp 格式不正确: $timestamp"
    fi
    
    # 测试 format_response_time
    assert_equals "500ms" "$(format_response_time 500)" "format_response_time: 毫秒"
    assert_equals "1.50s" "$(format_response_time 1500)" "format_response_time: 秒转换"
    assert_equals "0ms" "$(format_response_time 0)" "format_response_time: 零值"
    
    # 测试 trim
    assert_equals "hello" "$(trim '  hello  ')" "trim: 移除首尾空白"
    assert_equals "hello" "$(trim 'hello')" "trim: 无需处理"
    
    # 测试 generate_id
    ((TESTS_RUN++))
    local id1 id2
    id1=$(generate_id)
    id2=$(generate_id)
    if [[ -n "$id1" ]] && [[ "$id1" != "$id2" ]]; then
        pass "generate_id 生成唯一 ID"
    else
        fail "generate_id 未生成唯一 ID"
    fi
    
    # 测试 contains
    ((TESTS_RUN++))
    local arr=("apple" "banana" "cherry")
    if contains "banana" "${arr[@]}"; then
        pass "contains: 找到元素"
    else
        fail "contains: 未找到存在的元素"
    fi
    
    ((TESTS_RUN++))
    if ! contains "grape" "${arr[@]}"; then
        pass "contains: 未找到不存在的元素"
    else
        fail "contains: 错误地找到了不存在的元素"
    fi
    
    echo ""
}

# -----------------------------------------------------------------------------
# 测试检测功能
# -----------------------------------------------------------------------------
test_checker() {
    echo "=========================================="
    echo "  测试检测功能"
    echo "=========================================="
    echo ""
    
    # 测试 ICMP 检测
    echo "--- ICMP 检测 ---"
    assert_success "check_icmp 8.8.8.8 5" "ICMP: 检测 Google DNS"
    assert_success "check_icmp 1.1.1.1 5" "ICMP: 检测 Cloudflare DNS"
    
    # 测试 ping 响应时间
    ((TESTS_RUN++))
    local ping_time
    ping_time=$(get_ping_time "8.8.8.8" 5)
    if [[ "$ping_time" != "-1" ]] && [[ "$ping_time" -gt 0 ]] && [[ "$ping_time" -lt 10000 ]]; then
        pass "get_ping_time: 响应时间合理 ($ping_time ms)"
    else
        fail "get_ping_time: 响应时间异常 ($ping_time)"
    fi
    
    echo ""
    echo "--- TCP 检测 ---"
    assert_success "check_tcp github.com 443 10" "TCP: 检测 GitHub HTTPS"
    assert_success "check_tcp google.com 443 10" "TCP: 检测 Google HTTPS"
    
    # 测试 TCP 响应时间
    ((TESTS_RUN++))
    local tcp_time
    tcp_time=$(get_tcp_time "github.com" 443 10)
    if [[ "$tcp_time" != "-1" ]] && [[ "$tcp_time" -gt 0 ]] && [[ "$tcp_time" -lt 10000 ]]; then
        pass "get_tcp_time: 响应时间合理 ($tcp_time ms)"
    else
        fail "get_tcp_time: 响应时间异常 ($tcp_time)"
    fi
    
    echo ""
    echo "--- HTTP 检测 ---"
    
    # 测试 HTTP 成功检测
    ((TESTS_RUN++))
    local http_result
    http_result=$(check_http "https://httpbin.org/status/200" 200 "" 10 "GET" "" "")
    local http_status
    http_status=$(echo "$http_result" | cut -d'|' -f3)
    if [[ "$http_status" == "UP" ]]; then
        pass "check_http: 状态码匹配检测"
    else
        fail "check_http: 状态码匹配检测失败 (结果: $http_result)"
    fi
    
    # 测试 HTTP 失败检测
    ((TESTS_RUN++))
    http_result=$(check_http "https://httpbin.org/status/500" 200 "" 10 "GET" "" "")
    http_status=$(echo "$http_result" | cut -d'|' -f3)
    if [[ "$http_status" == "DOWN" ]]; then
        pass "check_http: 状态码不匹配检测"
    else
        fail "check_http: 状态码不匹配检测失败"
    fi
    
    # 测试响应时间记录
    ((TESTS_RUN++))
    http_result=$(check_http "https://httpbin.org/get" 200 "" 10 "GET" "" "")
    local response_time
    response_time=$(echo "$http_result" | cut -d'|' -f2)
    if [[ "$response_time" -gt 0 ]] && [[ "$response_time" -lt 60000 ]]; then
        pass "check_http: 响应时间记录 ($response_time ms)"
    else
        fail "check_http: 响应时间异常 ($response_time)"
    fi
    
    # 测试重定向
    ((TESTS_RUN++))
    http_result=$(check_http "https://httpbin.org/redirect-to?url=https://httpbin.org/get" 200 "" 10 "GET" "" "")
    http_status=$(echo "$http_result" | cut -d'|' -f3)
    if [[ "$http_status" == "UP" ]]; then
        pass "check_http: 重定向跟随"
    else
        fail "check_http: 重定向跟随失败"
    fi
    
    echo ""
}

# -----------------------------------------------------------------------------
# 测试报告功能
# -----------------------------------------------------------------------------
test_reporter() {
    echo "=========================================="
    echo "  测试报告功能"
    echo "=========================================="
    echo ""
    
    # 创建测试数据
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
    
    # 创建临时报告目录
    export REPORT_DIR="/tmp/test-report-$$"
    mkdir -p "$REPORT_DIR"
    
    # 测试 JSON 报告生成
    ((TESTS_RUN++))
    local report_file
    report_file=$(generate_json_report "$mock_results" 2>/dev/null)
    if [[ -f "$report_file" ]]; then
        pass "generate_json_report: 生成报告文件"
        # 验证报告内容
        assert_contains "$(cat "$report_file")" '"total": 2' "JSON 报告包含总数"
        assert_contains "$(cat "$report_file")" '"up": 1' "JSON 报告包含正常数"
        assert_contains "$(cat "$report_file")" '"down": 1' "JSON 报告包含异常数"
    else
        fail "generate_json_report: 未能生成报告"
    fi
    
    # 测试历史保存
    ((TESTS_RUN++))
    save_history "Test Endpoint" "UP" 150 2>/dev/null
    if [[ -f "$REPORT_DIR/history/Test_Endpoint.csv" ]]; then
        pass "save_history: 保存历史记录"
        assert_contains "$(cat "$REPORT_DIR/history/Test_Endpoint.csv")" "UP" "历史记录包含状态"
    else
        fail "save_history: 未能保存历史记录"
    fi
    
    # 清理
    rm -rf "$REPORT_DIR"
    
    echo ""
}

# -----------------------------------------------------------------------------
# 测试通知功能
# -----------------------------------------------------------------------------
test_notifier() {
    echo "=========================================="
    echo "  测试通知功能"
    echo "=========================================="
    echo ""
    
    # 测试状态管理
    export STATE_DIR="/tmp/test-state-$$"
    mkdir -p "$STATE_DIR/alerts"
    
    ((TESTS_RUN++))
    save_alert_state "Test Endpoint" "DOWN"
    local state
    state=$(get_alert_state "Test Endpoint")
    if [[ "$state" == "DOWN" ]]; then
        pass "状态保存和读取"
    else
        fail "状态保存和读取失败"
    fi
    
    ((TESTS_RUN++))
    should_alert "Test Endpoint" "UP"
    if [[ $? -eq 0 ]]; then
        pass "状态变化触发告警"
    else
        fail "状态变化未触发告警"
    fi
    
    ((TESTS_RUN++))
    should_alert "Test Endpoint" "UP"
    if [[ $? -ne 0 ]]; then
        pass "相同状态不重复告警"
    else
        fail "相同状态错误触发告警"
    fi
    
    # 清理
    rm -rf "$STATE_DIR"
    
    echo ""
}

# -----------------------------------------------------------------------------
# 主测试流程
# -----------------------------------------------------------------------------
main() {
    echo ""
    echo "╔══════════════════════════════════════════╗"
    echo "║   uptime-sentinel 单元测试套件            ║"
    echo "╚══════════════════════════════════════════╝"
    echo ""
    
    # 加载模块
    load_modules
    
    # 运行测试
    test_utils
    test_checker
    test_reporter
    test_notifier
    
    # 输出总结
    echo "=========================================="
    echo "  测试总结"
    echo "=========================================="
    echo ""
    echo -e "  总测试: ${TESTS_RUN}"
    echo -e "  ${COLOR_GREEN}通过: ${TESTS_PASSED}${COLOR_RESET}"
    echo -e "  ${COLOR_RED}失败: ${TESTS_FAILED}${COLOR_RESET}"
    echo ""
    
    if [[ $TESTS_FAILED -eq 0 ]]; then
        echo -e "${COLOR_GREEN}✓ 所有测试通过!${COLOR_RESET}"
        exit 0
    else
        echo -e "${COLOR_RED}✗ 有测试失败${COLOR_RESET}"
        exit 1
    fi
}

main "$@"
