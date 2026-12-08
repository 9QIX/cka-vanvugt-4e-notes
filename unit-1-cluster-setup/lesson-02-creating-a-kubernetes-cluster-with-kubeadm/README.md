# Lesson 2 · Creating a Kubernetes Cluster with kubeadm

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 10
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 1](../lesson-01-understanding-kubernetes-architecture/README.md) · [Next: Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md)

The exam can ask you to initialise a control plane, join a node or fix a half-built cluster. On the exam the runtime and the kube tools are already installed, so the part to master is `kubeadm init`, the kubeconfig, the CNI and `kubeadm join`.

## 🎯 Learning objectives

- List the node, network and port requirements for a kubeadm cluster.
- Prepare a node: kernel modules, sysctl settings, container runtime, kube packages.
- Initialise a control plane with `kubeadm init`, with flags or with a `v1beta4` config file.
- Configure `kubectl` access and explain the parts of a kubeconfig file.
- Install a CNI plugin and join worker nodes, including with a fresh token.

## 📚 Notes

### 2.1 Understanding Cluster Node Requirements

| Requirement | Minimum |
|---|---|
| OS | a current Linux, Ubuntu LTS is the easiest (this repo: Ubuntu 24.04) |
| CPU | 2 vCPU on control-plane nodes (kubeadm preflight checks this) |
| RAM | 2 GB per node (more is nicer) |
| Network | full connectivity between nodes, unique hostname, MAC and product_uuid |
| Software | a container runtime + `kubeadm`, `kubelet`, `kubectl` |

Why containers "just work" everywhere: the **OCI** standards define the image format and the runtime behaviour. The same image runs under Docker or Podman on a laptop and under containerd in Kubernetes.

### 2.2 Provisioning an Infrastructure for Hosting Kubernetes

- Nodes on the same network segment, no routing in between keeps the lab simple.
- DNS or `/etc/hosts` entries so nodes can reach each other by name.
- Lab size: 1 control plane + 2 workers (this repo). Production: 3 control-plane nodes for HA and at least 3 workers.

Ports to open (or simply no firewall in the lab):

| Port | Component | Node |
|---|---|---|
| 6443 | kube-apiserver | control plane |
| 2379-2380 | etcd client / peer | control plane |
| 10250 | kubelet API | all nodes |
| 10257 / 10259 | controller-manager / scheduler | control plane |
| 30000-32767 | NodePort Services | all nodes |
| 80 / 443 | Ingress / Gateway traffic | where the controller listens |

### 2.3 Installation Procedure Overview

```mermaid
flowchart LR
  A[Prepare node:<br/>modules, sysctl, swap] --> B[Install containerd]
  B --> C[Install kubeadm,<br/>kubelet, kubectl]
  C --> D[kubeadm init<br/>control plane only]
  D --> E[Copy admin.conf<br/>to ~/.kube/config]
  E --> F[Install CNI]
  F --> G[kubeadm join<br/>on workers]
  G --> H[k get nodes]
```

Steps A-C are Linux admin work and are already done on the exam. Steps D-H are fair game. This repo automates A-F in [`lab-setup/scripts`](../../lab-setup/scripts); read them so you could do each step by hand.

### 2.4 Configuring Linux Kernel Settings for Kubernetes Networking

Pod traffic crosses Linux bridges and must be forwarded between interfaces, so every node needs:

```bash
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
sudo sysctl --system          # applies now, no reboot needed
```

| Setting | Purpose |
|---|---|
| `br_netfilter` + `bridge-nf-call-iptables` | bridged pod traffic passes through iptables (Service rules) |
| `net.ipv4.ip_forward = 1` | the node routes packets between pods and interfaces; kubeadm preflight fails without it |
| `net.ipv6.conf.all.forwarding = 1` | only for IPv6 / dual-stack clusters |

The file name in `/etc/sysctl.d/` is free, it only has to end in `.conf`. Also turn swap off (`swapoff -a` + comment it out in `/etc/fstab`) unless you deliberately configure kubelet swap support.

### 2.5 Installing CRI and Tools

| Piece | What it is |
|---|---|
| Container runtime | containerd (most common), CRI-O, or Mirantis Container Runtime. Configure containerd with the **systemd cgroup driver** (`SystemdCgroup = true`). Kubernetes 1.36+ needs **containerd 2.x** (Ubuntu 24.04's apt package is 1.x, so install the release binaries) |
| `kubeadm` | installs and upgrades the cluster, always run with `sudo` |
| `kubelet` | the node agent, a systemd service |
| `kubectl` | the client |

Packages come from **pkgs.k8s.io**, one repository **per minor version**:

```bash
K8S_MINOR=v1.37
curl -fsSL https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key \
  | sudo gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
  | sudo tee /etc/apt/sources.list.d/kubernetes.list
sudo apt-get update && sudo apt-get install -y kubelet kubeadm kubectl
sudo apt-mark hold kubelet kubeadm kubectl      # no surprise upgrades

# check phase one is done (on every node)
sudo systemctl status containerd                # active (running)
kubectl version --client                        # the tools are there; no cluster yet
```

Want to practise the upgrade in Lesson 4? Build **one minor behind** (`K8S_MINOR=v1.36`).

### 2.6 Using kubeadm init

Run on the **first control-plane node only**, with `sudo`.

| Flag | Use |
|---|---|
| `--apiserver-advertise-address` | IP the API server listens on (needed on multi-NIC VMs) |
| `--pod-network-cidr` | pod network range, must match your CNI config |
| `--service-cidr` | Service network (default `10.96.0.0/12`) |
| `--control-plane-endpoint` | shared VIP/DNS name for HA (Lesson 4) |
| `--config` | read everything from a config file (2.10) |
| `--dry-run` | show what would happen, change nothing |

The main **phases** (see `kubeadm init --help`; you can run one alone with `kubeadm init phase <name>`):

| Phase | What it does |
|---|---|
| `preflight` | checks the node, pulls control-plane images |
| `certs` | creates the cluster CA and all certificates in `/etc/kubernetes/pki/` |
| `kubeconfig` | writes `admin.conf`, `controller-manager.conf`, `scheduler.conf`, ... |
| `etcd` / `control-plane` | writes the static pod manifests to `/etc/kubernetes/manifests/` |
| `kubelet-start` | writes the kubelet config and starts the kubelet |
| `upload-config` | stores the kubeadm and kubelet config as ConfigMaps |
| `upload-certs` | only with `--upload-certs`: puts the certs in a Secret so other control planes can join |
| `mark-control-plane` | adds the control-plane label and taint |
| `bootstrap-token` | creates the token that workers use to join |
| `addon` | installs CoreDNS and kube-proxy |

CoreDNS stays `Pending` until a CNI is installed. That is normal.

Failed init or join? `sudo kubeadm reset` undoes what kubeadm did (it leaves the runtime and packages alone). Then fix the cause and run init again.

### 2.7 Configuring the Kubernetes Client

```bash
mkdir -p ~/.kube
sudo cp /etc/kubernetes/admin.conf ~/.kube/config
sudo chown $(id -u):$(id -g) ~/.kube/config
# or, as root only:  export KUBECONFIG=/etc/kubernetes/admin.conf
```

A kubeconfig has three lists, and a **context** ties one entry of each together:

| Section | Holds |
|---|---|
| `clusters` | API server URL + the CA certificate that signed it |
| `users` | credentials, by default a client certificate + key signed by the cluster CA |
| `contexts` | cluster + user + default namespace, under one name |

```bash
k get all                         # quick test that the client works
less ~/.kube/config               # the raw file, keys included
k config view                     # readable, keys redacted
k config get-contexts             # * marks the current one
k config use-context <name>       # switch (exam tasks often start with this)
k config set-context --current --namespace=dev
k config set-cluster dev --server=https://10.0.0.10:6443 --certificate-authority=ca.crt
k config set-credentials anna --client-certificate=anna.crt --client-key=anna.key
k config set-context anna@dev --cluster=dev --user=anna --namespace=dev
k create ns dev                   # the context's namespace must exist before you use it
```

Every `k config` command accepts `--kubeconfig=<file>` to edit a file other than `~/.kube/config` (handy for multi-cluster setups).

Vanilla Kubernetes has no user database: whoever holds a certificate signed by the cluster CA is that user. Lesson 5 creates one.

### 2.8 Setting Up Node Networking

| Traffic | Handled by |
|---|---|
| node to node | the physical / VM network |
| container to container (same pod) | localhost inside the pod |
| pod to pod | the **CNI plugin** |
| pod to Service, external to Service | Services (kube-proxy rules) |

Kubernetes defines the **CNI** interface but ships no plugin. Feature support depends on the plugin:

| Plugin | Notes |
|---|---|
| Calico | full feature set incl. NetworkPolicy. Used in this repo (Tigera operator) |
| Cilium | eBPF-based, NetworkPolicy, popular in new clusters |
| Flannel | simple, **no NetworkPolicy** |
| Multus | meta-plugin that attaches several networks to a pod (OpenShift) |

```bash
source <(kubectl completion bash)           # tab completion for this shell (put it in ~/.bashrc)
k get pods -n kube-system                   # coredns Pending before the CNI
k describe pod -n kube-system <coredns-pod> # event: node has untolerated taint (not-ready)
# install Calico the way lab-setup/scripts/10-control-plane.sh does, then:
k get pods -n kube-system -w
```

On the exam you will either find a CNI already installed or be told where to get it. You do not need to memorise URLs.

### 2.9 Adding Nodes to the Cluster

- Set the final hostname **before** joining. The node name is fixed at join time; changing it later means removing and re-adding the node.
- Copy the `kubeadm join` line from the init output and run it with `sudo` on each worker.
- Token lost or expired (default lifetime 24 h)? Make a new one on the control plane:

```bash
kubeadm token create --print-join-command
```

New nodes show `NotReady` for up to a minute while the CNI pod starts on them.

### 2.10 Using kubeadm init with a Configuration File

Easier to repeat and to review than a long command line. Flags such as `--node-name`, `--pod-network-cidr` and `--service-dns-domain` (default `cluster.local`) all have a field in the file.

```bash
sudo hostnamectl set-hostname cp1                  # get the hostname right BEFORE init
kubeadm config print init-defaults                 # look at it on screen first
kubeadm config print init-defaults > config.yaml   # generates apiVersion kubeadm.k8s.io/v1beta4
vi config.yaml
#   localAPIEndpoint.advertiseAddress: <this node's IP>   (the default 1.2.3.4 will not work)
#   nodeRegistration.name: <this node's hostname>         (the default "node" is wrong)
#   networking.podSubnet: 10.244.0.0/16                   (add it under ClusterConfiguration)
sudo kubeadm init --config config.yaml
```

A minimal working example is in [`manifests/kubeadm-config.yaml`](manifests/kubeadm-config.yaml). Old `v1beta3` files can be converted with `kubeadm config migrate --old-config old.yaml --new-config new.yaml`.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `sudo vi /etc/sysctl.d/99-k8s.conf` + `sudo sysctl --system` | sets and applies the bridge-netfilter and IP forwarding settings |
| `sudo modprobe overlay br_netfilter` | loads the kernel modules now (`/etc/modules-load.d/k8s.conf` loads them at boot) |
| `sudo swapoff -a` | turns swap off for the running system |
| `sudo systemctl status containerd` | checks the runtime is running |
| `sudo apt-get install -y kubelet kubeadm kubectl` + `sudo apt-mark hold ...` | installs the tools and pins their version |
| `kubectl version --client` | checks kubectl is installed |
| `sudo kubeadm init` | initialises the control plane with defaults |
| `sudo kubeadm init --apiserver-advertise-address <ip> --pod-network-cidr <cidr> --service-cidr <cidr>` | init with explicit addresses |
| `sudo kubeadm init --dry-run` | shows what init would do, changes nothing |
| `sudo kubeadm init phase <phase>` | runs a single phase |
| `sudo kubeadm reset` | undoes a failed init or join |
| `mkdir -p ~/.kube; sudo cp /etc/kubernetes/admin.conf ~/.kube/config; sudo chown $(id -u):$(id -g) ~/.kube/config` | gives your user admin access |
| `export KUBECONFIG=/etc/kubernetes/admin.conf` | admin access for root, this shell only |
| `k get all` | quick client test |
| `less ~/.kube/config` / `k config view` | shows the kubeconfig, raw / redacted |
| `k config get-contexts` / `use-context <name>` | lists / switches contexts |
| `k config set-cluster <name> --server=<url> --certificate-authority=<ca.crt>` | adds a cluster entry |
| `k config set-credentials <user> --client-certificate=<crt> --client-key=<key>` | adds a user entry |
| `k config set-context <name> --cluster=<c> --namespace=<ns> --user=<u>` | adds a context |
| `k config --kubeconfig=<file> ...` | edits another kubeconfig file |
| `k create ns <name>` | creates a namespace |
| `source <(kubectl completion bash)` | enables tab completion |
| `k get pods -n kube-system [-w]` | watches system pods (CoreDNS waits for the CNI) |
| `k describe pod -n kube-system <coredns-pod>` | shows why a pod is Pending |
| `k apply -f <cni manifest>` / `k create -f tigera-operator.yaml` | installs the CNI |
| `k get nodes` | node list and status |
| `kubeadm token create --print-join-command` | prints a fresh worker join command |
| `sudo kubeadm join <cp>:6443 --token ... --discovery-token-ca-cert-hash sha256:...` | joins a worker |
| `sudo hostnamectl set-hostname <name>` | sets the hostname before init or join |
| `kubeadm config print init-defaults > config.yaml` | generates a config file to edit |
| `sudo kubeadm init --config config.yaml` | init from the config file |
| `kubeadm config migrate --old-config old.yaml --new-config new.yaml` | converts an old config to the current API version |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Any containerd that runs | **containerd 2.x** (official release binaries, as in [`00-common.sh`](../../lab-setup/scripts/00-common.sh)) | Kubernetes 1.35 was the last release to support containerd 1.x; Ubuntu 24.04's `containerd` package is 1.x |
| kubeadm config `kubeadm.k8s.io/v1beta3` | `kubeadm.k8s.io/v1beta4` (`kubeadm config migrate` converts) | `v1beta3` is deprecated since 1.31 and slated for removal |
| `pkgs.k8s.io/.../v1.31/...` repository | the repo for the minor you build, e.g. `v1.37` | pkgs.k8s.io has one repo per minor |
| Single Calico manifest from `docs.projectcalico.org` | Calico via the Tigera operator (see `10-control-plane.sh`) | the old URL is legacy; the operator is the documented install |
| Weave as a common CNI | Calico or Cilium | Weave Net is no longer maintained |
| Reboot to activate sysctl settings | `sudo sysctl --system` | applies immediately |
| Instructor's own setup scripts, Ubuntu 22.04 | this repo's [`lab-setup/`](../../lab-setup/README.md), Ubuntu 24.04 | readable, version-pinned scripts |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 2 lab: Building a Kubernetes cluster](lesson-2-lab-building-a-kubernetes-cluster.md) | course lab | first time: no limit · repeat: 20 min |

## ⚠️ Common mistakes

- Running `kubeadm init` without `sudo`, or on a worker.
- `--pod-network-cidr` that does not match the CNI's IP pool, or that overlaps the node network.
- Forgetting the CNI, then wondering why nodes stay `NotReady` and CoreDNS stays `Pending`.
- Copying the join command without `sudo`, or after the token expired.
- Leaving `advertiseAddress: 1.2.3.4` and `name: node` from `print init-defaults` in the config file.
- containerd left on the `cgroupfs` driver while the kubelet uses `systemd`: pods restart in a loop.
