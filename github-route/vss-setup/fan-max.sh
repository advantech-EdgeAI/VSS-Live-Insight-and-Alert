#!/bin/bash
# MIC-741: run the fan at full speed all the time (cooling problem, see CHANGELOG 2026-11-18).
# Adds an nvfancontrol profile "max" (PWM 255 at every temperature) and makes it the default.
# Persists across reboots. Run: sudo bash ~/vss-setup/fan-max.sh
# Undo: sudo bash ~/vss-setup/fan-max.sh undo
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Run with sudo: sudo bash $0"; exit 1; }
C=/etc/nvfancontrol.conf
B=/etc/nvfancontrol.conf.before-fanmax
if [ "${1:-}" = undo ]; then
  cp "$B" "$C"
else
  [ -f "$B" ] || cp "$C" "$B"
  python3 - "$C" <<'EOF'
import re, sys
p = sys.argv[1]; s = open(p).read()
if "FAN_PROFILE max {" not in s:
    block = "\tFAN_PROFILE max {\n\t\t#TEMP \tHYST\tPWM\tRPM\n\t\t0\t0\t255\t5371\n\t\t115\t0\t255\t5371\n\t}\n"
    s = s.replace("\tFAN_PROFILE cool {", block + "\tFAN_PROFILE cool {", 1)
s = re.sub(r"FAN_DEFAULT_PROFILE\s+\S+", "FAN_DEFAULT_PROFILE max", s)
open(p, "w").write(s)
EOF
fi
systemctl stop nvfancontrol
rm -f /var/lib/nvfancontrol/status
systemctl start nvfancontrol
sleep 6
grep -n "FAN_DEFAULT_PROFILE" "$C"
for h in /sys/class/hwmon/hwmon*; do
  case "$(cat $h/name)" in pwmfan) echo "pwm=$(cat $h/pwm1)";; pwm_tach) echo "rpm=$(cat $h/rpm 2>/dev/null || cat $h/fan1_input)";; esac
done
systemctl is-active nvfancontrol
