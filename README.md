# server-health-check

[![CI](https://github.com/SamTechnical786/Full-Stack-project/actions/workflows/ci.yml/badge.svg)](https://github.com/SamTechnical786/Full-Stack-project/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Bash](https://img.shields.io/badge/Bash-4%2B-green.svg)](https://www.gnu.org/software/bash/)

A small, dependency-free Linux server health-check tool written in Bash.
One script, no installation of packages, no root required.

It reports:

- **Load & uptime** - 1/5/15-minute load average vs CPU cores
- **Memory** - used percentage and available MB
- **Disk** - root filesystem usage
- **Open ports** - listening TCP/UDP ports (via `ss`, falling back to `netstat`)
- **Failed SSH logins** - last 24 hours from the systemd journal, or from
  `/var/log/auth.log` / `/var/log/secure` when readable
- **Top processes** - top 5 by CPU

Anything it cannot read (for example SSH logs without permission) is
reported as *unavailable* instead of crashing - the rest of the report
still works.

## Install

```bash
git clone https://github.com/SamTechnical786/Full-Stack-project.git
cd server-health-check
chmod +x health-check.sh
```

Or grab just the script:

```bash
curl -O https://raw.githubusercontent.com/SamTechnical786/Full-Stack-project/main/health-check.sh
chmod +x health-check.sh
```

## Usage

```bash
./health-check.sh              # coloured text report
./health-check.sh --no-color   # plain text (good for logs and cron mail)
./health-check.sh --json       # machine-readable JSON
./health-check.sh --help       # all options
```

Example output:

```text
Server Health Check - my-server
OS: Ubuntu 24.04 LTS | Kernel: 6.8.0 | Uptime: 12d 4h 31m

Load
  Load average: 0.42 (1m)  0.38 (5m)  0.31 (15m)  on 4 CPU core(s)

Memory
  Used: 57%  (4567 MB used of 7997 MB, 3430 MB available)

Disk (/)
  Used: 63%  (50 GB used of 80 GB on /dev/sda1)

Open ports (3 listening, via ss)
  tcp   0.0.0.0:22
  tcp   0.0.0.0:80
  tcp   0.0.0.0:443

Failed SSH logins
  14 failed login attempt(s) [journalctl (last 24h)]

Top processes (by CPU)
     PID   %CPU   %MEM  COMMAND
    1234    8.2    4.1  node
     987    2.0    1.3  nginx

Status: OK - everything looks healthy.
```

### JSON output

Useful for monitoring scripts, cron jobs and dashboards:

```bash
./health-check.sh --json | jq .disk
```

```json
{
  "filesystem": "/dev/sda1",
  "mount": "/",
  "size_kb": 83886080,
  "used_kb": 52848230,
  "available_kb": 31037850,
  "used_percent": 63
}
```

The full JSON also includes hostname, OS, kernel, uptime, load, memory,
open ports, failed SSH logins, top processes and an overall `status`
(`ok`, `warning` or `critical`).

### Exit codes

| Code | Meaning |
| ---- | ------- |
| `0` | Healthy - no warnings |
| `1` | Warnings or critical issues (disk/memory ≥ 80%, or load > 2× cores) |
| `2` | Usage error (unknown option) |

That makes it easy to use in cron or monitoring:

```bash
# Mail yourself only when something is wrong
./health-check.sh --no-color || ./health-check.sh --no-color | mail -s "Server health warning" you@example.com
```

## Requirements

- Linux with Bash 4+
- Standard tools already on most systems: `df`, `ps`, `awk`
- Optional: `ss` (iproute2) or `netstat` for open ports,
  `journalctl` for failed SSH logins

## Tests

```bash
bash tests/smoke.sh
```

CI runs [ShellCheck](https://www.shellcheck.net/) and the smoke tests on
every push and pull request.

## Why I built this

I'm a full-stack developer and MSc Cyber Security student building towards
DevOps and secure cloud infrastructure for FinTech. This is my first
open-source tool: small, honest, and something I actually use to check on
servers. Issues and pull requests are welcome.

## License

[MIT](LICENSE) © Sameer Mohammed
