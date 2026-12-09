#!/bin/bash

set -e
set -o pipefail
set -u

# spice-vdagent can occasionally ignore its normal stop request until systemd's
# 90-second timeout expires. Bound only the stop phase while retaining the
# distro unit.
print_ok "Bounding SPICE guest-agent shutdown latency..."

drop_in_dir=/etc/systemd/system/spice-vdagentd.service.d
drop_in="$drop_in_dir/20-shutdown-timeout.conf"
install -d -m 0755 "$drop_in_dir"
cat > "$drop_in" <<'EOF'
[Service]
TimeoutStopSec=15s
EOF
chmod 0644 "$drop_in"

judge "Bound SPICE guest-agent shutdown latency"
