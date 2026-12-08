# Lesson 2 lab · Build a 3-node cluster

> [⬅️ Lesson 2 notes](README.md)

**Task (course lab):** build a three-node Kubernetes cluster (one control plane, two workers) with all the required steps. Build it **one minor version behind** the current one, so you can practise the upgrade in Lesson 4.

**Goal:** `cp1`, `w1`, `w2` all `Ready`, built by you.

## Option 1 · The repeatable way

Follow [`lab-setup/README.md`](../../lab-setup/README.md) (Vagrant or your own VMs). For the "one minor behind" build:

```bash
K8S_MINOR=v1.36 vagrant up
```

## Option 2 · By hand (so you understand the scripts)

Three fresh Ubuntu 24.04 VMs. The repo's [`00-common.sh`](../../lab-setup/scripts/00-common.sh) does steps 1-4; here you type them.

### 1 · Every node: kernel settings and swap

```bash
sudo swapoff -a && sudo sed -ri '/\sswap\s/s/^/#/' /etc/fstab

cat <<'EOF' | sudo tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF
sudo modprobe overlay && sudo modprobe br_netfilter

cat <<'EOF' | sudo tee /etc/sysctl.d/99-k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sudo sysctl --system
```

### 2 · Every node: containerd with the systemd cgroup driver

Kubernetes 1.36+ needs **containerd 2.x**. Ubuntu 24.04's own `containerd` package is 1.x, so install the official release binaries (the same thing [`00-common.sh`](../../lab-setup/scripts/00-common.sh) does):

```bash
sudo apt-get update && sudo apt-get install -y apt-transport-https ca-certificates curl gpg jq
ARCH=$(dpkg --print-architecture)
CTRD=$(curl -fsSL https://api.github.com/repos/containerd/containerd/releases/latest | jq -r .tag_name)   # e.g. v2.4.3
RUNC=$(curl -fsSL https://api.github.com/repos/opencontainers/runc/releases/latest | jq -r .tag_name)
curl -fsSLO "https://github.com/containerd/containerd/releases/download/${CTRD}/containerd-${CTRD#v}-linux-${ARCH}.tar.gz"
sudo tar -C /usr/local -xzf "containerd-${CTRD#v}-linux-${ARCH}.tar.gz"
curl -fsSLo runc "https://github.com/opencontainers/runc/releases/download/${RUNC}/runc.${ARCH}"
sudo install -m 755 runc /usr/local/sbin/runc
sudo curl -fsSLo /etc/systemd/system/containerd.service "https://raw.githubusercontent.com/containerd/containerd/${CTRD}/containerd.service"
sudo systemctl daemon-reload
sudo mkdir -p /etc/containerd
containerd config default | sudo tee /etc/containerd/config.toml >/dev/null
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
sudo systemctl restart containerd && sudo systemctl enable containerd
sudo systemctl status containerd --no-pager
```

### 3 · Every node: kube tools from pkgs.k8s.io (one minor behind)

```bash
K8S_MINOR=v1.36        # one behind the current v1.37
sudo mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
  | sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo apt-get update && sudo apt-get install -y kubelet kubeadm kubectl
sudo apt-mark hold kubelet kubeadm kubectl
sudo systemctl enable kubelet
kubectl version --client
```

### 4 · Every node: crictl endpoint and hostname

```bash
cat <<'EOF' | sudo tee /etc/crictl.yaml
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
EOF
sudo hostnamectl set-hostname cp1     # w1 / w2 on the workers; names cannot change after join
```

### 5 · Control plane only: init

```bash
sudo kubeadm init --apiserver-advertise-address=192.168.56.11 --pod-network-cidr=10.244.0.0/16
# substitute your own control-plane IP
```

If it fails: read the error, `sudo kubeadm reset -f`, fix, run init again.

### 6 · Control plane: client

```bash
mkdir -p ~/.kube
sudo cp /etc/kubernetes/admin.conf ~/.kube/config
sudo chown $(id -u):$(id -g) ~/.kube/config
kubectl get nodes          # cp1 NotReady: no CNI yet
```

### 7 · Control plane: CNI (Calico via the Tigera operator)

Copy the two `kubectl` commands from the "Calico (Tigera operator)" block in [`10-control-plane.sh`](../../lab-setup/scripts/10-control-plane.sh) (the operator manifest, then an `Installation` with `cidr: 10.244.0.0/16`). Then:

```bash
kubectl get pods -A -w     # wait until calico-* and coredns are Running
```

### 8 · Workers: join

```bash
# on cp1
kubeadm token create --print-join-command
# on w1 and w2: paste the printed line with sudo in front
sudo kubeadm join 192.168.56.11:6443 --token <token> --discovery-token-ca-cert-hash sha256:<hash>
```

### Stretch: init from a config file

Reset the control plane (`sudo kubeadm reset -f`, also on the workers) and init again from a file:

```bash
kubeadm config print init-defaults > config.yaml     # compare with the repo's minimal file
sudo kubeadm init --config /cka-repo/unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/manifests/kubeadm-config.yaml
```

`/cka-repo` is where Vagrant mounts this repo; on your own VMs use wherever you cloned it. [`manifests/kubeadm-config.yaml`](manifests/kubeadm-config.yaml) uses `kubeadm.k8s.io/v1beta4`; edit its `advertiseAddress` first if your IP differs.

## Verify

```bash
kubectl get nodes -o wide                 # 3 x Ready, VERSION v1.36.x if you built one behind
kubectl get pods -A                        # nothing CrashLoopBackOff
kubectl -n kube-system get pods -o wide    # etcd, apiserver, scheduler, controller-manager on cp1
kubectl run smoke --image=nginx && kubectl wait --for=condition=Ready pod/smoke --timeout=90s
kubectl get pod smoke -o wide              # runs on a worker
kubectl delete pod smoke
kubectl create deploy testdeploy --image=nginx --replicas=3   # the course's final test
kubectl get pods -o wide                   # 3 pods Running, spread over w1 and w2
kubectl delete deploy testdeploy
```

## Done when

- [ ] Nodes `Ready` and a pod runs on a worker.
- [ ] The cluster is one minor behind (ready for the upgrade lab).
- [ ] You snapshotted all three VMs.
- [ ] Second time around you did it in a clean VM set without opening the scripts.
