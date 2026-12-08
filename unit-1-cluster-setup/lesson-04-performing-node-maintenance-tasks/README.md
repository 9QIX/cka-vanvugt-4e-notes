# Lesson 4 · Performing Node Maintenance Tasks

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 7
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md) · [Next: Lesson 5](../lesson-05-managing-security-settings/README.md)

etcd backup/restore and kubeadm upgrades are two of the most reliable exam tasks. Both are long, procedural and unforgiving of a typo, so practise them until they are boring.

## 🧭 Context: where this lesson fits

- **Problem it solves:** a running cluster needs care: you need to see how busy it is, protect its data, keep it on a supported version and survive the loss of a control-plane node.
- **Builds on:** [Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) created the etcd certificates and the `kubeadm-config` ConfigMap that backup and upgrade use. [Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md) taught static pods, `crictl` and `drain`, which the restore and upgrade procedures rely on.
- **Leads to:** [Lesson 5](../lesson-05-managing-security-settings/README.md) secures the API server you just made highly available. Lesson 6 (Unit 2) uses metrics-server for the HorizontalPodAutoscaler. Unit 5 troubleshooting uses `kubectl top` and etcd checks.
- **Exam angle:** "back up etcd to /opt/x.db using these certificates", "restore etcd from /opt/y.db", "upgrade the control plane and node w1 to 1.x.y", "which pod uses the most CPU" (`kubectl top`). HA setup is understood, rarely built.

```mermaid
flowchart LR
  OBS["4.1 observe:<br/>metrics-server, k top"] --> PROT["4.2-4.3 protect:<br/>etcd snapshot and restore"]
  PROT --> UPG["4.4-4.5 update:<br/>kubeadm upgrade, one minor"]
  UPG --> HA["4.6-4.7 survive failure:<br/>HA control plane"]
  PROT -.->|"take a snapshot<br/>before every upgrade"| UPG
```

## 🎯 Learning objectives

- Install metrics-server and read resource usage with `kubectl top`.
- Back up etcd with `etcdctl snapshot save` using the kubeadm certificates.
- Restore an etcd snapshot and point the cluster at the restored data.
- Upgrade a kubeadm cluster by one minor version, control plane first, then workers.
- Compare stacked and external etcd HA topologies and explain the load balancer's role.

## 📚 Notes

### 4.1 Using Metrics Server to Monitor Node and Pod Performance

**What it is.** metrics-server is a small cluster add-on that collects current CPU and memory usage of every node and pod and serves it through the **Metrics API** (`metrics.k8s.io`). `kubectl top` and the HorizontalPodAutoscaler read from it.

**Why it exists.** The kubelet already measures container usage, but each kubelet only knows its own node. metrics-server gathers those numbers in one place and exposes them as a standard API, so tools do not have to talk to every node.

`kubectl top` needs **metrics-server**, which is not part of vanilla Kubernetes. It lives in the `kubernetes-sigs` GitHub org (SIG = special interest group, a working group of the Kubernetes project); remember that name and copy the install command from the project's README.

**How the pipeline works.**

```mermaid
flowchart LR
  C["containers"] -->|"cgroup stats"| KL["kubelet on each node<br/>resource metrics endpoint :10250"]
  KL -->|"scraped about every 15s"| MS["metrics-server pod"]
  MS -->|"registered as APIService<br/>v1beta1.metrics.k8s.io"| API["kube-apiserver<br/>aggregation layer"]
  API --> TOP["kubectl top"]
  API --> HPA["HorizontalPodAutoscaler"]
```

- The API server does not store these metrics. It proxies `metrics.k8s.io` requests to the metrics-server pod (this is called API **aggregation**).
- metrics-server keeps only the latest values in memory. It is not a monitoring system: no history, no graphs, no alerts. For that you use Prometheus or similar.
- It connects to every kubelet on port 10250 over TLS. That is where the lab certificate problem comes from.

```bash
k top nodes                     # "Metrics API not available" = not installed
k apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
k -n kube-system get pods -l k8s-app=metrics-server     # Running but 0/1 Ready?
k -n kube-system logs deploy/metrics-server             # "x509: cannot validate certificate"
k -n kube-system edit deploy metrics-server             # add to container args:
#   - --kubelet-insecure-tls
k top nodes
k top pods -A --sort-by=memory
```

Lab clusters need `--kubelet-insecure-tls` because kubelet serving certificates are self-signed. This repo's [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh) does the patch for you. metrics-server also feeds the HorizontalPodAutoscaler (Lesson 6).

| | metrics-server | Full monitoring (Prometheus and similar) |
|---|---|---|
| Data | CPU and memory, now | any metric, with history |
| Storage | memory only | time-series database |
| Used by | `kubectl top`, HPA, VPA | dashboards, alerts, capacity planning |
| Part of the CKA | yes | no |

> 💡 The install manifest also creates a ServiceAccount, ClusterRoles and bindings: metrics-server needs RBAC permission to read node stats (Lesson 5 explains RBAC). After editing the Deployment, the new pod can take a minute to become Ready; check its logs.

### 4.2 Backing Up the etcd

**What it is.** etcd is a distributed, consistent **key-value store**. It holds every object in the cluster: every Deployment, Secret, ConfigMap, node, lease. Lose it and the cluster is empty. Running containers keep going for a while, but the control plane has no memory of them.

**How data is stored.** The API server writes each object under a key that follows its resource path, for example `/registry/deployments/default/web` or `/registry/secrets/kube-system/bootstrap-token-abcdef`. Values are stored in a compact binary form (protobuf), so they are not meant to be read by hand. Every write increases a global **revision** number, which is what lets clients *watch* for changes since a given revision.

```mermaid
flowchart LR
  K["kubectl create deploy web"] --> API["kube-apiserver<br/>only etcd client"]
  API -->|"key /registry/deployments/default/web"| E[("etcd")]
  E --> D["data dir /var/lib/etcd<br/>member/snap + member/wal"]
  E -->|"etcdctl snapshot save"| S["snapshot file<br/>one consistent point in time"]
```

**Why a snapshot.** You cannot just copy `/var/lib/etcd` while etcd is writing to it: you might catch it halfway. `etcdctl snapshot save` asks the running etcd for a consistent copy of the whole keyspace at one revision and writes it to one file.

**How etcdctl authenticates.** etcd only accepts clients with a certificate signed by the **etcd CA** (a separate CA from the cluster CA, in `/etc/kubernetes/pki/etcd/`). So you pass three files: the CA to verify the server, and a certificate + key that prove who you are.

Find the connection details in the static pod manifest, do not guess them:

```bash
sudo grep -E 'listen-client|cert-file|key-file|trusted-ca' /etc/kubernetes/manifests/etcd.yaml
ps aux | grep etcd                  # same flags, seen on the running process
sudo ls /etc/kubernetes/pki/etcd/   # ca.crt, server.crt, server.key, peer.*, healthcheck-client.*
etcdctl --help | grep snapshot      # confirms a v3 etcdctl with "snapshot save"
```

| etcdctl flag | kubeadm value |
|---|---|
| `--endpoints` | `https://127.0.0.1:2379` |
| `--cacert` | `/etc/kubernetes/pki/etcd/ca.crt` |
| `--cert` | `/etc/kubernetes/pki/etcd/server.crt` |
| `--key` | `/etc/kubernetes/pki/etcd/server.key` |

| File in `pki/etcd/` | Used for |
|---|---|
| `ca.crt` / `ca.key` | the etcd CA that signs all etcd certificates |
| `server.crt` / `.key` | etcd's own identity on port 2379 (also accepted as a client cert by kubeadm's etcd, so the exam uses it) |
| `peer.crt` / `.key` | traffic between etcd members on port 2380 |
| `healthcheck-client.crt` / `.key` | the client cert the etcd liveness probe uses |

```bash
# test the connection first
sudo etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  get / --prefix --keys-only | head

# back up: same flags, different subcommand
sudo etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /opt/etcd-backup.db

ls -l /opt/etcd-backup.db                                            # a few MB on a fresh cluster
sudo etcdutl snapshot status /opt/etcd-backup.db --write-out=table   # keys, size, revision
sudo cp /opt/etcd-backup.db /opt/etcd-backup.db.copy                 # a backup of the backup
```

What this proves: `get / --prefix --keys-only` printing `/registry/...` keys means your endpoint and certificates are right, before you rely on them for the backup. `snapshot status` showing a key count and revision means the file is a valid snapshot.

Tools: the exam has `etcdctl`/`etcdutl` installed. In this repo run [`install-etcd-tools.sh`](../../lab-setup/scripts/install-etcd-tools.sh), which installs the version matching your cluster's etcd.

| Tool | Talks to | Use for |
|---|---|---|
| `etcdctl` | a running etcd over the network (needs certs) | `snapshot save`, `get`, `member list`, `endpoint health` |
| `etcdutl` | files on disk, offline (no certs) | `snapshot restore`, `snapshot status` |

> 💡 The snapshot contains every Secret in clear form (unless encryption at rest is configured). Store it like a password file.

### 4.3 Restoring the etcd

**What it is.** Turning a snapshot file back into a working etcd data directory, and making the cluster use it.

A restore brings the cluster back to the moment of the snapshot. Anything created later is gone. Easy way to see it: after the backup, run `k create deploy after --image=nginx --replicas=3`; after the restore, `k get deploy` no longer shows it.

**How it works.** `etcdutl snapshot restore` never touches a running etcd. It builds a brand-new data directory from the file (with fresh cluster membership metadata). Then you make the etcd static pod start on that directory instead of the old one. The kubelet does the rest.

```mermaid
sequenceDiagram
  participant Y as You on cp1
  participant U as etcdutl
  participant M as etcd.yaml manifest
  participant K as kubelet
  participant E as etcd pod
  Y->>U: snapshot restore to /var/lib/etcd-restore
  U-->>Y: new data dir with member subdirectory
  Y->>M: change hostPath of volume etcd-data
  K->>M: notices the change
  K->>E: stop old etcd, start new one on restored data
  E-->>K: running
  Note over Y: k get all shows the snapshot state<br/>after 1-2 minutes
```

Two working methods. Both use `etcdutl snapshot restore`, which works offline on the file and needs no certificates.

**Method A: restore to a new directory, repoint the manifest** (as in the Kubernetes docs, used in the lab)

```bash
sudo etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore
sudo cp /etc/kubernetes/manifests/etcd.yaml /root/etcd.yaml.bak
sudo vi /etc/kubernetes/manifests/etcd.yaml
#   volumes: - name: etcd-data
#              hostPath: path: /var/lib/etcd-restore     # only this line changes
# kubelet recreates etcd; wait 1-2 minutes
```

**Method B: stop the control plane, swap the directory** (the course's approach)

```bash
cd /etc/kubernetes/manifests
sudo mv *.yaml ..                      # kubelet stops all static pods
sudo crictl ps                         # wait until etcd and kube-apiserver are gone
sudo mv /var/lib/etcd /var/lib/etcd.old
sudo etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd
sudo ls -l /var/lib/etcd               # a "member" subdirectory = valid etcd data dir
sudo mv ../*.yaml .                    # control plane comes back on the restored data
sudo crictl ps && k get all -A
```

| | Method A: repoint | Method B: swap |
|---|---|---|
| Stops the API server explicitly? | no, the kubelet restarts etcd and the API server reconnects | yes, all static pods are moved out first |
| Edits a manifest? | yes, one `hostPath` line | no |
| Old data kept? | yes, untouched in `/var/lib/etcd` | yes, renamed to `/var/lib/etcd.old` |
| Risk | YAML typo breaks etcd | forgetting to move the manifests back |

Why stop the API server in method B? So nothing writes to etcd while you swap its data underneath it, and so that every component reconnects and re-reads state from the restored data.

| Restore pitfall | Why it bites |
|---|---|
| `--data-dir` already exists | `etcdutl` refuses to overwrite it |
| editing `--data-dir` in the command instead of the `hostPath` | the container path stays `/var/lib/etcd`; only the host side changes |
| moving the manifests to a wrong place | nothing warns you; note where you put them |
| API down > 3 min | typo in `etcd.yaml`: `sudo crictl ps -a`, `journalctl -u kubelet`, restore the `.bak` |

> 💡 After a restore, objects created after the snapshot are gone from the API, but their containers may still be running on nodes for a short while until the kubelets reconcile. Pods that existed in the snapshot but were deleted since will be recreated.

### 4.4 Performing Cluster Node Upgrades

**What it is.** Moving the cluster to a newer Kubernetes version with `kubeadm upgrade`, without rebuilding it.

**Why it matters.** A new minor ships about every four months and each is patched for roughly 14 months. Stay still for a year and a half and you run an unsupported, unpatched version.

Version format `1.37.2` = major.minor.patch. Upgrade **one minor at a time** (1.36 → 1.37, never 1.35 → 1.37). Control plane first. Patch releases (1.37.1 → 1.37.4) are bug and security fixes and can be applied in one step.

**Why that order: the version skew policy.** Components may run different versions for a while, but only within limits. The API server is the reference point:

```mermaid
flowchart TB
  API["kube-apiserver 1.37<br/>upgraded first, the reference"]
  API --> CMS["controller-manager, scheduler<br/>1.37 or 1.36, never newer"]
  API --> KL["kubelet, kube-proxy<br/>1.37 down to 1.34, never newer"]
  API --> KC["kubectl<br/>1.38, 1.37 or 1.36"]
```

| Component | Allowed relative to kube-apiserver |
|---|---|
| other kube-apiservers (HA) | at most 1 minor apart from each other |
| kube-controller-manager, kube-scheduler | same or 1 minor older |
| kubelet, kube-proxy | same or up to 3 minors older, never newer |
| kubectl | 1 minor newer, same, or 1 minor older |

So the control plane must go first (a kubelet newer than the API server is not supported), and the workers can follow later.

> 🔑 Exam tip: open **"Upgrading kubeadm clusters"** on kubernetes.io and copy-paste from it. It is correct and complete.

**What `kubeadm upgrade apply` does:** checks that the cluster is healthy and the jump is allowed, pulls the new images, rewrites the static pod manifests (etcd included on a stacked control plane) one by one and waits for each to come back, renews the control-plane certificates, upgrades CoreDNS and kube-proxy, and updates the stored kubeadm config. It does **not** touch the kubelet package; that is your job.

```mermaid
flowchart TB
  R["switch apt repo to next minor"] --> KA["upgrade kubeadm package"]
  KA --> PL["kubeadm upgrade plan"]
  PL --> AP["kubeadm upgrade apply v1.37.x<br/>static pods, certs, addons"]
  AP --> DR["drain cp1"]
  DR --> KL["upgrade kubelet + kubectl,<br/>daemon-reload, restart kubelet"]
  KL --> UC["uncordon cp1"]
  UC --> W["then each worker, one at a time"]
```

Control plane node:

```bash
# 1. switch the package repo to the next minor
sudo vi /etc/apt/sources.list.d/kubernetes.list          # .../v1.36/deb/ -> .../v1.37/deb/
sudo apt-get update
apt-cache madison kubeadm                                 # pick the newest 1.37.x-y.z

# 2. kubeadm first
sudo apt-mark unhold kubeadm && sudo apt-get install -y kubeadm='1.37.x-*' && sudo apt-mark hold kubeadm
kubeadm version
sudo kubeadm upgrade plan
sudo kubeadm upgrade apply v1.37.x                        # several minutes

# 3. "SUCCESS" is not the end: kubelet and kubectl are still old
k drain cp1 --ignore-daemonsets
sudo apt-mark unhold kubelet kubectl && sudo apt-get install -y kubelet='1.37.x-*' kubectl='1.37.x-*' && sudo apt-mark hold kubelet kubectl
sudo systemctl daemon-reload && sudo systemctl restart kubelet
k uncordon cp1
```

Extra control-plane nodes (HA): same, but `sudo kubeadm upgrade node` instead of `upgrade apply`.

`kubeadm upgrade apply` may take a while. On the exam you can leave it running in a second terminal and start the next task.

| Why each step | Reason |
|---|---|
| switch the repo | pkgs.k8s.io has one repo per minor; the old repo never offers the next minor |
| `apt-mark unhold` / `hold` | packages are pinned so a routine `apt upgrade` cannot upgrade Kubernetes by accident |
| `kubeadm` before the others | the new kubeadm knows how to upgrade to its own version |
| `drain` before the kubelet | restarting the kubelet on a new version should not happen under live workloads |
| `daemon-reload` | the package may ship a changed systemd unit file |

### 4.5 Performing Cluster Worker Upgrades

**What it is.** The same idea on each worker, but simpler: workers have no static control-plane pods, so `kubeadm upgrade node` only refreshes the local kubelet configuration.

Per worker, **one at a time**:

| Step | Where |
|---|---|
| switch repo to the new minor, `apt-get update` | worker |
| upgrade the `kubeadm` package | worker |
| `sudo kubeadm upgrade node` (updates the local kubelet config) | worker |
| `k drain w1 --ignore-daemonsets` | where `kubectl` works |
| upgrade `kubelet` + `kubectl`, `daemon-reload`, `restart kubelet` | worker |
| `k uncordon w1` | where `kubectl` works |

```mermaid
sequenceDiagram
  participant C as client on cp1
  participant W as worker w1
  W->>W: repo to new minor, upgrade kubeadm
  W->>W: kubeadm upgrade node
  C->>W: k drain w1 --ignore-daemonsets
  W->>W: upgrade kubelet and kubectl, restart kubelet
  C->>W: k uncordon w1
  C->>C: k get nodes shows new version for w1
  Note over C,W: only then start on w2
```

Workers may lag the control plane for a while: a kubelet can be up to **three** minor versions older than the API server, never newer. Draining two workers at once in a small cluster leaves nowhere to run pods.

> 💡 Watch the prompt: `drain` and `uncordon` run where kubectl works (usually cp1), package commands run on the worker itself. Mixing them up is the most common way to lose time here.

### 4.6 Understanding Cluster High Availability Options

**What it is.** One control-plane node = single point of failure. HA means several control-plane nodes behind one address.

**Why.** If the only control plane dies, running pods keep running, but nothing can be created, scaled, rescheduled or healed. With three control planes, one can fail (or be upgraded) while the cluster keeps working.

**How etcd decides: quorum.** etcd members use the **Raft** consensus protocol. One member is the leader; every write must be confirmed by a majority (quorum) before it counts. That is why the member count should be odd:

| etcd members | Quorum (majority) | Failures tolerated |
|---|---|---|
| 1 | 1 | 0 |
| 2 | 2 | 0 (worse than 1: two machines that can fail) |
| 3 | 2 | 1 |
| 4 | 3 | 1 (no gain over 3) |
| 5 | 3 | 2 |

Use an odd number of etcd members (3 or 5) so a majority (quorum) survives one (or two) failures. Without quorum, etcd refuses writes, and the API server can no longer change anything.

```mermaid
flowchart TB
  C[kubectl / kubelets] --> VIP[Load balancer / VIP :6443]
  VIP --> CP1[cp1<br/>apiserver + etcd]
  VIP --> CP2[cp2<br/>apiserver + etcd]
  VIP --> CP3[cp3<br/>apiserver + etcd]
```

| Topology | etcd runs | Nodes needed | Trade-off |
|---|---|---|---|
| **Stacked etcd** | on the control-plane nodes | 3+ control planes | simpler, fewer machines; losing a node loses an etcd member too |
| **External etcd** | on its own nodes | 3 control planes + 3 etcd | more machines, failures are decoupled |

```mermaid
flowchart LR
  subgraph EXT["External etcd topology"]
    LB2["LB :6443"] --> A1["cp1 apiserver"]
    LB2 --> A2["cp2 apiserver"]
    LB2 --> A3["cp3 apiserver"]
    A1 --> EC[("etcd1, etcd2, etcd3<br/>on separate hosts")]
    A2 --> EC
    A3 --> EC
  end
```

In the stacked topology (the first diagram) each API server talks to its local etcd member, and kubeadm sets this up by default. In the external topology, etcd is its own cluster that kubeadm does not manage; the API servers are pointed at it in the kubeadm config.

**The load balancer.** The load balancer is the single entry point for clients and kubelets. Every kubeconfig (admin, kubelet, controller) points at the VIP or LB name, never at one node, so a node can die without anyone reconfiguring. A common open-source pattern is **keepalived** (floats a virtual IP between nodes) plus **HAProxy** (forwards `:6443` to every API server). kube-vip is another option. Building the load balancer is Linux work and not on the exam.

```mermaid
sequenceDiagram
  participant K as kubectl
  participant V as VIP 192.168.56.100
  participant H1 as cp1 keepalived + HAProxy
  participant H2 as cp2 keepalived + HAProxy
  K->>V: request on 6443
  V->>H1: cp1 currently holds the VIP
  H1->>H1: HAProxy forwards to any healthy apiserver
  Note over H1: cp1 powers off
  H2->>H2: keepalived takes over the VIP
  K->>V: next request
  V->>H2: served by cp2
```

Lab preparation the course does before running its load-balancer script (only for your own practice):

| Step | Command |
|---|---|
| passwordless sudo for your admin user | `sudo visudo`, change the `%sudo` line to `NOPASSWD: ALL` |
| SSH keys so scripts can reach every node | `ssh-keygen`, then `ssh-copy-id <node>` for each node |
| keepalived must use your real NIC name | `ip a` to find it, then fix `interface` in `keepalived.conf` |
| VIP answers | `ping <VIP>` (before the cluster exists); `nc -zv <VIP> 6443` once the API servers run |
| LB misbehaves | `sudo systemctl restart haproxy` |

### 4.7 Setting Up a Highly Available Kubernetes Cluster

**How it differs from Lesson 2.** Two extra flags on `kubeadm init` and one extra kind of join:

| Flag | Why |
|---|---|
| `--control-plane-endpoint <VIP>:6443` | writes the shared address into every certificate and kubeconfig, instead of cp1's own IP |
| `--upload-certs` | stores the CA and other shared keys, encrypted, in the `kubeadm-certs` Secret, so new control planes can download them instead of you copying files |
| `--control-plane --certificate-key <key>` on join | tells the joining node to become a control plane and decrypt the uploaded certs with that key |

Prerequisites: 3 control-plane VMs + workers, runtime and kube tools installed, name resolution for all nodes, a working VIP/load balancer, no firewall in the way.

```bash
# first control plane
sudo kubeadm init --control-plane-endpoint 192.168.56.100:6443 --upload-certs --pod-network-cidr 10.244.0.0/16
# set up ~/.kube/config, install the CNI
# the output prints TWO join commands:
sudo kubeadm join 192.168.56.100:6443 --token ... --discovery-token-ca-cert-hash sha256:... \
  --control-plane --certificate-key ...           # on cp2, cp3
sudo kubeadm join 192.168.56.100:6443 --token ... --discovery-token-ca-cert-hash sha256:...   # on workers
```

```mermaid
flowchart TB
  I["cp1: kubeadm init<br/>--control-plane-endpoint VIP --upload-certs"] --> K["kubeconfig + CNI"]
  K --> J1["cp2, cp3: kubeadm join --control-plane<br/>--certificate-key"]
  J1 --> J2["w1, w2: kubeadm join"]
  J2 --> T["test: power off the VIP holder,<br/>k get nodes still answers"]
```

- The certificate key from `--upload-certs` expires after 2 hours. Re-upload with `sudo kubeadm init phase upload-certs --upload-certs`.
- Put a kubeconfig on every control-plane node so you still have a client when one node dies.
- Copy one `/etc/hosts` with all node names to every node, and disable firewalls (and SELinux/AppArmor enforcement if they get in the way) in the lab.
- Test: find the VIP with `ip a` on each node, `sudo poweroff` the node that holds it, and check that `k get all` / `k get nodes` still answers from another node.

> 💡 You cannot easily turn a single-node cluster into HA later if you did not use `--control-plane-endpoint` at init: the certificates name cp1's own address. Decide up front.

### Also know: certificate expiry (not in the videos, in the curriculum)

kubeadm certificates last one year (the CA lasts ten). `kubeadm upgrade apply` renews them; otherwise:

```bash
sudo kubeadm certs check-expiration
sudo kubeadm certs renew all            # then restart the control-plane static pods (move manifests out and back)
```

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k top nodes` / `k top pods -A [--sort-by=cpu\|memory]` | resource usage (needs metrics-server) |
| `k apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml` | installs metrics-server |
| `k -n kube-system get pods` / `logs deploy/metrics-server` | checks it and reads its TLS errors |
| `k -n kube-system edit deploy metrics-server` (add `--kubelet-insecure-tls`) | makes it work on a lab cluster |
| `k get apiservices \| grep metrics` | is the Metrics API registered and Available |
| `ps aux \| grep etcd` / `sudo ls /etc/kubernetes/pki/etcd` | finds the etcd endpoint and certificate files |
| `etcdctl --help` | checks the subcommands (look for `snapshot save`) |
| `sudo etcdctl --endpoints ... --cacert ... --cert ... --key ... get / --prefix --keys-only` | tests the connection |
| `sudo etcdctl ... snapshot save <file>` | takes the backup |
| `sudo etcdctl ... member list -w table` / `endpoint health` | etcd membership and health |
| `sudo etcdutl snapshot status <file> --write-out=table` | checks the backup |
| `sudo mv /etc/kubernetes/manifests/*.yaml /etc/kubernetes/` and back | stops / starts all static pods |
| `sudo crictl ps` | checks the static pods stopped / started |
| `sudo etcdutl snapshot restore <file> --data-dir <dir>` | restores into a new data directory |
| edit `hostPath.path` of volume `etcd-data` in `etcd.yaml` | points etcd at the restored data |
| `sudo vi /etc/apt/sources.list.d/kubernetes.list` | switches the package repo to the next minor |
| `sudo apt-get update` / `apt-cache madison kubeadm` | refreshes and lists available versions |
| `sudo apt-mark unhold <pkg>` / `apt-get install -y <pkg>='1.37.x-*'` / `apt-mark hold <pkg>` | upgrades one pinned package |
| `kubeadm version` | checks the new kubeadm |
| `sudo kubeadm upgrade plan` | shows target versions |
| `sudo kubeadm upgrade apply v1.37.x` | upgrades the first control plane |
| `sudo kubeadm upgrade node` | upgrades other control planes and workers |
| `k drain <node> --ignore-daemonsets` / `k uncordon <node>` | empties / returns the node |
| `sudo systemctl daemon-reload && sudo systemctl restart kubelet` | runs the new kubelet |
| `k get nodes` | shows each node's version |
| `sudo kubeadm init --control-plane-endpoint <VIP>:6443 --upload-certs` | first node of an HA cluster |
| `sudo kubeadm join ... --control-plane --certificate-key ...` | adds a control-plane node |
| `sudo kubeadm init phase upload-certs --upload-certs` | new certificate key after 2 h |
| `ip a` / `sudo poweroff` | finds the VIP / fails the node that holds it |
| `ping <VIP>` / `nc -zv <VIP> 6443` | load balancer reachability |
| `sudo systemctl restart haproxy` | restarts the load balancer |
| `sudo kubeadm certs check-expiration` / `certs renew all` | certificate lifetime / renewal |

## 📖 Key terms

| Term | Meaning |
|---|---|
| metrics-server | add-on that collects current CPU and memory usage from kubelets and serves the Metrics API |
| Metrics API | `metrics.k8s.io`, the API `kubectl top` and the HPA read |
| API aggregation | the API server forwarding a registered API group (APIService) to another service |
| kubernetes-sigs | GitHub org for Kubernetes special interest group projects, home of metrics-server |
| etcd | distributed, consistent key-value store holding all cluster state |
| Revision | etcd's global counter, increased on every write; watches resume from a revision |
| Snapshot | consistent point-in-time copy of the whole etcd keyspace in one file |
| etcdctl | network client for a running etcd (needs certificates) |
| etcdutl | offline tool for etcd files: restore and status |
| Data directory | where etcd keeps its data, `/var/lib/etcd` on kubeadm (via the `etcd-data` hostPath) |
| etcd CA | separate CA in `/etc/kubernetes/pki/etcd/` that signs all etcd certificates |
| Minor version | the middle number in 1.37.2; upgrades move one minor at a time |
| Patch version | the last number; bug and security fixes within a minor |
| Version skew policy | the allowed version differences between components |
| kubeadm upgrade plan / apply / node | show targets / upgrade the first control plane / upgrade other nodes |
| apt-mark hold | pins a package so it is not upgraded by accident |
| High availability (HA) | several control-plane nodes so one can fail without losing control |
| Stacked etcd | etcd members run on the control-plane nodes |
| External etcd | etcd runs on its own hosts, separate from the control plane |
| Raft / quorum | etcd's consensus protocol / the majority of members needed to accept a write |
| VIP | virtual IP that floats between nodes (keepalived) as the single API address |
| Control-plane endpoint | the shared VIP or DNS name all clients and nodes use for the API |
| Certificate key | key that decrypts the certificates uploaded with `--upload-certs`; valid 2 hours |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| `sudo apt install etcd-client` | install `etcdctl`/`etcdutl` matching the cluster's etcd ([`install-etcd-tools.sh`](../../lab-setup/scripts/install-etcd-tools.sh)) | the distro package is older than the cluster's etcd and may lack `etcdutl` |
| `ETCDCTL_API=3 etcdctl ...` | plain `etcdctl ...` | API v3 is the default since etcd 3.4; the variable is harmless but unnecessary |
| `etcdctl snapshot restore` and `etcdctl snapshot status` | `etcdutl snapshot restore` / `etcdutl snapshot status` | the `etcdctl` versions are deprecated; use whichever the current docs page shows |
| Upgrade demo 1.30 → 1.31 | 1.36 → 1.37 (build with `K8S_MINOR=v1.36`) | same procedure, newer versions; still switch the pkgs.k8s.io repo first |
| Calico manifest URL in the HA demo | Calico via the Tigera operator | see Lesson 2 |
| Instructor's load-balancer script | any keepalived + HAProxy (or kube-vip) setup | not exam material; this repo does not ship an HA build |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 4 lab: etcd backup and restore](lesson-4-lab-etcd-backup-and-restore.md) | course lab | 7 min |
| [Cluster upgrade: control plane and worker](extra-lab-cluster-upgrade.md) | extra practice | 15 min |

## ⚠️ Common mistakes

- Restoring into a directory but leaving the etcd manifest's `hostPath` on the old `/var/lib/etcd`.
- Running `etcdctl` without the certificate flags, or with `peer.crt` instead of `server.crt`.
- Upgrading `kubelet` **before** `kubeadm upgrade apply`, or skipping a minor version.
- Seeing "SUCCESS" after `kubeadm upgrade apply` and forgetting kubelet, kubectl and `uncordon`.
- Forgetting to switch `/etc/apt/sources.list.d/kubernetes.list` to the new minor, so `apt` finds no new version.
- Forgetting `--ignore-daemonsets` on `drain`.

## ✅ Self-check

<details><summary>Q: `kubectl top pods` says "Metrics API not available", but the metrics-server pod is Running. What is the likely cause in a lab cluster?</summary>

A: The pod is Running but not Ready, because it cannot verify the kubelets' self-signed serving certificates. Its logs show x509 errors. Add `--kubelet-insecure-tls` to its args (lab only), wait for the new pod to be Ready, and check `k get apiservices` shows the metrics API as Available.
</details>

<details><summary>Q: Why does `etcdctl snapshot save` need certificates but `etcdutl snapshot restore` does not?</summary>

A: `snapshot save` talks over the network to a running etcd, which only accepts clients with a certificate signed by the etcd CA. `snapshot restore` only reads a local file and writes a new data directory; no server is involved.
</details>

<details><summary>Q: You restored to `/var/lib/etcd-restore` with `etcdutl`, but `kubectl get deploy` still shows objects created after the backup. What did you forget?</summary>

A: To point etcd at the new directory. Change the `hostPath.path` of the `etcd-data` volume in `/etc/kubernetes/manifests/etcd.yaml` to `/var/lib/etcd-restore` and wait for the kubelet to recreate the etcd pod.
</details>

<details><summary>Q: Why must the control plane be upgraded before the workers, and how long may the workers lag?</summary>

A: The version skew policy allows a kubelet to be older than the API server (up to three minors), never newer. Upgrading a worker first would put a newer kubelet against an older API server. Workers may stay behind for a while, within that three-minor limit.
</details>

<details><summary>Q: `kubeadm upgrade apply` printed SUCCESS. `k get nodes` still shows the old version for cp1. Why?</summary>

A: `k get nodes` shows the kubelet version. `upgrade apply` upgraded the control-plane static pods but not the kubelet package. Drain cp1, upgrade the kubelet and kubectl packages, `daemon-reload`, restart the kubelet, uncordon.
</details>

<details><summary>Q: Why is a 4-member etcd cluster no better than a 3-member one?</summary>

A: Quorum for 4 is 3, so it still tolerates only one failure, but now there are more machines that can fail. Odd sizes (3, 5) give the best failure tolerance per machine.
</details>

<details><summary>Q: In a stacked HA cluster with three control planes, two nodes go down. What still works?</summary>

A: etcd has lost quorum (1 of 3), so it refuses writes and the API server cannot change anything. Running pods on the workers keep running. You need to bring a second member back to restore quorum.
</details>

<details><summary>Q: What does `--control-plane-endpoint` change, and why must you set it at init time?</summary>

A: It puts a shared address (VIP or DNS name) into the API server certificate and every kubeconfig, instead of the first node's own IP. Changing it later means reissuing certificates and kubeconfigs, so decide at init.
</details>

<details><summary>Q: What is lost if you restore a snapshot that is two hours old?</summary>

A: Every API change since: new and changed objects, deletions (deleted objects come back), scale changes. The cluster returns exactly to the snapshot's revision.
</details>

## 🔗 References

- [Operating etcd clusters for Kubernetes](https://kubernetes.io/docs/tasks/administer-cluster/configure-upgrade-etcd/): the official backup and restore procedure
- [Upgrading kubeadm clusters](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-upgrade/): the page to keep open during an upgrade task
- [Upgrading Linux nodes](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/upgrading-linux-nodes/): the worker part of the upgrade
- [Changing the Kubernetes package repository](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/change-package-repository/): switching pkgs.k8s.io to the next minor
- [Version Skew Policy](https://kubernetes.io/releases/version-skew-policy/): which component versions may be mixed
- [Options for Highly Available Topology](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/ha-topology/): stacked vs external etcd
- [Creating Highly Available Clusters with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/high-availability/): `--control-plane-endpoint`, `--upload-certs` and joins
- [Certificate Management with kubeadm](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-certs/): expiry checks and renewal
- [Resource metrics pipeline](https://kubernetes.io/docs/tasks/debug/debug-cluster/resource-metrics-pipeline/): how metrics-server and the Metrics API fit together
- [Tools for Monitoring Resources](https://kubernetes.io/docs/tasks/debug/debug-cluster/resource-usage-monitoring/): metrics-server vs full monitoring pipelines
