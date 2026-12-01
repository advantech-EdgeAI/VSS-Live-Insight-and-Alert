#!/usr/bin/env bash
# One command on a new Jetson AGX Thor (L4T R39.2.1): host prerequisites -> pull the images
# from Docker Hub -> install (configs, models) -> start LVS + Live Insight/Alerts.
#
#   git clone https://github.com/advantech-EdgeAI/VSS-Live-Insight-and-Alert.git ~/vss3.3-offline-bundle
#   cd ~/vss3.3-offline-bundle && ./setup.sh
#
#   REGISTRY=172.17.4.45:5000/vss3.3-offline ./setup.sh   pull from the company Harbor instead
#                                                         (its certificate is installed in step 3)
#   HOST_IP=192.168.1.20 ./setup.sh   IP for the UI/VST URLs (default: detected)
#   SKIP_PREREQS=1 ./setup.sh         host prerequisites already done
#
# Run as the user that will run VSS (not with sudo); it asks for the sudo password itself.
# Needs the network for steps 2-4 (apt, Docker Hub + ghcr.io, or Harbor). Safe to re-run: finished steps are skipped.
# Everything is logged to setup.log next to this script.
set -euo pipefail
DIR=$(cd "$(dirname "$0")" && pwd)
export REGISTRY="${REGISTRY:-}"   # empty = Docker Hub (pull.sh / install.sh)
REG=${REGISTRY%%/*}
CA=/usr/local/share/ca-certificates/harbor-$REG.crt
MIN_FREE_GB=170
cd "$DIR"

step() { echo; echo "##### $(date +%T) $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

if [ "${SETUP_STAGE:-1}" = 1 ]; then
  exec > >(tee -a "$DIR/setup.log") 2>&1
  echo "===== setup.sh $(date -Is) user=$USER"
  [ "$EUID" -ne 0 ] || die "run as the normal user (./setup.sh), not with sudo"

  step "1/6 checks"
  [ "$(uname -m)" = aarch64 ] || die "not an aarch64 Jetson"
  grep -q "R39 (release), REVISION: 2.1" /etc/nv_tegra_release 2>/dev/null ||
    die "L4T must be R39.2.1 (head -1 /etc/nv_tegra_release); the bundle was built and tested on it"
  free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  [ "$free_gb" -ge "$MIN_FREE_GB" ] ||
    die "only ${free_gb} GB free on /; about $MIN_FREE_GB GB is needed (images ~110 GB + models ~27 GB + one model image and its largest file while copying)"
  echo "  ok: aarch64, L4T R39.2.1, ${free_gb} GB free"
  sudo -v  # ask for the password once, up front, and keep it fresh until setup.sh ends
  ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &

  step "2/6 host prerequisites (Docker, NVIDIA runtime, gstreamer)"
  if [ "${SKIP_PREREQS:-0}" = 1 ]; then
    echo "  skipped (SKIP_PREREQS=1)"
  elif command -v docker >/dev/null && sudo docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' &&
       dpkg -s nvidia-l4t-gstreamer >/dev/null 2>&1 && getent group docker | grep -qw "$USER" &&
       ! systemctl is-enabled nv-install-docker.service >/dev/null 2>&1; then
    echo "  already done (docker + nvidia runtime + gstreamer + docker group)"
  else
    sudo bash "$DIR/scripts/host-prereqs.sh"
  fi

  step "3/6 registry certificate ($([ -n "$REG" ] && echo "$REG" || echo "Docker Hub / GHCR: nothing to do"))"
  if [ -z "$REG" ] || curl -s -o /dev/null -m 10 "https://$REG/v2/"; then
    echo "  already trusted"
  else
    # Docker with the containerd image store reads the system trust store, so the CA goes
    # there (plus certs.d for the classic store), then Docker restarts.
    echo | openssl s_client -connect "$REG" -showcerts 2>/dev/null | openssl x509 > /tmp/harbor-ca.crt ||
      die "cannot reach $REG to fetch its certificate"
    sudo install -m 644 /tmp/harbor-ca.crt "$CA"
    sudo update-ca-certificates >/dev/null
    sudo install -D -m 644 /tmp/harbor-ca.crt "/etc/docker/certs.d/$REG/ca.crt"
    sudo systemctl restart docker
    curl -s -o /dev/null -m 10 "https://$REG/v2/" || die "$REG certificate still not trusted"
    echo "  installed and Docker restarted"
  fi

  # A fresh docker group membership only applies to new logins: continue in a shell that has it.
  if ! docker info >/dev/null 2>&1; then
    echo "  (continuing with the docker group via sg; no need to log out)"
    exec sg docker -c "SETUP_STAGE=2 HOST_IP='${HOST_IP:-}' REGISTRY='$REGISTRY' $(printf %q "$DIR/setup.sh")"
  fi
else
  exec > >(tee -a "$DIR/setup.log") 2>&1
fi

step "4/6 pull images from $([ -n "$REGISTRY" ] && echo "$REGISTRY" || echo "Docker Hub / GHCR") (services; models are pulled one by one in step 5)"
SKIP_MODELS=1 ./pull.sh || { echo "  retrying once"; SKIP_MODELS=1 ./pull.sh; } ||
  die "pull failed; check the network and re-run ./setup.sh (finished pulls are skipped)"

step "5/6 install (configs, IP $([ -n "${HOST_IP:-}" ] && echo "$HOST_IP" || echo detected), models, boot service)"
if [ -n "${HOST_IP:-}" ]; then HOST_IP=$HOST_IP ./install.sh; else ./install.sh; fi

step "6/6 start LVS + Alert Bridge + Live Insight"
~/vss-setup/vss-ctl.sh start

echo
echo "===== setup.sh finished $(date -Is). It starts by itself at every boot (vss-offline.service)."
