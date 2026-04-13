# uptime-sentinel � monitoring agent

> 分布式服务可用性监控工具 | Distributed service uptime monitoring agent

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Shell](https://img.shields.io/badge/Shell-Bash-green.svg)](https://www.gnu.org/software/bash/)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20macOS-orange.svg)](https://www.gnu.org/software/bash/)

**uptime-sentinel** 是一个轻量级但功能强大的服务可用性监控工具，支持 HTTP/TCP/UDP/ICMP 协议监控、响应时间追踪、阈值告警和历史报告生成。

## ✨ 特性

- 🌐 支持多种协议：**HTTP/HTTPS**, **TCP**, **UDP**, **ICMP (Ping)**
- 📊 **响应时间追踪**：记录每次检测的延迟，支持历史趋势
- ⚡ **并行检测**：多主机同时检测，效率极高
- 🔔 **灵活告警**：支持退出码、Webhook、Email 多种告警方式
- 📝 **详细日志**：每次检测完整记录，便于排查
- 🔧 **YAML 配置**：简洁易读的配置文件格式
- 📈 **历史报告**：生成 JSON 格式的检测历史
- 🛡️ **安全检测**：支持 SSL 证书过期检查
- 🎯 **自定义检测**：支持自定义 HTTP 方法、请求头、Body

## 🏃 快速开始

### 安装

```bash
# 克隆项目
git clone https://github.com/chensu1234/uptime-sentinel.git
cd uptime-sentinel

# 安装依赖
chmod +x bin/uptime-sentinel.sh
chmod +x bin/sentinel-agent.sh

# 安装 curl (如未安装)
# macOS: brew install curl
# Ubuntu: apt-get install curl
```

### 配置

编辑 `config/endpoints.yml`：

```yaml
# 监控配置
check_interval: 60        # 检测间隔 (秒)
timeout: 10               # 超时时间 (秒)

# 端点定义
endpoints:
  - name: Google DNS
    type: icmp
    host: 8.8.8.8
    enabled: true

  - name: GitHub API
    type: http
    url: https://api.github.com/health
    expected_status: 200
    enabled: true

  - name: SSH Server
    type: tcp
    host: example.com
    port: 22
    timeout: 5
    enabled: true

  - name: My API
    type: http
    url: https://api.example.com/health
    method: POST
    headers:
      Authorization: "Bearer token123"
    body: '{"service":"api"}'
    expected_status: 200
    expected_pattern: "ok"
    warning_threshold: 1000  # ms, 响应时间警告阈值
    critical_threshold: 3000 # ms, 响应时间严重阈值
    enabled: true
```

### 使用

```bash
# 运行完整监控 (读取配置，持续检测)
./bin/uptime-sentinel.sh

# 单次检测所有端点
./bin/uptime-sentinel.sh --check-once

# 指定配置文件
./bin/uptime-sentinel.sh --config /path/to/endpoints.yml

# 显示帮助
./bin/uptime-sentinel.sh --help

# 运行 Agent 模式 (轻量级单次检测工具)
./bin/sentinel-agent.sh --type http --url https://example.com
```

## ⚙️ 配置说明

### endpoints.yml 配置项

| 配置项 | 类型 | 说明 | 默认值 |
|--------|------|------|--------|
| `check_interval` | int | 检测间隔(秒) | 60 |
| `timeout` | int | 连接超时(秒) | 10 |
| `log_dir` | string | 日志目录 | ./log |
| `report_dir` | string | 报告目录 | ./report |
| `webhook_url` | string | 告警 Webhook | - |
| `webhook_timeout` | int | Webhook 超时(秒) | 5 |

### 端点配置

| 配置项 | 类型 | 说明 | 必需 |
|--------|------|------|------|
| `name` | string | 端点名称 | ✅ |
| `type` | string | 类型: http/tcp/udp/icmp | ✅ |
| `host` | string | 主机地址 | ✅* |
| `port` | int | 端口号 | TCP/UDP |
| `url` | string | HTTP URL | HTTP |
| `method` | string | HTTP 方法 | GET |
| `headers` | dict | HTTP 请求头 | - |
| `body` | string | HTTP 请求体 | - |
| `expected_status` | int | 期望状态码 | 200 |
| `expected_pattern` | string | 响应体匹配 | - |
| `warning_threshold` | int | 警告阈值(ms) | - |
| `critical_threshold` | int | 严重阈值(ms) | - |
| `enabled` | bool | 是否启用 | true |

## 📋 命令行选项

| 选项 | 说明 | 默认值 |
|------|------|--------|
| `-c, --config` | 配置文件路径 | ./config/endpoints.yml |
| `-i, --interval` | 检测间隔(秒) | 配置值 |
| `-t, --timeout` | 超时时间(秒) | 10 |
| `--check-once` | 单次检测后退出 | false |
| `--report` | 生成报告后退出 | false |
| `--webhook` | 告警 Webhook URL | - |
| `-h, --help` | 显示帮助 | - |
| `-v, --version` | 显示版本 | - |

## 📁 项目结构

```
uptime-sentinel/
├── bin/
│   ├── uptime-sentinel.sh    # 主程序 (守护进程模式)
│   └── sentinel-agent.sh     # Agent 工具 (单次检测)
├── config/
│   └── endpoints.yml         # 端点配置文件
├── log/                      # 日志目录
│   └── .gitkeep
├── report/                   # 报告目录
│   └── .gitkeep
├── src/
│   ├── checker.sh            # 检测逻辑
│   ├── reporter.sh           # 报告生成
│   ├── notifier.sh           # 告警通知
│   └── utils.sh              # 工具函数
├── tests/
│   └── test-checker.sh       # 单元测试
├── README.md
├── LICENSE
└── CHANGELOG.md
```

## 📊 检测类型详解

### HTTP/HTTPS 检测

```yaml
- name: My API
  type: http
  url: https://api.example.com/health
  method: POST
  headers:
    Content-Type: "application/json"
    Authorization: "Bearer ${API_TOKEN}"
  body: '{"check":"alive"}'
  expected_status: 200
  expected_pattern: '"status":"ok"'
```

### TCP 端口检测

```yaml
- name: SSH Service
  type: tcp
  host: server.example.com
  port: 22
  timeout: 5
```

### UDP 端口检测

```yaml
- name: DNS Service
  type: udp
  host: 8.8.8.8
  port: 53
  timeout: 5
```

### ICMP Ping 检测

```yaml
- name: Gateway
  type: icmp
  host: 192.168.1.1
  timeout: 5
```

## 🔔 告警通知

### Webhook 格式

```bash
# 启动时指定 Webhook
./bin/uptime-sentinel.sh --webhook "https://hooks.slack.com/services/xxx"

# Webhook POST 数据格式
{
  "event": "endpoint_down",
  "name": "GitHub API",
  "type": "http",
  "url": "https://api.github.com/health",
  "status": "DOWN",
  "message": "HTTP 403",
  "timestamp": "2024-01-15T10:30:00Z"
}
```

### 退出码

| 退出码 | 含义 |
|--------|------|
| 0 | 所有端点正常 |
| 1 | 部分端点异常 |
| 2 | 配置错误 |
| 3 | 检测执行错误 |

## 📈 历史报告

报告保存在 `report/` 目录，JSON 格式：

```json
{
  "generated_at": "2024-01-15T10:30:00Z",
  "checks": [
    {
      "name": "GitHub API",
      "type": "http",
      "url": "https://api.github.com/health",
      "status": "UP",
      "response_time_ms": 245,
      "status_code": 200,
      "checked_at": "2024-01-15T10:30:00Z"
    }
  ],
  "summary": {
    "total": 10,
    "up": 9,
    "down": 1,
    "avg_response_time_ms": 312
  }
}
```

## 🧪 运行测试

```bash
cd tests
chmod +x test-checker.sh
./test-checker.sh
```

## 📝 CHANGELOG

### v1.0.0 (2024-01-15)

- ✨ 初始版本发布
- ✅ 支持 HTTP/HTTPS 检测
- ✅ 支持 TCP/UDP 端口检测
- ✅ 支持 ICMP Ping 检测
- ✅ 响应时间追踪
- ✅ Webhook 告警
- ✅ JSON 报告生成
- ✅ 并行检测优化

## 📄 许可证

MIT License - 详见 [LICENSE](LICENSE) 文件
