# Lesson 13 · Logging, Monitoring, and Troubleshooting

> **Unit 5** · **Exam domain:** Troubleshooting (30 %) · **Course videos:** 5
> [⬅️ Unit 5](../README.md) · [Previous: Lesson 12](../../unit-4-storage/lesson-12-auto-provisioning-storage/README.md) · [Next: Sample exams](../../unit-6-sample-exams/README.md)

Troubleshooting is the biggest exam domain and the one with the least course video. The method fits on one page; the speed comes from breaking a cluster and fixing it, again and again, under a timer. That is what [`scripts/break.sh`](scripts/break.sh) is for.

## 🎯 Learning objectives

- Check cluster, node and pod health with `kubectl get`, `describe`, `top`, `events` and `cluster-info`.
- Follow a pod from API request to running container and name the right tool for each stage.
- Read a pod's status and go straight to the evidence that explains it.
- Bring a `NotReady` node back with `systemctl`, `journalctl` and `crictl`, and fix the control plane when `kubectl` itself is down.
- Trace an unreachable application through Ingress, Service, endpoints and pod labels.

## 📚 Notes

### 13.1 Monitoring Kubernetes Resources

Built-in tools first; they are all you get on the exam.

| Tool | Shows |
|---|---|
| `k get <resource>` | a one-line health summary: `Running`, `Pending`, `CrashLoopBackOff`, `NotReady`... |
| `k top nodes` / `k top pods` | live CPU and memory, **only** if metrics-server runs (lab: [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh)) |
| `k describe node <n>` | conditions, capacity, allocated resources, pods on the node, events |
| `k get --raw='/readyz?verbose'` | the API server's own health checks |

```bash
k top nodes
k top pods -A --sort-by=memory
k top pods --containers            # per container
```

For long-term metrics and dashboards, clusters run Prometheus and Grafana. Know they exist; they are not exam material.

### 13.2 Understanding the Troubleshooting Flow

A pod passes through stages, and each stage has its own evidence:

```mermaid
flowchart LR
  A[kubectl create/apply] --> B[API server] --> C[(etcd)] --> D[Scheduler]
  D --> E[kubelet on a node] --> F[CRI: pull image] --> G[Container runs]
  B -.- T1[describe / events]
  D -.- T1
  F -.- T2[crictl images / crictl inspect]
  G -.- T3[logs / exec / debug]
```

| Stage | Goes wrong as | Tool |
|---|---|---|
| API, etcd, scheduler | `Pending`, admission errors | `k describe`, `k events` |
| kubelet and runtime | image pull, mount, sandbox errors | `sudo crictl images`, `sudo crictl ps -a`, `sudo crictl inspect <id>` |
| application | crashes, wrong output | `k logs`, `k exec -it <pod> -- sh` |

```bash
k events --for pod/<p>                          # events of one object
k get events -A --sort-by=.lastTimestamp
sudo crictl images                              # on the node: was the image pulled?
sudo crictl inspect <container-id>              # works even for a container that failed to start
```

Minimal images often lack `ps`, `ls` options and friends. Two ways in:

```bash
# 1. read the kernel's view directly
k exec -it <pod> -- sh
ls /proc                       # numeric dirs = PIDs
cat /proc/1/cmdline; echo      # the command of PID 1
cat /proc/1/status             # state and memory of PID 1

# 2. better: attach a debug container with real tools (ephemeral containers)
k debug -it <pod> --image=busybox:1.36 --target=<container>    # shares the target's process namespace
```

### 13.3 Troubleshooting Kubernetes Applications

Start at the pod: it is what actually runs your container. Order of work: `get` → `describe` → `logs` → `exec`.

Pod phases and common statuses:

| STATUS | Meaning | Look at |
|---|---|---|
| `Pending` | in etcd, not scheduled yet | `describe pod` Events (`FailedScheduling`): resources, taints, selectors, unbound PVC |
| `ContainerCreating` (stuck) | runtime, volume or CNI trouble | `describe pod` Events: image pull, mount, network |
| `ImagePullBackOff` / `ErrImagePull` | cannot fetch the image | image name or tag typo, registry, pull secret |
| `CrashLoopBackOff` | the container starts and exits; restartPolicy keeps retrying | `logs --previous`, command/args, probes, config |
| `Running` but not Ready | readiness probe failing | `describe pod`, probe settings |
| `OOMKilled` | memory limit exceeded | `describe pod` → Last State; raise the limit |
| `Succeeded` / `Completed` | ran to completion, no restart wanted | `logs` if the output is wrong |
| `Failed` / `Error` | a container exited non-zero and will not restart | `logs`, exit code in `describe` |
| `Unknown` | node unreachable, state cannot be read | the node (13.4) |

```bash
k get pods -A -o wide
k describe pod <p>                 # read the Events at the bottom first
k logs <p> [-c container] [--previous]
k get pod <p> -o yaml              # compare what you asked for with what you got
k exec -it <p> -- sh               # running, but misbehaving
```

### 13.4 Troubleshooting Cluster Nodes

Cluster-wide view:

```bash
k cluster-info                     # control plane and CoreDNS endpoints
k cluster-info dump | less         # everything, including logs: huge, grep it
k get nodes -o wide                # Ready? SchedulingDisabled?
k -n kube-system get pods          # static control-plane pods, CoreDNS, kube-proxy, CNI
k describe node <n>                # Conditions section, Taints, Events
```

| Condition | Healthy | If bad |
|---|---|---|
| `Ready` | True | kubelet, runtime or CNI problem |
| `MemoryPressure` | False | node low on memory, pods may be evicted |
| `DiskPressure` | False | disk almost full, node gets a `NoSchedule` taint |
| `PIDPressure` | False | too many processes |
| `NetworkUnavailable` | False | CNI not set up |

On the node itself:

```bash
systemctl status kubelet containerd
sudo systemctl restart kubelet
sudo journalctl -u kubelet -n 100 --no-pager
df -h ; free -m                    # disk or memory pressure
sudo crictl ps -a                  # what the runtime sees
sudo openssl x509 -in /var/lib/kubelet/pki/kubelet.crt -noout -dates    # kubelet serving cert validity
sudo kubeadm certs check-expiration                                     # control-plane certs (on cp1)
```

**Node NotReady → kubelet first, then containerd, then the network.**

**Disk pressure, the course demo in short:** fill a worker's root filesystem (`dd if=/dev/zero of=bigfile bs=1M`, then `df -h`). Pods move to other nodes, `describe node` shows `DiskPressure=True`, the taint `node.kubernetes.io/disk-pressure:NoSchedule` and eviction events. Fix the cause (`rm -f bigfile*`). The kubelet owns that taint and clears it after the pressure is gone (it waits out an eviction transition period, 5 minutes by default). Removing the taint by hand does not help: the kubelet puts it back while it still sees pressure. If it is slow to notice, restart the kubelet (`sudo systemctl restart kubelet`).

**When `kubectl` is dead: the control plane.** The control-plane components are static pods, so go below Kubernetes:

```bash
sudo crictl ps -a | grep -E 'apiserver|etcd|scheduler|controller'   # which one is crashing?
sudo crictl logs <container-id>                                      # why?
ls /etc/kubernetes/manifests/                                        # the manifests the kubelet runs
sudo journalctl -u kubelet -n 100 --no-pager                         # kubelet complaining about a manifest?
```

Fix the manifest; the kubelet recreates the pod by itself. Certificates live in `/etc/kubernetes/pki/`. Keep backups **outside** `/etc/kubernetes/manifests/`.

```mermaid
flowchart TD
  A[Something is broken] --> B{What fails?}
  B -->|A pod| P[get → describe → logs]
  B -->|A Service/Ingress| S[endpoints → selector → port → DNS]
  B -->|A node| N[describe node → systemctl kubelet/containerd → journalctl]
  B -->|The whole cluster / kubectl| C[crictl ps -a → static pod manifests → kubelet logs]
  P --> F[Fix the cause, not the symptom]
  S --> F
  N --> F
  C --> F
```

### 13.5 Fixing Application Access Problems

The chain is Ingress → Service → pods. A Service finds pods by **selector labels**; an Ingress points at a Service, and its controller sends traffic to that Service's endpoints. Most access problems are a label, port or missing controller somewhere in that chain. Test each hop from the outside in:

| Hop | Check |
|---|---|
| Name resolution | `ping`/`getent hosts myapp.example`; in a lab, an `/etc/hosts` entry pointing at the controller |
| Ingress | `k describe ingress <i>`: host, path, backend Service and port |
| Ingress controller | is one running at all? `k get pods -A \| grep -iE 'ingress\|traefik'`, `k get ingressclass` |
| Service | `k get svc`, then `curl <cluster-ip>:<port>` from a node, or a test pod |
| Endpoints | `k get endpointslices -l kubernetes.io/service-name=<svc>`; none = selector matches nothing |
| Labels and ports | `k get pods --show-labels` vs the Service selector; `port` vs `targetPort` in `k describe svc` |

```bash
k get endpointslices -l kubernetes.io/service-name=<svc>
k get pods --show-labels
k describe svc <svc>
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- --timeout=3 http://<svc>
```

In the course demo every object looked right and the Service answered on its ClusterIP: the namespace of the Ingress controller existed but held nothing. No controller, no Ingress traffic.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k get pods -A -o wide` | status and node of every pod |
| `k top nodes` / `k top pods -A --sort-by=memory` | live usage (metrics-server) |
| `k describe pod <p>` / `k describe node <n>` | details plus Events / Conditions, Taints |
| `k events --for pod/<p>` | events of one object |
| `k get events -A --sort-by=.lastTimestamp` | recent events cluster-wide |
| `k logs <p> [-c c] [--previous]` | application output, also of the crashed container |
| `k exec -it <p> -- sh` | shell in a running container |
| `cat /proc/1/cmdline`, `cat /proc/1/status` | process info without `ps` |
| `k debug -it <p> --image=busybox:1.36 --target=<c>` | debug container with tools, shares the process namespace |
| `k debug node/<n> -it --image=busybox:1.36` | shell on a node (host filesystem under `/host`) |
| `sudo crictl images` / `ps -a` / `logs <id>` / `inspect <id>` | runtime view on a node |
| `k cluster-info` / `k cluster-info dump` | control-plane endpoints / full state dump |
| `k get nodes -o wide`, `k -n kube-system get pods` | node and system pod health |
| `systemctl status kubelet containerd`, `sudo systemctl restart kubelet` | service state, restart |
| `sudo journalctl -u kubelet -n 100 --no-pager` | kubelet log |
| `df -h`, `free -m`, `dd if=/dev/zero of=bigfile bs=1M` | disk and memory checks; fill a disk in a lab |
| `sudo openssl x509 -in /var/lib/kubelet/pki/kubelet.crt -noout -dates` | kubelet serving cert dates |
| `sudo kubeadm certs check-expiration` | control-plane cert dates |
| `k get --raw='/readyz?verbose'` | API server health checks |
| `k create deploy t --image=nginx:1.26 --replicas=10` + `k get pods -o wide` | quick scheduling test across nodes |
| `k describe ingress <i>`, `k get ingressclass` | Ingress rules and controllers |
| `k get svc`, `curl <cluster-ip>` | Service reachable from a node? |
| `k get endpointslices -l kubernetes.io/service-name=<svc>` | backends behind a Service |
| `k get pods --show-labels` | compare labels with a selector |
| `k get ns`, `k get all -n <ns>` | is a controller's namespace empty? |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Read `/proc` inside a container that has no `ps` | still works, but prefer `k debug -it <pod> --image=busybox:1.36 --target=<c>` | ephemeral containers are GA and bring their own tools |
| Remove the disk-pressure taint with `kubectl edit node` | free the space, then wait or restart the kubelet; leave the taint alone | the kubelet manages `node.kubernetes.io/*` taints and re-adds them |
| `openssl x509` on `/var/lib/kubelet/pki/kubelet.crt` to check certs | also `sudo kubeadm certs check-expiration` for control-plane certs; kubelet client certs rotate automatically (`kubelet-client-current.pem`) | kubeadm clusters manage cert lifetimes for you |
| Ingress demo with the community ingress-nginx controller | this repo uses Traefik; on the exam a controller is pre-installed. Check it with `k get ingressclass` | community ingress-nginx was retired in March 2026 |
| `kubectl get endpoints` to see Service backends | `k get endpointslices -l kubernetes.io/service-name=<svc>` | the v1 Endpoints API is deprecated (1.33); `get endpoints` still works but warns |
| `kubectl exec -it pod` followed by the command | `k exec -it <pod> -- sh` | current kubectl rejects the form without `--` |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 13 lab: Troubleshooting nodes](lesson-13-lab-troubleshooting-nodes.md) | course lab | 10 min |
| [The troubleshooting method, on broken apps](extra-lab-troubleshooting-method.md) | extra practice | 15 min |
| [Break and fix drills (`break.sh`)](extra-lab-break-and-fix.md) | extra practice | 7 min each |
| [SOLUTIONS](SOLUTIONS.md) (spoilers) | after you tried | |

## ⚠️ Common mistakes

- Fixing the **symptom** (recreating the pod) instead of the cause.
- Reading `describe` from the top. **Events are at the bottom.**
- Forgetting `--previous` for a crash-looping container.
- `k top` returns an error: metrics-server is missing, not a broken cluster.
- Editing a static pod manifest in place and leaving a backup copy *inside* `/etc/kubernetes/manifests/` (the kubelet runs every file there).
- Deleting a node taint the kubelet set, instead of fixing the pressure behind it.
- Testing an Ingress before checking that an Ingress controller runs.
- Spending 15 minutes on one task. Past 7 minutes: flag it and move on.
