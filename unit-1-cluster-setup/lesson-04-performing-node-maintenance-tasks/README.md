# Lesson 4 · Performing Node Maintenance Tasks

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 7
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md) · [Next: Lesson 5](../lesson-05-managing-security-settings/README.md)

etcd backup/restore and kubeadm upgrades are two of the most reliable exam tasks. Both are long, procedural and unforgiving of a typo, so practise them until they are boring.

## 🎯 Learning objectives

- Install metrics-server and read resource usage with `kubectl top`.
- Back up etcd with `etcdctl snapshot save` using the kubeadm certificates.
- Restore an etcd snapshot and point the cluster at the restored data.
- Upgrade a kubeadm cluster by one minor version, control plane first, then workers.
- Compare stacked and external etcd HA topologies and explain the load balancer's role.

## 📚 Notes

### 4.1 Using Metrics Server to Monitor Node and Pod Performance

`kubectl top` needs **metrics-server**, which is not part of vanilla Kubernetes. It lives in the `kubernetes-sigs` GitHub org; remember that name and copy the install command from the project's README.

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

### 4.2 Backing Up the etcd

etcd holds every object in the cluster. Lose it and the cluster is empty.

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

Tools: the exam has `etcdctl`/`etcdutl` installed. In this repo run [`install-etcd-tools.sh`](../../lab-setup/scripts/install-etcd-tools.sh), which installs the version matching your cluster's etcd.

### 4.3 Restoring the etcd

A restore brings the cluster back to the moment of the snapshot. Anything created later is gone. Easy way to see it: after the backup, run `k create deploy after --image=nginx --replicas=3`; after the restore, `k get deploy` no longer shows it.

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

| Restore pitfall | Why it bites |
|---|---|
| `--data-dir` already exists | `etcdutl` refuses to overwrite it |
| editing `--data-dir` in the command instead of the `hostPath` | the container path stays `/var/lib/etcd`; only the host side changes |
| moving the manifests to a wrong place | nothing warns you; note where you put them |
| API down > 3 min | typo in `etcd.yaml`: `sudo crictl ps -a`, `journalctl -u kubelet`, restore the `.bak` |

### 4.4 Performing Cluster Node Upgrades

Version format `1.37.2` = major.minor.patch. Upgrade **one minor at a time** (1.36 → 1.37, never 1.35 → 1.37). Control plane first.

> 🔑 Exam tip: open **"Upgrading kubeadm clusters"** on kubernetes.io and copy-paste from it. It is correct and complete.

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

### 4.5 Performing Cluster Worker Upgrades

Per worker, **one at a time**:

| Step | Where |
|---|---|
| switch repo to the new minor, `apt-get update` | worker |
| upgrade the `kubeadm` package | worker |
| `sudo kubeadm upgrade node` (updates the local kubelet config) | worker |
| `k drain w1 --ignore-daemonsets` | where `kubectl` works |
| upgrade `kubelet` + `kubectl`, `daemon-reload`, `restart kubelet` | worker |
| `k uncordon w1` | where `kubectl` works |

Workers may lag the control plane for a while: a kubelet can be up to **three** minor versions older than the API server, never newer. Draining two workers at once in a small cluster leaves nowhere to run pods.

### 4.6 Understanding Cluster High Availability Options

One control-plane node = single point of failure. HA means several control-plane nodes behind one address.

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

Use an odd number of etcd members (3 or 5) so a majority (quorum) survives one (or two) failures.

The load balancer is the single entry point for clients and kubelets. A common open-source pattern is **keepalived** (floats a virtual IP between nodes) plus **HAProxy** (forwards `:6443` to every API server). kube-vip is another option. Building the load balancer is Linux work and not on the exam.

Lab preparation the course does before running its load-balancer script (only for your own practice):

| Step | Command |
|---|---|
| passwordless sudo for your admin user | `sudo visudo`, change the `%sudo` line to `NOPASSWD: ALL` |
| SSH keys so scripts can reach every node | `ssh-keygen`, then `ssh-copy-id <node>` for each node |
| keepalived must use your real NIC name | `ip a` to find it, then fix `interface` in `keepalived.conf` |
| VIP answers | `ping <VIP>` (before the cluster exists); `nc -zv <VIP> 6443` once the API servers run |
| LB misbehaves | `sudo systemctl restart haproxy` |

### 4.7 Setting Up a Highly Available Kubernetes Cluster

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

- The certificate key from `--upload-certs` expires after 2 hours. Re-upload with `sudo kubeadm init phase upload-certs --upload-certs`.
- Put a kubeconfig on every control-plane node so you still have a client when one node dies.
- Copy one `/etc/hosts` with all node names to every node, and disable firewalls (and SELinux/AppArmor enforcement if they get in the way) in the lab.
- Test: find the VIP with `ip a` on each node, `sudo poweroff` the node that holds it, and check that `k get all` / `k get nodes` still answers from another node.

### Also know: certificate expiry (not in the videos, in the curriculum)

kubeadm certificates last one year. `kubeadm upgrade apply` renews them; otherwise:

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
| `ps aux \| grep etcd` / `sudo ls /etc/kubernetes/pki/etcd` | finds the etcd endpoint and certificate files |
| `etcdctl --help` | checks the subcommands (look for `snapshot save`) |
| `sudo etcdctl --endpoints ... --cacert ... --cert ... --key ... get / --prefix --keys-only` | tests the connection |
| `sudo etcdctl ... snapshot save <file>` | takes the backup |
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
