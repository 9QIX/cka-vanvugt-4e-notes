#!/usr/bin/env bash
# 00-common.sh - run as root on EVERY node (control plane and workers).
# Target OS: Ubuntu 24.04 LTS. Installs containerd + kubeadm/kubelet/kubectl.
#
# Environment variables (all optional):
#   K8S_MINOR  Kubernetes package channel, e.g. v1.37   (default: v1.37)
#   NODE_IP    This node's IP. Pins kubelet --node-ip. Needed on VMs with
#              more than one NIC (Vagrant host-only + NAT), harmless otherwise.
#   CONTAINERD_VERSION / RUNC_VERSION  e.g. v2.4.3 / v1.3.0 (default: latest
#              GitHub release). Kubernetes 1.36+ needs containerd 2.x, and the
#              Ubuntu 24.04 'containerd' package is 1.x, so the official release
#              binaries are installed instead.
set -euo pipefail

K8S_MINOR="${K8S_MINOR:-v1.37}"
NODE_IP="${NODE_IP:-}"
export DEBIAN_FRONTEND=noninteractive

[[ $EUID -eq 0 ]] || { echo "Run as root (sudo $0)"; exit 1; }

echo "==> [1/5] Disable swap"
swapoff -a
sed -ri '/\sswap\s/s/^/#/' /etc/fstab

echo "==> [2/5] Kernel modules and sysctl"
cat >/etc/modules-load.d/k8s.conf <<'EOF'
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter
cat >/etc/sysctl.d/99-k8s.conf <<'EOF'
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system >/dev/null

echo "==> [3/5] containerd 2.x + runc from the official releases (systemd cgroup driver)"
apt-get update -y
apt-get install -y apt-transport-https ca-certificates curl gpg jq git nfs-common
ARCH="$(dpkg --print-architecture)"        # amd64 or arm64
latest() { curl -fsSL "https://api.github.com/repos/$1/releases/latest" | jq -r .tag_name; }
CONTAINERD_VERSION="${CONTAINERD_VERSION:-$(latest containerd/containerd)}"
RUNC_VERSION="${RUNC_VERSION:-$(latest opencontainers/runc)}"
[[ "$CONTAINERD_VERSION" =~ ^v2\. ]] || { echo "Need containerd v2.x (got '$CONTAINERD_VERSION'); set CONTAINERD_VERSION=v2.x.y"; exit 1; }
[[ "$RUNC_VERSION" =~ ^v[0-9] ]] || { echo "Could not resolve runc; set RUNC_VERSION=v1.x.y"; exit 1; }
echo "    containerd ${CONTAINERD_VERSION}, runc ${RUNC_VERSION}, ${ARCH}"
curl -fsSL -o /tmp/containerd.tgz   "https://github.com/containerd/containerd/releases/download/${CONTAINERD_VERSION}/containerd-${CONTAINERD_VERSION#v}-linux-${ARCH}.tar.gz"
tar -C /usr/local -xzf /tmp/containerd.tgz
curl -fsSL -o /tmp/runc "https://github.com/opencontainers/runc/releases/download/${RUNC_VERSION}/runc.${ARCH}"
install -m 755 /tmp/runc /usr/local/sbin/runc
curl -fsSL -o /etc/systemd/system/containerd.service   "https://raw.githubusercontent.com/containerd/containerd/${CONTAINERD_VERSION}/containerd.service"
mkdir -p /etc/containerd
containerd config default >/etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
grep -q 'SystemdCgroup = true' /etc/containerd/config.toml   || { echo "Could not set SystemdCgroup = true in /etc/containerd/config.toml"; exit 1; }
systemctl daemon-reload
systemctl enable --now containerd
systemctl restart containerd

echo "==> [4/5] kubeadm, kubelet, kubectl from pkgs.k8s.io (${K8S_MINOR})"
mkdir -p /etc/apt/keyrings
chmod 755 /etc/apt/keyrings
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" \
  | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
  >/etc/apt/sources.list.d/kubernetes.list
apt-get update -y
apt-get install -y kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl

echo "==> [5/5] crictl config and kubelet node IP"
cat >/etc/crictl.yaml <<'EOF'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
EOF
if [[ -n "$NODE_IP" ]]; then
  echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" >/etc/default/kubelet
fi
systemctl enable kubelet

echo "Done. kubeadm $(kubeadm version -o short), containerd $(containerd --version | awk '{print $3}')"
