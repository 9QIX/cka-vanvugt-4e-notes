# Lesson 3 · Managing Kubernetes Clusters

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 5
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) · [Next: Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md)

Day-two node work: look at a node's health, see its containers when the API is gone, run static pods, take a node out of service and bring a dead kubelet back. These skills feed straight into the Troubleshooting domain (30 %).

## 🎯 Learning objectives

- Check a node's health with `kubectl describe node`, `systemctl` and `journalctl`.
- Use `crictl` to list and inspect pods, containers and images on a node.
- Create and remove a static pod on a given node.
- Use `cordon`, `drain` and `uncordon` and explain what each does to running pods.
- Find and fix a stopped or disabled kubelet.

## 📚 Notes

### 3.1 Analyzing Cluster Nodes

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

### 3.2 Using crictl to Manage Node Containers

`crictl` talks to the container runtime through the CRI. It works even when the API server is down, which is exactly when you need it. You do not need Docker or Podman on a Kubernetes node.

Tell it where the runtime socket is, once, in `/etc/crictl.yaml` (this repo's setup script writes it):

```yaml
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
```

One-off alternative: `sudo crictl --runtime-endpoint unix:///run/containerd/containerd.sock ps`.

| Command | Shows |
|---|---|
| `sudo crictl ps` / `ps -a` | running / all containers |
| `sudo crictl pods` | pod sandboxes on this node |
| `sudo crictl logs <container-id>` | container logs (works without the API server) |
| `sudo crictl inspect <container-id>` | full JSON: mounts, args, state |
| `sudo crictl images` / `pull <image>` | local images / pre-pull an image |

`crictl` is for looking, not managing. It has far fewer options than Docker or Podman. `crictl --help` lists them.

### 3.3 Running Static Pods

A **static pod** is started by the kubelet straight from a file, without the API server or scheduler.

- Path: `staticPodPath` in `/var/lib/kubelet/config.yaml`, on kubeadm nodes `/etc/kubernetes/manifests`.
- The control plane itself (etcd, apiserver, scheduler, controller-manager) runs this way.
- The API shows a read-only **mirror pod** named `<pod>-<nodename>`.
- Use cases: core services, node agents that must run even when the API server is down, recovery.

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

Changing the directory on a worker: edit `staticPodPath` in `/var/lib/kubelet/config.yaml`, then `sudo systemctl restart kubelet`.

> 🔑 Never change `staticPodPath` on a control-plane node: the kubelet would stop running the control plane.

### 3.4 Managing Node State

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

### 3.5 Managing Node Services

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

It takes the control plane about 40 seconds to mark a node `NotReady`, so a stopped kubelet does not show up instantly. Pods appear as ordinary processes in `ps aux`, but manage them with `kubectl` or inspect them with `crictl`, never with `kill`.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k describe node <node> \| less` | conditions, capacity, taints, pods, events of a node |
| `k get nodes [-o wide]` | node status, `SchedulingDisabled` when cordoned |
| `k top nodes` | CPU and memory per node (needs metrics-server) |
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
