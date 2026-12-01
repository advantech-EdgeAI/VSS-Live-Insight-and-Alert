#!/bin/bash
# Host prerequisites for the VSS 3.3 offline bundle on Jetson AGX Thor (JetPack 7.2, L4T R39.2.1).
# Needs the internet (apt). Run once before pull.sh / load.sh:
#   sudo bash scripts/host-prereqs.sh
# Idempotent. Lessons from MIC-741 (2026-11-17/18) are built in:
#   - Docker CE pinned to the VSS-tested version + cgroupfs (pin_docker_version.sh from VSS 3.3)
#   - nvidia-container only (VSS images ship their own CUDA/TensorRT)
#   - the ISO's one-shot nv-install-docker.service is disabled: once docker-ce is held it
#     loops every 30 s, stops dockerd and grabs the dpkg lock
#   - nvidia-l4t-gstreamer (same version as L4T): RT-VLM needs its NVMM plugins for live
#     RTSP streams, otherwise live captions/alerts never produce a chunk
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Run with sudo: sudo bash $0" >&2; exit 1; }
TARGET_USER="${SUDO_USER:?run with sudo from the user that will run VSS}"
DIR=$(cd "$(dirname "$0")" && pwd)
step() { echo; echo "----- $* -----"; }

step "1/8 base packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl gnupg jq unzip python3-yaml

step "2/8 Docker official apt repo"
install -m 0755 -d /etc/apt/keyrings
[ -f /etc/apt/keyrings/docker.asc ] || { curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc; chmod a+r /etc/apt/keyrings/docker.asc; }
. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${UBUNTU_CODENAME:-$VERSION_CODENAME} stable" \
  > /etc/apt/sources.list.d/docker.list

step "3/8 Docker CE pinned to the VSS-tested versions + cgroupfs"
bash "$DIR/pin_docker_version.sh"
usermod -aG docker "$TARGET_USER"

step "4/8 disable the ISO one-shot nv-install-docker.service"
if systemctl list-unit-files nv-install-docker.service >/dev/null 2>&1; then
  systemctl stop nv-install-docker.service 2>/dev/null || true
  systemctl disable nv-install-docker.service 2>/dev/null || true
fi

step "5/8 NVIDIA Container Toolkit + runtime"
DEBIAN_FRONTEND=noninteractive apt-get install -y nvidia-container
nvidia-ctk runtime configure --runtime=docker
systemctl reset-failed docker 2>/dev/null || true
systemctl restart docker

step "6/8 nvidia-l4t-gstreamer (same version as nvidia-l4t-core)"
V=$(dpkg-query -W -f='${Version}' nvidia-l4t-core)
DEBIAN_FRONTEND=noninteractive apt-get install -y "nvidia-l4t-gstreamer=$V"
systemctl restart nvidia-cdi-refresh.service 2>/dev/null || true

step "7/8 kernel settings + page-cache cleaner (unified memory)"
cat > /etc/sysctl.d/99-vss.conf <<'EOF'
vm.max_map_count = 262144
net.core.rmem_max = 5242880
net.core.wmem_max = 5242880
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
sysctl --system >/dev/null
cat > /usr/local/bin/sys-cache-cleaner.sh <<'EOF'
#!/bin/bash
echo 0 > /proc/sys/vm/nr_hugepages
while true; do sync && echo 3 > /proc/sys/vm/drop_caches; sleep 3; done
EOF
chmod +x /usr/local/bin/sys-cache-cleaner.sh
cat > /etc/systemd/system/vss-cache-cleaner.service <<'EOF'
[Unit]
Description=VSS edge page-cache cleaner (unified memory)
After=multi-user.target
[Service]
ExecStart=/usr/local/bin/sys-cache-cleaner.sh
Restart=always
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now vss-cache-cleaner.service

step "8/8 NGC CLI 4.10.0 (only needed to download the models)"
if ! command -v ngc >/dev/null 2>&1; then
  curl -sLo /tmp/ngccli.zip https://api.ngc.nvidia.com/v2/resources/nvidia/ngc-apps/ngc_cli/versions/4.10.0/files/ngccli_arm64.zip
  unzip -qo /tmp/ngccli.zip -d /usr/local/lib && chmod +x /usr/local/lib/ngc-cli/ngc
  ln -sfn /usr/local/lib/ngc-cli/ngc /usr/local/bin/ngc
fi

echo; echo "===== summary ====="
docker --version; docker compose version
echo "cgroup driver: $(docker info --format '{{.CgroupDriver}}')"
docker info 2>/dev/null | grep -i runtimes
dpkg-query -W -f='nvidia-l4t-gstreamer ${Version}\n' nvidia-l4t-gstreamer
systemctl is-active docker vss-cache-cleaner.service
echo "Log out and back in (docker group), then run pull.sh or load.sh."
