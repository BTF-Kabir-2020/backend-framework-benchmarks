#!/usr/bin/env bash
# Environment probe for backend-framework-benchmarks.
# Runs inside WSL2 Ubuntu. Read-only: installs nothing, changes nothing.
set -u

echo "=== OS ==="
. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME"
echo "kernel: $(uname -r)"
echo "arch:   $(uname -m)"

echo "=== CPU / MEM ==="
echo "nproc:  $(nproc)"
grep -m1 'model name' /proc/cpuinfo | sed 's/^/cpu:    /'
free -g | awk '/^Mem:/{print "mem:    "$2" GB total, "$7" GB available"}'

echo "=== DISK ==="
df -h / | awk 'NR==1{print} NR==2{print "root:   "$2" total, "$4" free"}'

echo "=== MOUNTS ==="
for d in /mnt/c /mnt/e; do
  if [ -d "$d" ]; then echo "$d  present"; else echo "$d  MISSING"; fi
done

echo "=== TOOLCHAIN ==="
for c in php composer go psql cargo rustc node npm npx oha k6 wrk hey bombardier jq curl git; do
  if command -v "$c" >/dev/null 2>&1; then
    # `| head -n1` returns 0 even when the tool prints nothing, so `|| echo`
    # never fired and the line was left without a newline — the next tool's name
    # then appeared on the previous tool's line. Capture first, decide after.
    v=$("$c" --version 2>/dev/null | head -n1)
    if [ -z "$v" ]; then v="present (no --version output)"; fi
    printf '%-12s %s\n' "$c" "$v"
  else
    printf '%-12s %s\n' "$c" "MISSING"
  fi
done

echo "=== POSTGRES SERVICE ==="
if command -v pg_isready >/dev/null 2>&1; then
  pg_isready 2>&1 || true
else
  echo "pg_isready MISSING"
fi

echo "=== CPU GOVERNOR ==="
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "not exposed (WSL)"

echo "=== WSL CONFIG ==="
cat /etc/wsl.conf 2>/dev/null || echo "no /etc/wsl.conf"
