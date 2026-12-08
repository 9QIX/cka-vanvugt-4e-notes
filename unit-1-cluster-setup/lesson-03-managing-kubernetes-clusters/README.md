# Lesson 3 · Managing Kubernetes Clusters

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 5
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) · [Next: Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md)

Day-two node work: look at a node's health, see its containers when the API is gone, run static pods, take a node out of service and bring a dead kubelet back. These skills feed straight into the Troubleshooting domain (30 %).

## 🧭 Context: where this lesson fits

- **Problem it solves:** a cluster is only as healthy as its nodes. This lesson gives you the two views of a node (the Kubernetes view through the API, and the Linux view on the machine) and the tools for each.
- **Builds on:** [Lesson 1](../lesson-01-understanding-kubernetes-architecture/README.md) showed the layers (systemd services, then static pods, then everything else). [Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) created them. Here you inspect and manage each layer.
- **Leads to:** [Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md) drains nodes for upgrades and uses `crictl` during the etcd restore. Unit 2 (Lesson 8) adds taints, tolerations and affinity to control *where* pods land. Unit 5 troubleshooting is this lesson under time pressure.
- **Exam angle:** very common task shapes: "create a static pod named X on node Y", "node w2 is NotReady, fix it permanently", "drain w1 so it can be serviced", "find which container on this node is failing".

```mermaid
flowchart TB
  subgraph KV["Kubernetes view: from the client"]
    K1["k get / describe node"]
    K2["k cordon, drain, uncordon"]
    K3["k top nodes"]
  end
  subgraph LV["Linux view: on the node"]
    L1["systemctl, journalctl: kubelet, containerd"]
    L2["crictl: containers and pods"]
    L3["/etc/kubernetes/manifests: static pods"]
  end
  KV -->|"needs a working API server"| API["kube-apiserver"]
  LV -->|"works even when the API is down"| NODE["the node itself"]
```

## 🎯 Learning objectives

- Check a node's health with `kubectl describe node`, `systemctl` and `journalctl`.
- Use `crictl` to list and inspect pods, containers and images on a node.
- Create and remove a static pod on a given node.
- Use `cordon`, `drain` and `uncordon` and explain what each does to running pods.
- Find and fix a stopped or disabled kubelet.

## 📚 Notes

### 3.1 Analyzing Cluster Nodes

**What it is.** Checking whether a node is healthy and, if not, why. A node is a Linux machine running processes, so ordinary Linux troubleshooting applies, plus what Kubernetes reports about it.

Two views: the Kubernetes view (from where `kubectl` works) and the Linux view (on the node itself).

```bash
k get nodes -o wide
k describe node w1 | less       # read top to bottom
k top nodes                     # needs metrics-server (Lesson 4)

# on the node
systemctl status kubelet
sudo journalctl -u kubelet -n 50 --no-pager
sudo ls -lrt /var/log           # newest log files last
```

What to look for in `describe node`:

| Section | Tells you |
|---|---|
| `Taints`, `Unschedulable` | is the node cordoned or tainted |
| `Conditions` | `Ready`, `MemoryPressure`, `DiskPressure`, `PIDPressure`, `NetworkUnavailable` |
| `Capacity` / `Allocatable` | CPU, memory, max pods the node offers |
| `System Info` | OS, kernel, container runtime and kubelet version |
| `Non-terminated Pods`, `Allocated resources` | what runs there and how much is requested |
| `Events` | recent node-level events |

**How node health is reported.** The kubelet on each node sends two kinds of signal to the API server:

- a **Lease** object in the `kube-node-lease` namespace, renewed about every 10 seconds (a cheap "I am alive" heartbeat);
- the **node status** (conditions, capacity, addresses, images), updated when something changes and periodically.

The **node lifecycle controller** inside kube-controller-manager watches those signals. If the heartbeat stops for longer than its grace period (under a minute by default), it sets the `Ready` condition to `Unknown` and taints the node.

```mermaid
sequenceDiagram
  participant K as kubelet on w1
  participant A as kube-apiserver
  participant C as node lifecycle controller
  loop every ~10s
    K->>A: renew Lease w1
  end
  K->>A: update node status and conditions
  Note over K: kubelet stops
  C->>A: Lease not renewed within grace period
  C->>A: set Ready Unknown, add unreachable taint
  Note over C: after ~5 min pods are evicted<br/>and recreated elsewhere by their controllers
```

**Node conditions explained:**

| Condition | Healthy value | Unhealthy means |
|---|---|---|
| `Ready` | `True` | `False`: kubelet is up but the node cannot run pods (often: no CNI). `Unknown`: the control plane stopped hearing from the kubelet |
| `MemoryPressure` | `False` | node memory is low, kubelet may evict pods |
| `DiskPressure` | `False` | disk or image filesystem is low |
| `PIDPressure` | `False` | too many processes on the node |
| `NetworkUnavailable` | `False` | the network plugin has not configured the node (set by some CNI plugins) |

**Capacity vs allocatable.** *Capacity* is the whole machine. *Allocatable* is what is left for pods after reserving resources for the OS and Kubernetes daemons. The scheduler uses allocatable, compared against the sum of pod *requests* (shown under "Allocated resources"), not actual usage.

> 💡 Reading order when a node misbehaves: `k get nodes` (status), `k describe node` (conditions, taints, events), then on the node `systemctl status kubelet` and `journalctl -u kubelet`. Most answers are in the last 20 lines of the kubelet log.

### 3.2 Using crictl to Manage Node Containers

**What it is.** `crictl` is a command-line client for any CRI runtime. It talks to the container runtime through the CRI. It works even when the API server is down, which is exactly when you need it. You do not need Docker or Podman on a Kubernetes node.

**Why it exists.** Every pod ends up as containers on a node, but the node has no Docker. `crictl` speaks the same CRI protocol the kubelet uses, so it sees exactly what the kubelet sees: pod sandboxes, containers and images.

```mermaid
flowchart LR
  KL["kubelet"] -->|CRI gRPC| SOCK["/run/containerd/containerd.sock"]
  CC["crictl"] -->|CRI gRPC| SOCK
  SOCK --> CD["containerd"]
  CD --> RC["runc: actual containers"]
  KC["kubectl"] -->|HTTPS| API["kube-apiserver"]
  API -.->|"only via kubelet"| KL
```

Tell it where the runtime socket is, once, in `/etc/crictl.yaml` (this repo's setup script writes it):

```yaml
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
```

One-off alternative: `sudo crictl --runtime-endpoint unix:///run/containerd/containerd.sock ps`. The image endpoint defaults to the runtime endpoint if you leave it out. A different runtime (CRI-O) has a different socket path.

| Command | Shows |
|---|---|
| `sudo crictl ps` / `ps -a` | running / all containers |
| `sudo crictl pods` | pod sandboxes on this node |
| `sudo crictl logs <container-id>` | container logs (works without the API server) |
| `sudo crictl inspect <container-id>` | full JSON: mounts, args, state |
| `sudo crictl images` / `pull <image>` | local images / pre-pull an image |

`crictl` is for looking, not managing. It has far fewer options than Docker or Podman. `crictl --help` lists them.

**Pod vs container on the node.** `crictl pods` lists pod *sandboxes*: each pod has one sandbox (holding its network namespace and IP) plus its app containers. `crictl ps` lists the app containers. So a pod with two containers shows as one line in `crictl pods` and two lines in `crictl ps`.

| Tool | Talks to | Use on a node for |
|---|---|---|
| `kubectl` | API server | everything, when the API works |
| `crictl` | CRI socket | see containers, logs and images when the API is down or for a control-plane pod |
| `ctr` | containerd's own API | low-level containerd debugging, not CRI-aware by default |
| `docker` / `podman` | their own engines | not installed and not needed on a node |

> 💡 Pre-pulling images (`crictl pull`) is useful before an install on a slow link. Also: if you kill a container with `crictl`, the kubelet just starts a new one, because the desired state lives in the API (or in the static pod file).

### 3.3 Running Static Pods

**What it is.** A **static pod** is started by the kubelet straight from a file, without the API server or scheduler.

**Why it exists.** It solves a chicken-and-egg problem: the API server is itself a pod, so who starts it? The kubelet does, from a file on disk. The same mechanism lets you run any agent that must survive an API server outage.

- Path: `staticPodPath` in `/var/lib/kubelet/config.yaml`, on kubeadm nodes `/etc/kubernetes/manifests`.
- The control plane itself (etcd, apiserver, scheduler, controller-manager) runs this way.
- The API shows a read-only **mirror pod** named `<pod>-<nodename>`.
- Use cases: core services, node agents that must run even when the API server is down, recovery.

**How it works.** The kubelet watches the directory. A new file means start a pod; a changed file means recreate it; a deleted file means stop it. Once the pod runs and the API server is reachable, the kubelet also creates a **mirror pod** in the API so you can see it with `kubectl`. The mirror is only a reflection: deleting it does nothing lasting, because the kubelet recreates it from the file.

```mermaid
sequenceDiagram
  participant F as /etc/kubernetes/manifests
  participant K as kubelet on w1
  participant R as containerd
  participant A as kube-apiserver
  F->>K: new file mypod.yaml detected
  K->>R: start pod mypod
  K->>A: create mirror pod mypod-w1
  Note over A: k get pods shows mypod-w1
  A->>A: k delete pod mypod-w1
  K->>A: mirror missing, recreate it
  F->>K: file deleted
  K->>R: stop pod
  K->>A: delete mirror pod
```

**Static pod vs normal pod:**

| | Normal pod | Static pod |
|---|---|---|
| Defined in | the API (etcd) | a file on one node |
| Placed by | the scheduler | nobody: it runs on the node that has the file |
| Started by | kubelet, after the API assigns it | kubelet, directly from the file |
| Survives API server down? | keeps running, cannot be changed | keeps running, can be changed by editing the file |
| Delete with | `kubectl delete pod` | delete the file |
| Name in `kubectl get pods` | as defined | `<name>-<nodename>` (mirror pod) |
| Can use ConfigMaps, Secrets, ServiceAccounts? | yes | no, a static pod spec cannot refer to other API objects |
| Managed by a controller? | usually (Deployment, ...) | no, the kubelet itself |

```bash
# where kubectl works: generate the YAML
k run mypod --image=nginx --dry-run=client -o yaml > mypod.yaml
# on the target node: drop it in the directory
sudo cp mypod.yaml /etc/kubernetes/manifests/      # or paste with sudo vi
# back where kubectl works
k get pods -o wide                                 # mypod-w1
# remove: delete the FILE, kubectl delete only bounces the mirror pod
sudo rm /etc/kubernetes/manifests/mypod.yaml
```

What this proves: the pod appears with the `-w1` suffix and `NODE` = `w1`, without the scheduler ever being involved. The suffix cannot be avoided.

Changing the directory on a worker: edit `staticPodPath` in `/var/lib/kubelet/config.yaml`, then `sudo systemctl restart kubelet`.

> 🔑 Never change `staticPodPath` on a control-plane node: the kubelet would stop running the control plane.

> 💡 Exam tasks may give you a node where `staticPodPath` is not the default. Always check it with `grep staticPodPath /var/lib/kubelet/config.yaml` before dropping the file.

### 3.4 Managing Node State

**What it is.** Taking a node out of service for maintenance and putting it back.

**Why it exists.** Before you patch, reboot or upgrade a node, you want two things: no new pods landing there, and (often) the current pods moved somewhere safe first.

| Command | Effect on new pods | Effect on running pods |
|---|---|---|
| `k cordon w1` | not scheduled here | stay |
| `k drain w1 --ignore-daemonsets --delete-emptydir-data` | not scheduled here | evicted (controller-managed pods are recreated elsewhere) |
| `k uncordon w1` | scheduled here again | nothing moves back automatically |

- `cordon` and `drain` add the taint `node.kubernetes.io/unschedulable:NoSchedule` and show `SchedulingDisabled` in `get nodes`.
- `--ignore-daemonsets`: DaemonSet pods cannot be evicted (they would come straight back), so drain refuses without it.
- `--delete-emptydir-data`: pods with `emptyDir` volumes lose that data, so drain wants your explicit OK.
- Bare pods (no controller) block a drain; `--force` deletes them and they are gone for good.
- After `uncordon`, existing pods stay where they are. The scheduler only places **new** pods. Placement control comes in Lesson 8.

**How drain works.** `drain` = `cordon` + an **eviction** request for each pod. Eviction goes through the API and respects **PodDisruptionBudgets**, so a drain can pause if evicting a pod would take an application below its allowed minimum. The pod's controller (ReplicaSet, StatefulSet) then creates a replacement, which the scheduler puts on another node.

```mermaid
stateDiagram-v2
  [*] --> Schedulable
  Schedulable --> Cordoned: k cordon
  Schedulable --> Drained: k drain
  Cordoned --> Drained: k drain
  Cordoned --> Schedulable: k uncordon
  Drained --> Schedulable: k uncordon
  note right of Cordoned
    taint unschedulable
    old pods stay
  end note
  note right of Drained
    taint unschedulable
    pods evicted except DaemonSets
  end note
```

**Taints in one paragraph.** A taint is a mark on a node that repels pods which do not have a matching toleration. You meet three kinds in this unit: the control-plane taint kubeadm sets, the `unschedulable` taint cordon sets, and the automatic ones the control plane sets when a node is unhealthy (`not-ready`, `unreachable`, `memory-pressure`, ...). Lesson 8 covers how to write tolerations.

> 💡 The demo to remember: cordon w2, create a Deployment with 10 replicas (all land on w1), uncordon w2. Nothing moves. The scheduler decides once, at creation time.

### 3.5 Managing Node Services

**What it is.** The container runtime (containerd) and the kubelet are systemd services, managed with `systemctl`. Everything else on the node depends on them.

The runtime and the kubelet are systemd services. A node `NotReady` that is not cordoned usually means a kubelet problem.

```bash
# simulate the failure on w1:  sudo systemctl stop kubelet
k get nodes                 # w1 turns NotReady after a short delay
k describe node w1          # Conditions: Unknown, "Kubelet stopped posting node status"
                            # Taint: node.kubernetes.io/unreachable
# on w1
ps aux | grep -e kubelet -e containerd
systemctl status kubelet    # look at BOTH "active" and "enabled"
sudo systemctl enable --now kubelet     # start it and make it survive a reboot
sudo journalctl -u kubelet -f           # if it keeps failing, read why
```

It takes the control plane under a minute (the controller-manager's node-monitor grace period) to mark a node `NotReady`, so a stopped kubelet does not show up instantly. Pods appear as ordinary processes in `ps aux`, but manage them with `kubectl` or inspect them with `crictl`, never with `kill`.

**Active vs enabled.** Two separate switches, and exam scenarios like to break both:

| State | Meaning | Fix |
|---|---|---|
| `inactive (dead)`, `enabled` | stopped now, will start at boot | `systemctl start kubelet` |
| `active (running)`, `disabled` | runs now, gone after a reboot | `systemctl enable kubelet` |
| `inactive`, `disabled` | stopped and will stay stopped | `systemctl enable --now kubelet` |
| `activating (auto-restart)` | crashes and restarts in a loop | read `journalctl -u kubelet`: bad config, wrong flag, cert or runtime problem |

```mermaid
flowchart TB
  S["Node NotReady"] --> C{"Cordoned?"}
  C -->|yes| U["k uncordon, if maintenance is done"]
  C -->|no| K{"systemctl status kubelet"}
  K -->|"inactive"| ST["systemctl enable --now kubelet"]
  K -->|"auto-restart loop"| J["journalctl -u kubelet:<br/>config, certs, swap, runtime"]
  K -->|"active"| R{"containerd running?"}
  R -->|no| RS["systemctl enable --now containerd"]
  R -->|yes| N["check CNI pod on node,<br/>and network to cp1:6443"]
```

**What keeps running when the kubelet stops?** The containers already running on the node keep running, because containerd still runs them. But nothing reports their health, nothing restarts them if they crash, and after the eviction timeout the control plane recreates controller-managed pods elsewhere. So you can end up with two copies for a while.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k describe node <node> \| less` | conditions, capacity, taints, pods, events of a node |
| `k get nodes [-o wide]` | node status, `SchedulingDisabled` when cordoned |
| `k top nodes` | CPU and memory per node (needs metrics-server) |
| `k get leases -n kube-node-lease` | the per-node heartbeat objects |
| `systemctl status kubelet` | is the kubelet active and enabled |
| `sudo journalctl -u kubelet [-n 50] [-f]` | kubelet logs |
| `sudo ls -lrt /var/log` | log files, most recently written last |
| `/etc/crictl.yaml` with `runtime-endpoint` / `image-endpoint` | tells crictl which runtime socket to use |
| `sudo crictl --runtime-endpoint unix:///run/containerd/containerd.sock ps -a` | one-off endpoint without the config file |
| `sudo crictl ps [-a]` | running (all) containers on the node |
| `sudo crictl pods` | pod sandboxes on the node |
| `sudo crictl inspect <id>` | JSON details of a container |
| `sudo crictl logs <id>` | container logs without the API server |
| `sudo crictl images` / `sudo crictl pull <image>` | list / pre-pull images |
| `crictl --help` | all crictl subcommands |
| `k run <name> --image=nginx --dry-run=client -o yaml > <name>.yaml` | generates pod YAML without creating it |
| `sudo vi /etc/kubernetes/manifests/<name>.yaml` | creates a static pod on that node |
| `ls /etc/kubernetes/manifests` | lists the static pods (control-plane components on cp1) |
| `grep staticPodPath /var/lib/kubelet/config.yaml` | where the kubelet looks for static pods |
| `sudo systemctl restart kubelet` | applies a kubelet config change |
| `k cordon <node>` | no new pods on the node |
| `k drain <node> --ignore-daemonsets --delete-emptydir-data` | cordon and evict pods |
| `k uncordon <node>` | schedulable again |
| `k create deploy testing --image=nginx --replicas=10` + `k get pods -o wide` | shows where the scheduler places pods |
| `sudo systemctl stop kubelet` | simulates a kubelet failure (lab only) |
| `ps aux \| grep kubelet` / `ps aux \| grep containerd` | is the process there at all |
| `sudo systemctl start kubelet` / `enable kubelet` / `enable --now kubelet` | starts / enables at boot / both |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Node condition | a status flag the kubelet reports (`Ready`, `MemoryPressure`, `DiskPressure`, `PIDPressure`, ...) |
| NotReady | `Ready` condition is `False` or `Unknown`; the node cannot take pods |
| Lease | small object in `kube-node-lease` the kubelet renews as a heartbeat |
| Node lifecycle controller | controller-manager loop that marks silent nodes Unknown, taints them and triggers eviction |
| Capacity / Allocatable | total node resources / what is left for pods after system reservations |
| crictl | CLI for any CRI runtime; inspects pods, containers and images on one node |
| Runtime endpoint | the socket crictl and the kubelet use to reach the runtime |
| Pod sandbox | the per-pod environment (network namespace, IP) that app containers join |
| Static pod | pod defined by a file in the kubelet's `staticPodPath`, started without the API server |
| staticPodPath | kubelet config setting for the static pod directory (`/etc/kubernetes/manifests` on kubeadm) |
| Mirror pod | read-only API object the kubelet creates to show a static pod; name ends in `-<nodename>` |
| Cordon | mark a node unschedulable; running pods stay |
| Drain | cordon plus evict all evictable pods |
| Uncordon | make a node schedulable again |
| Eviction | API-driven, PDB-aware removal of a pod |
| PodDisruptionBudget | limit on how many replicas of an app may be voluntarily disrupted at once |
| Taint | node marker that repels pods without a matching toleration |
| DaemonSet | controller that runs one pod per node; ignored by drain with `--ignore-daemonsets` |
| emptyDir | scratch volume on the node's disk, lost when the pod leaves the node |
| systemd unit | a Linux service; kubelet and containerd are units, with separate active and enabled states |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Fixing `/etc/crictl.yaml` by hand to `/var/run/containerd/containerd.sock` | `unix:///run/containerd/containerd.sock` (this repo's setup script writes it) | `/var/run` is a symlink to `/run`; both work, `/run` is the canonical path |
| Everything else in this lesson | no change for 1.37 | `crictl`, static pods, cordon/drain and kubelet handling behave the same |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 3 lab: Running static pods](lesson-3-lab-running-static-pods.md) | course lab | 5 min |
| [Node maintenance and crictl](extra-lab-node-maintenance-and-crictl.md) | extra practice | 10 min |

## ⚠️ Common mistakes

- Creating the static pod with `kubectl apply` instead of putting the file on the **node named in the task**.
- Trying to delete a static pod with `kubectl delete pod`. Delete the manifest file.
- Forgetting `--ignore-daemonsets` on `drain`.
- Starting the kubelet but not enabling it, so the node breaks again after a reboot.
- Draining two workers at once in a small cluster: nothing is left to run the workloads.

## ✅ Self-check

<details><summary>Q: You delete the mirror pod `mypod-w1` with kubectl. What happens and why?</summary>

A: It reappears within seconds. The mirror pod is only a reflection; the real definition is the file in w1's static pod directory. The kubelet recreates the mirror. To remove the pod, delete the file on w1.
</details>

<details><summary>Q: A node shows `Ready: Unknown` and the taint `node.kubernetes.io/unreachable`. What does Unknown tell you that False would not?</summary>

A: Unknown means the control plane has stopped hearing from the kubelet at all (no lease renewals). The likely causes are a stopped kubelet, a crashed node or a network break to port 6443. `False` means the kubelet is reporting, but says the node is not ready (for example no CNI).
</details>

<details><summary>Q: Why does `kubectl drain` refuse without `--ignore-daemonsets`?</summary>

A: DaemonSet pods are meant to run on every node and the DaemonSet controller would recreate them immediately, also ignoring the unschedulable taint. Evicting them is pointless, so drain asks you to confirm that you know they stay.
</details>

<details><summary>Q: You uncordon a node after maintenance. Why are all the pods still on the other node, and is that a problem?</summary>

A: The scheduler only places new pods; it never moves running ones. It is not an error. New pods (and pods recreated later) will use the node again. Rebalancing needs a rollout restart or extra tooling.
</details>

<details><summary>Q: The API server is down. How do you find out why its container keeps exiting?</summary>

A: On the control-plane node: `sudo crictl ps -a | grep kube-apiserver` to find the exited container, `sudo crictl logs <id>` for its output, and `journalctl -u kubelet` for errors starting it. `kubectl logs` cannot work, because it goes through the API server.
</details>

<details><summary>Q: `systemctl status kubelet` shows `active (running)` but `disabled`. Is the node fixed?</summary>

A: Only until the next reboot. Disabled means systemd will not start it at boot. Run `sudo systemctl enable kubelet` (or `enable --now`) so the fix is permanent.
</details>

<details><summary>Q: Why is allocatable smaller than capacity, and which one does the scheduler use?</summary>

A: Some CPU and memory are reserved for the OS and the Kubernetes daemons (and eviction thresholds). The scheduler compares pod requests against allocatable, never against actual usage.
</details>

<details><summary>Q: Why can a static pod not use a Secret or a ServiceAccount token?</summary>

A: The kubelet must be able to start it with no API server at all, so its spec is not allowed to depend on other API objects. That is the price of being independent of the control plane.
</details>

## 🔗 References

- [Nodes](https://kubernetes.io/docs/concepts/architecture/nodes/): node status, conditions, heartbeats and the node controller
- [Create static Pods](https://kubernetes.io/docs/tasks/configure-pod-container/static-pod/): static pod directory, mirror pods and restrictions
- [Debugging Kubernetes nodes with crictl](https://kubernetes.io/docs/tasks/debug/debug-cluster/crictl/): crictl setup and common commands
- [Safely Drain a Node](https://kubernetes.io/docs/tasks/administer-cluster/safely-drain-node/): drain, eviction and PodDisruptionBudgets
- [Taints and Tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/): the taints cordon and the node controller set
- [Troubleshooting Clusters](https://kubernetes.io/docs/tasks/debug/debug-cluster/): where to look when a node or the control plane fails
- [Reserve Compute Resources for System Daemons](https://kubernetes.io/docs/tasks/administer-cluster/reserve-compute-resources/): capacity vs allocatable
- [kubelet](https://kubernetes.io/docs/reference/command-line-tools-reference/kubelet/): kubelet reference, including the config file
