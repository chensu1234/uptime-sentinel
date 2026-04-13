# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [1.0.0] - 2024-01-15

### Added

- ✨ Initial release of uptime-sentinel
- ✅ HTTP/HTTPS endpoint monitoring with status code validation
- ✅ TCP port connectivity checking
- ✅ UDP port connectivity checking
- ✅ ICMP (ping) monitoring
- ✅ Response time tracking and reporting
- ✅ Configurable warning and critical thresholds
- ✅ Custom HTTP headers and request body support
- ✅ Expected response pattern matching
- ✅ Webhook notifications for alerts
- ✅ JSON format historical reports
- ✅ YAML-based configuration
- ✅ Parallel endpoint checking for efficiency
- ✅ Detailed logging with timestamps
- ✅ Graceful exit with appropriate status codes
- ✅ Command-line options for flexible usage
- ✅ Comprehensive documentation (README, LICENSE, CHANGELOG)
- ✅ Unit tests for core functionality
- ✅ Cross-platform support (Linux, macOS)

### Features

- Lightweight and dependency-minimal (only requires curl, bash)
- Non-blocking detection runs in background
- Clear, colorized console output
- Configurable check intervals
- Multiple notification channels (webhook, exit code)
- Historical data retention in JSON format
