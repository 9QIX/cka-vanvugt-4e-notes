# Lesson 2 · Creating a Kubernetes Cluster with kubeadm

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 10
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 1](../lesson-01-understanding-kubernetes-architecture/README.md) · [Next: Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md)

The exam can ask you to initialise a control plane, join a node or fix a half-built cluster. On the exam the runtime and the kube tools are already installed, so the part to master is `kubeadm init`, the kubeconfig, the CNI and `kubeadm join`.

## 🧭 Context: where this lesson fits

- **Problem it solves:** [Lesson 1](../lesson-01-understanding-kubernetes-architecture/README.md) drew the components. This lesson creates them: certificates, static pods, kubeconfig files, a pod network and joined nodes.
- **What kubeadm is:** the official tool that *bootstraps* a cluster. It does not install the runtime or the packages, and it does not pick a CNI. It turns a prepared Linux machine into a control plane, and other prepared machines into nodes.
- **Builds towards:** [Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md) looks at the static pods and the kubelet that `kubeadm init` left behind. [Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md) uses `kubeadm upgrade` and the etcd certificates created here. [Lesson 5](../lesson-05-managing-security-settings/README.md) builds new users on the CA created here and explains why `admin.conf` is so powerful.
- **Exam angle:** typical tasks are "join node w2 to the cluster", "the join token expired, join it anyway", "switch to context X before you start", "fix the kubelet so the node becomes Ready". Full `kubeadm init` from scratch is possible but less common.

```mermaid
flowchart LR
  subgraph P1["Phase 1: Linux prep, every node"]
    A["kernel modules + sysctl"] --> B["containerd"] --> C["kubeadm, kubelet, kubectl"]
  end
  subgraph P2["Phase 2: cluster bootstrap"]
    D["kubeadm init on cp1"] --> E["kubeconfig for kubectl"] --> F["CNI plugin"] --> G["kubeadm join on workers"]
  end
  C --> D
  G --> H["All nodes Ready"]
```

## 🎯 Learning objectives

- List the node, network and port requirements for a kubeadm cluster.
- Prepare a node: kernel modules, sysctl settings, container runtime, kube packages.
- Initialise a control plane with `kubeadm init`, with flags or with a `v1beta4` config file.
- Configure `kubectl` access and explain the parts of a kubeconfig file.
- Install a CNI plugin and join worker nodes, including with a fresh token.

## 📚 Notes

### 2.1 Understanding Cluster Node Requirements

**What it is.** The minimum a machine needs before kubeadm will accept it. kubeadm's `preflight` phase checks most of these and refuses to continue if one fails.

| Requirement | Minimum |
|---|---|
| OS | a current Linux, Ubuntu LTS is the easiest (this repo: Ubuntu 24.04) |
| CPU | 2 vCPU on control-plane nodes (kubeadm preflight checks this) |
| RAM | 2 GB per node (more is nicer) |
| Network | full connectivity between nodes, unique hostname, MAC and product_uuid |
| Software | a container runtime + `kubeadm`, `kubelet`, `kubectl` |

The nodes can be physical machines or VMs; Kubernetes does not care. Unique MAC and product_uuid matter mostly when you clone VMs: two clones with the same IDs confuse networking and some plugins.

**Why containers "just work" everywhere.** The **OCI** (Open Container Initiative) standards define the image format and the runtime behaviour. The same image runs under Docker or Podman on a laptop and under containerd in Kubernetes. The difference is only the *manager* on top of the runtime:

```mermaid
flowchart TB
  IMG["One OCI image"]
  subgraph SA["Standalone machine"]
    DK["Docker or Podman: manager"] --> R1["container runtime"]
  end
  subgraph KC["Kubernetes cluster"]
    KB["Kubernetes via kubelet: manager"] --> R2["containerd via CRI"]
  end
  IMG --> R1
  IMG --> R2
```

| | Standalone | Kubernetes |
|---|---|---|
| Manager | Docker, Podman | kubelet + control plane |
| Runtime | runc via containerd or similar | runc via containerd or CRI-O |
| Image | OCI image | the same OCI image |
| Scope | one machine | many nodes, scheduling, self-healing |

> 💡 This is why you build and test an image on your laptop and run it unchanged in the cluster. It is also why `docker` is not needed on a node: the kubelet talks to containerd directly.

### 2.2 Provisioning an Infrastructure for Hosting Kubernetes

**What it is.** The machines and network the cluster runs on. kubeadm assumes they already exist.

- Nodes on the same network segment, no routing in between keeps the lab simple.
- DNS or `/etc/hosts` entries so nodes can reach each other by name.
- Lab size: 1 control plane + 2 workers (this repo). Production: 3 control-plane nodes for HA and at least 3 workers.
- In production, an **external load balancer** usually sends user traffic to the cluster, and public DNS points at it. The lab does without; Unit 3 covers how traffic gets in.

**Why the ports matter.** Every arrow in the Lesson 1 diagram is a TCP connection. A firewall that blocks one of these ports breaks one specific arrow, and the symptom tells you which.

Ports to open (or simply no firewall in the lab):

| Port | Component | Node |
|---|---|---|
| 6443 | kube-apiserver | control plane |
| 2379-2380 | etcd client / peer | control plane |
| 10250 | kubelet API | all nodes |
| 10257 / 10259 | controller-manager / scheduler | control plane |
| 10256 | kube-proxy health check | all nodes |
| 30000-32767 | NodePort Services | all nodes |
| 80 / 443 | Ingress / Gateway traffic | where the controller listens |

```mermaid
flowchart LR
  ADM["kubectl user"] -->|6443| API["kube-apiserver"]
  KL["kubelet on any node"] -->|6443| API
  API -->|2379| ETCD["etcd"]
  ETCD2["other etcd members"] <-->|2380| ETCD
  API -->|10250| KL
  USR["external user"] -->|"30000-32767 or 80/443"| NODE["any node"]
```

| Blocked port | Symptom |
|---|---|
| 6443 | `kubectl` times out; workers cannot join or go NotReady |
| 10250 | `kubectl logs` and `kubectl exec` fail, metrics-server cannot scrape |
| 2379 | API server crashes in a loop (it cannot reach its database) |
| 2380 | etcd members in an HA cluster cannot form a quorum |

### 2.3 Installation Procedure Overview

**The big picture.** Two halves. The first half is plain Linux admin work and is pre-done on the exam. The second half is Kubernetes and is fair game. `kubeadm init` prints the next steps when it finishes, so read its output instead of scrolling past it.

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

| Step | Where | Who must be root |
|---|---|---|
| A-C prepare | every node | yes |
| D `kubeadm init` | first control plane only | yes |
| E kubeconfig | wherever you run kubectl | copying `admin.conf` needs sudo |
| F CNI | once, from the client | no (it is a `kubectl apply`) |
| G `kubeadm join` | each worker | yes |
| H verify | client | no |

### 2.4 Configuring Linux Kernel Settings for Kubernetes Networking

**What it is.** Two kernel modules and three sysctl values that the network agent relies on.

**Why it is needed.** Pods on a node are connected to a virtual **bridge** (or similar virtual interfaces). By default, Linux does not run bridged traffic through its iptables/nftables firewall, so the Service rules kube-proxy writes would be skipped. And by default Linux does not forward packets between interfaces, so a packet arriving for a pod on another node would be dropped.

```mermaid
flowchart LR
  P1["pod A"] --> BR["virtual bridge on node"]
  BR -->|"br_netfilter + bridge-nf-call-iptables"| FW["iptables or nftables:<br/>kube-proxy Service rules"]
  FW -->|"ip_forward = 1"| NIC["node NIC"]
  NIC --> N2["pod B on another node"]
```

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
| `overlay` module | the overlay filesystem containerd uses to stack image layers |
| `br_netfilter` + `bridge-nf-call-iptables` | bridged pod traffic passes through iptables (Service rules) |
| `net.ipv4.ip_forward = 1` | the node routes packets between pods and interfaces; kubeadm preflight fails without it |
| `net.ipv6.conf.all.forwarding = 1` | only for IPv6 / dual-stack clusters |

The file name in `/etc/sysctl.d/` is free, it only has to end in `.conf`. Also turn swap off (`swapoff -a` + comment it out in `/etc/fstab`) unless you deliberately configure kubelet swap support.

> 💡 What this proves: `sysctl net.ipv4.ip_forward` should print `= 1`. If a node joins but its pods cannot reach pods elsewhere, check this first.

### 2.5 Installing CRI and Tools

**What it is.** The runtime (CRI) runs containers. The three tools each have a different job, and only one of them is a service:

| Piece | What it is |
|---|---|
| Container runtime | containerd (most common), CRI-O, or Mirantis Container Runtime. Configure containerd with the **systemd cgroup driver** (`SystemdCgroup = true`). Kubernetes 1.36+ needs **containerd 2.x** (Ubuntu 24.04's apt package is 1.x, so install the release binaries) |
| `kubeadm` | installs and upgrades the cluster, always run with `sudo` |
| `kubelet` | the node agent, a systemd service |
| `kubectl` | the client |

**Why the cgroup driver matters.** cgroups are how Linux limits a process's CPU and memory. Both the kubelet and containerd create cgroups. If they use different drivers (one `systemd`, one `cgroupfs`), two managers fight over the same resources and pods restart randomly. kubeadm configures the kubelet for `systemd`, so containerd must match.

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

> 💡 Right after installing, the kubelet restarts every few seconds. That is normal: it has no configuration until `kubeadm init` or `kubeadm join` writes one. Do not "fix" it.

### 2.6 Using kubeadm init

**What it is.** The command that turns one prepared node into the first control plane. Run on the **first control-plane node only**, with `sudo`.

**How it works.** kubeadm runs a fixed list of **phases**. Each phase leaves files on disk or objects in the API, so knowing the phases tells you where to look when something breaks.

| Flag | Use |
|---|---|
| `--apiserver-advertise-address` | IP the API server listens on (needed on multi-NIC VMs) |
| `--pod-network-cidr` | pod network range, must match your CNI config |
| `--service-cidr` | Service network (default `10.96.0.0/12`) |
| `--control-plane-endpoint` | shared VIP/DNS name for HA (Lesson 4) |
| `--config` | read everything from a config file (2.10) |
| `--dry-run` | show what would happen, change nothing |

Usually plain `sudo kubeadm init` with defaults is enough. Use flags (or a config file) when the node has several network interfaces, when the default pod range overlaps your LAN, or when you plan HA.

The main **phases** (see `kubeadm init --help`; you can run one alone with `kubeadm init phase <name>`), in the order current kubeadm runs them:

```mermaid
flowchart TB
  PF["preflight: checks, image pull"] --> CE["certs: CA + certs in /etc/kubernetes/pki"]
  CE --> KC["kubeconfig: admin.conf, scheduler.conf, ..."]
  KC --> ET["etcd: static pod manifest"]
  ET --> CPL["control-plane: apiserver, controller-manager,<br/>scheduler manifests"]
  CPL --> KS["kubelet-start: kubelet runs the manifests"]
  KS --> WT["wait-control-plane: API server healthy"]
  WT --> UP["upload-config / upload-certs"]
  UP --> MK["mark-control-plane: label + taint"]
  MK --> BT["bootstrap-token: join token + RBAC"]
  BT --> KF["kubelet-finalize"]
  KF --> AD["addon: CoreDNS + kube-proxy"]
```

| Phase | What it does |
|---|---|
| `preflight` | checks the node, pulls control-plane images |
| `certs` | creates the cluster CA and all certificates in `/etc/kubernetes/pki/` |
| `kubeconfig` | writes `admin.conf`, `controller-manager.conf`, `scheduler.conf`, ... |
| `etcd` / `control-plane` | writes the static pod manifests to `/etc/kubernetes/manifests/` |
| `kubelet-start` | writes the kubelet config and starts the kubelet |
| `wait-control-plane` | waits until the static pods are up and the API server answers |
| `upload-config` | stores the kubeadm and kubelet config as ConfigMaps |
| `upload-certs` | only with `--upload-certs`: puts the certs in a Secret so other control planes can join |
| `mark-control-plane` | adds the control-plane label and taint |
| `bootstrap-token` | creates the token that workers use to join |
| `kubelet-finalize` | switches the kubelet to its rotating client certificate |
| `addon` | installs CoreDNS and kube-proxy |
| `show-join-command` | prints the `kubeadm join` lines for workers and control planes |

The order makes sense once you see the dependency chain: the certificates must exist before any component can talk TLS, the manifests must exist before the kubelet can start them, and etcd must run before anything can be stored in the API (ConfigMaps, the token, the add-ons).

**What `kubeadm init` leaves behind** (worth knowing for troubleshooting):

| Path or object | Contents |
|---|---|
| `/etc/kubernetes/pki/` | `ca.crt`/`ca.key` (cluster CA), `apiserver.crt`, `etcd/` (separate etcd CA), `front-proxy-ca`, `sa.key`/`sa.pub` (ServiceAccount token signing keys) |
| `/etc/kubernetes/manifests/` | the four static pod manifests |
| `/etc/kubernetes/*.conf` | kubeconfig files: `admin.conf`, `super-admin.conf`, `kubelet.conf`, `controller-manager.conf`, `scheduler.conf` |
| `/var/lib/kubelet/config.yaml` | the kubelet's configuration |
| ConfigMaps `kubeadm-config`, `kubelet-config` in `kube-system` | the cluster settings, reused by `join` and `upgrade` |

CoreDNS stays `Pending` until a CNI is installed. That is normal.

Failed init or join? `sudo kubeadm reset` undoes what kubeadm did (it leaves the runtime and packages alone). Then fix the cause and run init again.

> 💡 `kubeadm init` ends with three instructions: set up kubeconfig, deploy a pod network, and the `kubeadm join` line. It names no CNI on purpose: the project does not favour one plugin.

### 2.7 Configuring the Kubernetes Client

**What it is.** `kubectl` needs three things to talk to a cluster: *where* the API server is, *how to trust it* (the CA certificate) and *who you are* (credentials). A **kubeconfig** file holds all three.

**Why copy `admin.conf`.** `kubeadm init` writes `/etc/kubernetes/admin.conf`, which contains a client certificate for an admin identity signed by the cluster CA. Vanilla Kubernetes has no user accounts or passwords: presenting a certificate signed by the cluster CA *is* the login. The file is readable by root only, hence `sudo cp` and `chown`.

```bash
mkdir -p ~/.kube
sudo cp /etc/kubernetes/admin.conf ~/.kube/config
sudo chown $(id -u):$(id -g) ~/.kube/config
# or, as root only:  export KUBECONFIG=/etc/kubernetes/admin.conf
```

To use kubectl from your own workstation, copy the same file there (for example with `scp`). It works from any machine that can reach port 6443.

A kubeconfig has three lists, and a **context** ties one entry of each together:

| Section | Holds |
|---|---|
| `clusters` | API server URL + the CA certificate that signed it |
| `users` | credentials, by default a client certificate + key signed by the cluster CA |
| `contexts` | cluster + user + default namespace, under one name |

```mermaid
flowchart LR
  subgraph KCF["kubeconfig file"]
    CL1["cluster: kubernetes<br/>server + CA data"]
    CL2["cluster: dev"]
    U1["user: kubernetes-admin<br/>client cert + key"]
    U2["user: anna"]
    CX1["context: kubernetes-admin@kubernetes"]
    CX2["context: anna@dev, namespace dev"]
    CUR["current-context"]
  end
  CX1 --> CL1
  CX1 --> U1
  CX2 --> CL2
  CX2 --> U2
  CUR --> CX1
```

The shape of the file (keys shortened):

```yaml
apiVersion: v1
kind: Config
clusters:
- name: kubernetes
  cluster:
    server: https://192.168.56.11:6443
    certificate-authority-data: LS0t...        # CA cert, base64
users:
- name: kubernetes-admin
  user:
    client-certificate-data: LS0t...           # who you are
    client-key-data: LS0t...                   # proof you hold the cert
contexts:
- name: kubernetes-admin@kubernetes
  context:
    cluster: kubernetes
    user: kubernetes-admin
    namespace: default                          # optional
current-context: kubernetes-admin@kubernetes
```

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

**Which kubeconfig does kubectl use?** First match wins:

```mermaid
flowchart LR
  A{"--kubeconfig flag given?"} -->|yes| F1["use that file"]
  A -->|no| B{"KUBECONFIG variable set?"}
  B -->|yes| F2["use those files, merged"]
  B -->|no| F3["use ~/.kube/config"]
```

Vanilla Kubernetes has no user database: whoever holds a certificate signed by the cluster CA is that user. Lesson 5 creates one. External identity providers (OIDC and similar) are possible but outside the CKA.

> 💡 Every exam task starts with a `kubectl config use-context ...` line. Run it every time, even if you think you are already there. Working in the wrong cluster scores zero.

> 💡 Since Kubernetes 1.29, kubeadm's `admin.conf` user is in the group `kubeadm:cluster-admins` (bound to cluster-admin through RBAC), and a separate `super-admin.conf` holds the break-glass `system:masters` identity. Use `admin.conf` day to day.

### 2.8 Setting Up Node Networking

**What it is.** Kubernetes has several kinds of traffic, each handled by a different layer:

| Traffic | Handled by |
|---|---|
| node to node | the physical / VM network |
| container to container (same pod) | localhost inside the pod |
| pod to pod | the **CNI plugin** |
| pod to Service, external to Service | Services (kube-proxy rules) |

```mermaid
flowchart TB
  EXT["external client"] -->|"Service: NodePort, LoadBalancer"| SVC["Service"]
  SVC -->|"kube-proxy rules"| PA
  subgraph N1["node 1"]
    subgraph PA["pod A"]
      C1["container 1"] <-->|localhost| C2["container 2"]
    end
  end
  subgraph N2["node 2"]
    PB["pod B"]
  end
  PA <-->|"CNI plugin: pod network"| PB
  N1 <-->|"physical or VM network"| N2
```

**Why a plugin.** Kubernetes requires that every pod can reach every other pod by IP, without NAT, across nodes. It does not say *how*. The **CNI** (Container Network Interface) is the contract: when the kubelet creates a pod sandbox, the runtime calls the CNI plugin binary (in `/opt/cni/bin`, configured by a file in `/etc/cni/net.d/`), which creates the pod's network interface and assigns its IP from the pod CIDR. The plugin's DaemonSet pod on each node also programs routes or tunnels so other nodes can reach that IP.

**How it shows up during install.** Until a CNI config exists on a node, the kubelet reports the node as `NotReady`, and the node gets the taint `node.kubernetes.io/not-ready`. CoreDNS does not tolerate that taint, so it stays `Pending`, and `describe` shows "untolerated taint". That message is the hint to install the CNI, not a scheduling bug.

Kubernetes defines the **CNI** interface but ships no plugin. Feature support depends on the plugin:

| Plugin | Notes |
|---|---|
| Calico | full feature set incl. NetworkPolicy. Used in this repo (Tigera operator) |
| Cilium | eBPF-based, NetworkPolicy, popular in new clusters |
| Flannel | simple, **no NetworkPolicy** |
| Multus | meta-plugin that attaches several networks to a pod (OpenShift) |

Features that differ between plugins: NetworkPolicy support (Unit 3), IPv6 and dual-stack, encryption, and observability.

```bash
source <(kubectl completion bash)           # tab completion for this shell (put it in ~/.bashrc)
k get pods -n kube-system                   # coredns Pending before the CNI
k describe pod -n kube-system <coredns-pod> # event: node has untolerated taint (not-ready)
# install Calico the way lab-setup/scripts/10-control-plane.sh does, then:
k get pods -n kube-system -w
```

On the exam you will either find a CNI already installed or be told where to get it. You do not need to memorise URLs.

### 2.9 Adding Nodes to the Cluster

**What it is.** `kubeadm join` turns a prepared machine into a node of an existing cluster.

- Set the final hostname **before** joining. The node name is fixed at join time; changing it later means removing and re-adding the node.
- Copy the `kubeadm join` line from the init output and run it with `sudo` on each worker.
- Token lost or expired (default lifetime 24 h)? Make a new one on the control plane:

```bash
kubeadm token create --print-join-command
```

New nodes show `NotReady` for up to a minute while the CNI pod starts on them.

**How it works: two-way trust.** The join line has two secrets, and each solves a different problem:

| Part | Example | Protects against | How |
|---|---|---|---|
| `--token` | `abcdef.0123456789abcdef` | a random machine joining your cluster | the API server accepts the token as a temporary identity in the group `system:bootstrappers` |
| `--discovery-token-ca-cert-hash` | `sha256:1a2b...` | your node joining a fake control plane | the node checks that the cluster's CA public key matches this hash before trusting it |

```mermaid
sequenceDiagram
  participant W as w1: kubeadm join
  participant A as kube-apiserver on cp1
  participant C as controller-manager
  W->>A: fetch cluster-info from kube-public
  A-->>W: CA cert, signed with the token
  W->>W: verify signature and CA hash
  W->>A: CSR for kubelet client cert, using bootstrap token
  C->>A: auto-approve and sign CSR
  A-->>W: signed kubelet certificate
  W->>W: write kubelet.conf, start kubelet
  W->>A: register Node w1
```

After the join, the token is no longer used: the kubelet authenticates with its own certificate (`/etc/kubernetes/kubelet.conf`), which it renews automatically. The token is stored as a Secret named `bootstrap-token-<id>` in `kube-system`.

```bash
kubeadm token list                                  # existing tokens and their expiry
# compute the CA hash by hand (what --print-join-command does for you)
openssl x509 -pubkey -in /etc/kubernetes/pki/ca.crt \
  | openssl rsa -pubin -outform der 2>/dev/null \
  | openssl dgst -sha256 -hex | sed 's/^.* //'
```

| Join type | Extra flags | Needs |
|---|---|---|
| worker | none | token + CA hash |
| extra control plane | `--control-plane --certificate-key <key>` | init with `--control-plane-endpoint` and `--upload-certs` (Lesson 4) |

> 💡 `kubeadm token create --print-join-command` is the one command to remember. It makes a new token and prints the full line, hash included.

### 2.10 Using kubeadm init with a Configuration File

**What it is.** A YAML file that replaces the flags of `kubeadm init`. Easier to repeat and to review than a long command line. Flags such as `--node-name`, `--pod-network-cidr` and `--service-dns-domain` (default `cluster.local`) all have a field in the file.

**How it is structured.** One file, several documents separated by `---`. Each document has its own `kind`:

| kind | Scope | Typical fields |
|---|---|---|
| `InitConfiguration` | this node, this run only | `localAPIEndpoint.advertiseAddress`, `nodeRegistration.name`, `criSocket`, bootstrap tokens |
| `ClusterConfiguration` | the whole cluster, stored in the `kubeadm-config` ConfigMap | `networking.podSubnet`, `serviceSubnet`, `dnsDomain`, `controlPlaneEndpoint`, `kubernetesVersion` |
| `KubeletConfiguration` | kubelet settings for every node | `cgroupDriver`, eviction thresholds |
| `KubeProxyConfiguration` | kube-proxy settings | `mode` |

```mermaid
flowchart LR
  G["kubeadm config print init-defaults"] --> E["edit: advertiseAddress,<br/>node name, podSubnet"]
  E --> I["kubeadm init --config config.yaml"]
  I --> CM["ClusterConfiguration saved<br/>as ConfigMap kubeadm-config"]
  CM --> J["reused by join and upgrade"]
```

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
| `kubeadm token list` | lists bootstrap tokens and when they expire |
| `sudo kubeadm join <cp>:6443 --token ... --discovery-token-ca-cert-hash sha256:...` | joins a worker |
| `sudo hostnamectl set-hostname <name>` | sets the hostname before init or join |
| `kubeadm config print init-defaults > config.yaml` | generates a config file to edit |
| `sudo kubeadm init --config config.yaml` | init from the config file |
| `kubeadm config migrate --old-config old.yaml --new-config new.yaml` | converts an old config to the current API version |

## 📖 Key terms

| Term | Meaning |
|---|---|
| kubeadm | official tool that bootstraps and upgrades a cluster; does not install packages or a CNI |
| OCI | Open Container Initiative: standard image and runtime formats, so one image runs anywhere |
| containerd | the container runtime used in this repo, reached by the kubelet through the CRI |
| cgroup driver | how cgroups are managed (`systemd` or `cgroupfs`); kubelet and runtime must match |
| br_netfilter | kernel module that lets bridged pod traffic pass through iptables |
| ip_forward | sysctl that lets the node route packets between interfaces |
| pkgs.k8s.io | the official package repository, one repo per Kubernetes minor version |
| Preflight | the first init or join phase: checks the node before changing anything |
| Cluster CA | the certificate authority in `/etc/kubernetes/pki/ca.crt` that signs every cluster certificate |
| admin.conf | kubeconfig with a cluster-admin client certificate, written by `kubeadm init` |
| kubeconfig | client file with clusters, users and contexts |
| Context | named combination of cluster + user + default namespace |
| current-context | the context kubectl uses when you do not name one |
| CNI | Container Network Interface: plugin contract for pod networking |
| Pod CIDR | address range pod IPs come from (`--pod-network-cidr`, `podSubnet`) |
| Service CIDR | address range for Service ClusterIPs (default `10.96.0.0/12`) |
| Bootstrap token | short-lived token a new node uses to authenticate for the join |
| CA cert hash | SHA-256 of the cluster CA public key; lets the joining node verify the control plane |
| TLS bootstrapping | the process where a new kubelet uses a token to request its own client certificate |
| kubeadm reset | undoes what init or join changed on a node |
| InitConfiguration / ClusterConfiguration | the per-node and cluster-wide kinds in a kubeadm config file |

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
| Phase list with `kubelet-start` before `control-plane` | current order: `etcd` and `control-plane` manifests first, then `kubelet-start`, then `wait-control-plane` | check `kubeadm init --help` for the list your version runs |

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

## ✅ Self-check

<details><summary>Q: CoreDNS is Pending right after `kubeadm init` and describe says "untolerated taint". Is the cluster broken?</summary>

A: No. No CNI is installed yet, so the node is NotReady and carries the `node.kubernetes.io/not-ready` taint. CoreDNS does not tolerate it. Install the CNI plugin and both problems go away.
</details>

<details><summary>Q: What do the token and the CA cert hash in a join command each protect against?</summary>

A: The token proves to the cluster that the joining node is allowed in (it authenticates the node for the bootstrap). The CA hash proves to the node that it is talking to the real control plane (it pins the cluster CA's public key). One protects the cluster, the other protects the node.
</details>

<details><summary>Q: Why does `cp /etc/kubernetes/admin.conf ~/.kube/config` fail without sudo, and why is that a good thing?</summary>

A: The file is readable by root only. It contains a private key for a cluster-admin identity, so anyone who can read it has full control over the cluster. Treat it like a root password.
</details>

<details><summary>Q: A kubeconfig has two clusters and two users. How does kubectl decide which to use for a command?</summary>

A: It uses the current context (or `--context`). A context names exactly one cluster, one user and optionally a default namespace. `k config use-context` changes which context is current.
</details>

<details><summary>Q: You set KUBECONFIG=/tmp/test.conf and also have ~/.kube/config. Which one does kubectl read?</summary>

A: `/tmp/test.conf`. Order of precedence: the `--kubeconfig` flag, then the `KUBECONFIG` variable, then `~/.kube/config`.
</details>

<details><summary>Q: Why must `bridge-nf-call-iptables` be 1 on every node?</summary>

A: Pod traffic travels over a Linux bridge, and without this setting bridged packets skip iptables. kube-proxy implements Services as iptables (or nftables) rules, so Service traffic between pods on the same node would bypass them and fail.
</details>

<details><summary>Q: In which order are `certs`, `etcd` and `upload-config` run, and why must it be that order?</summary>

A: `certs`, then `etcd`, then `upload-config`. etcd and the API server need their TLS certificates to start, and `upload-config` writes ConfigMaps, which need a running API server with etcd behind it.
</details>

<details><summary>Q: The kubelet on a freshly installed node keeps restarting before you ran init or join. What do you do?</summary>

A: Nothing. The kubelet has no configuration yet and restarts in a loop until `kubeadm init` or `kubeadm join` writes `/var/lib/kubelet/config.yaml` and a kubeconfig for it.
</details>

## 🔗 References

- [Creating a cluster with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/): the official walkthrough this lesson follows
- [Installing kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/): requirements, ports, swap and package repositories
- [Container Runtimes](https://kubernetes.io/docs/setup/production-environment/container-runtimes/): kernel settings, cgroup drivers and containerd configuration
- [Ports and Protocols](https://kubernetes.io/docs/reference/networking/ports-and-protocols/): the full port list per node role
- [kubeadm init](https://kubernetes.io/docs/reference/setup-tools/kubeadm/kubeadm-init/): flags and the phase list
- [kubeadm join](https://kubernetes.io/docs/reference/setup-tools/kubeadm/kubeadm-join/): discovery, tokens and the CA hash
- [kubeadm Configuration (v1beta4)](https://kubernetes.io/docs/reference/config-api/kubeadm-config.v1beta4/): every field of the config file
- [Organizing Cluster Access Using kubeconfig Files](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/): clusters, users, contexts and merge rules
- [Configure Access to Multiple Clusters](https://kubernetes.io/docs/tasks/access-application-cluster/configure-access-multiple-clusters/): `kubectl config set-*` worked example
- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the Kubernetes network model and CNI
- [PKI certificates and requirements](https://kubernetes.io/docs/setup/best-practices/certificates/): which certificate lives where
