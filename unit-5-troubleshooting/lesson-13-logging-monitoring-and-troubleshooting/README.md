# Lesson 13 · Logging, Monitoring, and Troubleshooting

> **Unit 5** · **Exam domain:** Troubleshooting (30 %) · **Course videos:** 5
> [⬅️ Unit 5](../README.md) · [Previous: Lesson 12](../../unit-4-storage/lesson-12-auto-provisioning-storage/README.md) · [Next: Sample exams](../../unit-6-sample-exams/README.md)

Troubleshooting is the biggest exam domain and the one with the least course video. The method fits on one page; the speed comes from breaking a cluster and fixing it, again and again, under a timer. That is what [`scripts/break.sh`](scripts/break.sh) is for.

## 🧭 Context: where this lesson fits

- **The problem:** every other lesson assumes things work. Here you learn to find out *where* in the chain something broke, using the evidence each component leaves behind, instead of guessing or recreating objects until it works.
- **It reuses everything:** the components and their order ([lesson 1](../../unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md)), `crictl`, static pods and node services ([lesson 3](../../unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/README.md)), metrics-server ([lesson 4](../../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md)), scheduling and taints ([lesson 8](../../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md)), Services, Ingress and DNS ([lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md), [lesson 10](../../unit-3-networking/lesson-10-managing-networking/README.md)) and PVCs ([lesson 11](../../unit-4-storage/lesson-11-managing-storage/README.md)).
- **Exam domain (30 %):** troubleshoot clusters and nodes, troubleshoot cluster components, monitor cluster and application resource usage, manage and evaluate container output streams, troubleshoot services and networking.
- **Typical task shapes:** "node w2 is NotReady, fix it permanently", "the pod in namespace x does not start, fix it", "the Service returns nothing, fix it", "write the pod using the most CPU to a file", "kubectl cannot reach the API server, repair the control plane".

```mermaid
flowchart TD
  S["Symptom"] --> L{"Which layer?"}
  L -->|"kubectl itself fails"| CP["Control plane: crictl, static pod manifests, kubelet log"]
  L -->|"node NotReady or pressure"| N["Node: conditions, kubelet, containerd, disk, certs"]
  L -->|"pod not Running or not Ready"| P["Workload: get, describe, events, logs, exec"]
  L -->|"pod fine, app unreachable"| A["Access: DNS, Ingress, Service, endpoints, labels, ports"]
  CP --> Fix["Fix the cause, verify"]
  N --> Fix
  P --> Fix
  A --> Fix
```

## 🎯 Learning objectives

- Check cluster, node and pod health with `kubectl get`, `describe`, `top`, `events` and `cluster-info`.
- Follow a pod from API request to running container and name the right tool for each stage.
- Read a pod's status and go straight to the evidence that explains it.
- Bring a `NotReady` node back with `systemctl`, `journalctl` and `crictl`, and fix the control plane when `kubectl` itself is down.
- Trace an unreachable application through Ingress, Service, endpoints and pod labels.

## 📚 Notes

### 13.1 Monitoring Kubernetes Resources

**What monitoring means here.** Two different questions: "is it healthy?" (state: Running, Ready, conditions) and "how much is it using?" (metrics: CPU, memory). Kubernetes answers the first from the API objects themselves and the second only if a metrics pipeline is installed.

Built-in tools first; they are all you get on the exam.

| Tool | Shows |
|---|---|
| `k get <resource>` | a one-line health summary: `Running`, `Pending`, `CrashLoopBackOff`, `NotReady`... |
| `k top nodes` / `k top pods` | live CPU and memory, **only** if metrics-server runs (lab: [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh)) |
| `k describe node <n>` | conditions, capacity, allocated resources, pods on the node, events |
| `k get --raw='/readyz?verbose'` | the API server's own health checks |

**How the resource metrics pipeline works.** The kubelet on every node collects CPU and memory usage of its containers (through its built-in cAdvisor and the container runtime) and exposes it. metrics-server scrapes every kubelet, keeps only the latest values in memory, and registers the `metrics.k8s.io` API with the API server (the aggregation layer). `kubectl top` and the HorizontalPodAutoscaler read that API. Nothing is stored long-term.

```mermaid
flowchart LR
  subgraph Node["Each node"]
    CR["container runtime"] --> KL["kubelet with cAdvisor<br/>/metrics/resource"]
  end
  KL -->|"scraped every few seconds"| MS["metrics-server<br/>latest values in memory"]
  MS -->|"registers metrics.k8s.io"| API["kube-apiserver<br/>aggregation layer"]
  API --> Top["kubectl top"]
  API --> HPA["HorizontalPodAutoscaler"]
  KL -.->|"full metrics"| Prom["Prometheus, Grafana (not on the exam)"]
```

```bash
k top nodes
k top pods -A --sort-by=memory
k top pods --containers            # per container
```

| Tool | Answers | Keeps history | On the exam |
|---|---|---|---|
| `k get`, `k describe` | state, conditions, events | no (events about 1 hour) | yes |
| `k top` (metrics-server) | current CPU and memory | no | yes, if installed |
| Prometheus + Grafana | trends, alerts, dashboards | yes | no |

For long-term metrics and dashboards, clusters run Prometheus and Grafana. Know they exist; they are not exam material.

> 💡 `error: Metrics API not available` from `k top` means metrics-server is missing or unhealthy, not that the cluster is broken. Check `k -n kube-system get pods | grep metrics`.

### 13.2 Understanding the Troubleshooting Flow

**Why a flow.** Every object you create travels through the same components in the same order. Each component that touches it leaves evidence in a specific place. If you know where in the chain the object stopped, you know which tool shows why.

**The resource lifecycle.**

1. `kubectl` sends the request to the **API server**, which authenticates, authorises, runs admission and validates it. A failure here is an immediate error message in your terminal.
2. The object is stored in **etcd**. From now on `k get` shows it.
3. The **scheduler** picks a node for a new pod. If none fits, the pod stays `Pending` with a `FailedScheduling` event.
4. The **kubelet** on that node sees the assignment, sets up volumes and the pod network (CNI), and asks the **container runtime** (containerd, through the CRI) to pull the image and start containers. Failures here show as `ContainerCreating`, `ErrImagePull`, mount or sandbox events.
5. The **application** runs. Failures here show in its logs and exit codes.

A pod passes through stages, and each stage has its own evidence:

```mermaid
flowchart LR
  A["kubectl create or apply"] --> B[API server] --> C[(etcd)] --> D[Scheduler]
  D --> E[kubelet on a node] --> F["CRI: pull image"] --> G[Container runs]
  B -.- T1["describe / events"]
  D -.- T1
  F -.- T2["crictl images / crictl inspect"]
  G -.- T3["logs / exec / debug"]
```

```mermaid
sequenceDiagram
  participant U as kubectl
  participant API as API server
  participant DB as etcd
  participant S as Scheduler
  participant K as kubelet
  participant R as containerd
  U->>API: create pod
  Note over U,API: rejected? error printed right away
  API->>DB: store object
  S->>API: watch, bind pod to a node
  Note over S: no fit? Pending, FailedScheduling event
  K->>API: watch, sees pod for its node
  K->>R: pull image, create sandbox and containers
  Note over K,R: ErrImagePull, mount or CNI errors as events
  R->>K: container running
  Note over R: app errors in k logs, exit codes in describe
```

| Stage | Goes wrong as | Tool |
|---|---|---|
| API, etcd, scheduler | `Pending`, admission errors | `k describe`, `k events` |
| kubelet and runtime | image pull, mount, sandbox errors | `sudo crictl images`, `sudo crictl ps -a`, `sudo crictl inspect <id>` |
| application | crashes, wrong output | `k logs`, `k exec -it <pod> -- sh` |

**Events.** Components record what they did as Event objects attached to the involved object: `Scheduled`, `Pulling`, `Pulled`, `Created`, `Started`, `FailedScheduling`, `BackOff`, `FailedMount`, `Unhealthy`. `k describe` prints them at the bottom; `k events` lists them on their own. Events are kept for about an hour by default, so old problems may have no events left. Type `Warning` is the one to read first.

```bash
k events --for pod/<p>                          # events of one object
k get events -A --sort-by=.lastTimestamp
k events -A --types=Warning                     # only the warnings
sudo crictl images                              # on the node: was the image pulled?
sudo crictl inspect <container-id>              # works even for a container that failed to start
```

**Looking inside a running container.** Minimal images often lack `ps`, `ls` options and friends. The kernel still exposes every process under `/proc`: each numeric directory is a PID, with files such as `cmdline` (the command) and `status` (state and memory). This works, but needs Linux knowledge. Two ways in:

```bash
# 1. read the kernel's view directly
k exec -it <pod> -- sh
ls /proc                       # numeric dirs = PIDs
cat /proc/1/cmdline; echo      # the command of PID 1
cat /proc/1/status             # state and memory of PID 1

# 2. better: attach a debug container with real tools (ephemeral containers)
k debug -it <pod> --image=busybox:1.36 --target=<container>    # shares the target's process namespace
```

> 💡 The four tools that cover nearly every case: `k describe`, `k events`, `crictl inspect` and `k logs`. Pick by stage, not by habit.

### 13.3 Troubleshooting Kubernetes Applications

**Start at the pod.** Deployments and Services are only descriptions; the pod is what actually runs your container, so it holds the evidence. Order of work: `get` → `describe` → `logs` → `exec`.

**Phases vs container states vs STATUS.** Three different things are easy to confuse:

| Concept | Values | Where |
|---|---|---|
| Pod **phase** (high-level summary) | `Pending`, `Running`, `Succeeded`, `Failed`, `Unknown` | `status.phase` |
| Container **state** (per container) | `Waiting` (with a reason), `Running`, `Terminated` (with reason and exit code) | `status.containerStatuses[]`, `describe` State / Last State |
| `STATUS` column of `k get pods` | the phase, or the most telling container reason: `CrashLoopBackOff`, `ImagePullBackOff`, `OOMKilled`, `Completed`, `Error`... | what you see first |

```mermaid
stateDiagram-v2
  [*] --> Pending: stored in etcd
  Pending --> Running: scheduled, containers started
  Running --> Succeeded: all containers exit 0, no restart
  Running --> Failed: a container exits non-zero, no restart
  Running --> Running: restartPolicy restarts a container
  Pending --> Unknown: node unreachable
  Running --> Unknown: node unreachable
  Succeeded --> [*]
  Failed --> [*]
```

**CrashLoopBackOff explained.** It is not a phase but a `Waiting` reason. The container started and exited, the restart policy (`Always` for Deployments) says to start it again, and the kubelet waits longer between each attempt (exponential back-off, capped at a few minutes). The cause is always in the previous run: `k logs --previous` and the Last State exit code.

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

**Exit codes worth knowing.**

| Exit code | Usually means |
|---|---|
| 0 | finished normally (a problem only if it should keep running) |
| 1 | generic application error: read the logs |
| 126 / 127 | command not executable / not found: check `command` and the image |
| 137 | killed with SIGKILL: OOM kill, or did not stop within the grace period |
| 143 | stopped with SIGTERM, a normal shutdown |
| 255 | exited with an out-of-range or generic failure; in the course lab it came from `exec format error` |

```mermaid
flowchart TD
  A["k get pods"] --> B{"STATUS"}
  B -->|Pending| C["describe: FailedScheduling<br/>resources, taints, nodeSelector, PVC"]
  B -->|"ContainerCreating stuck"| D["describe: FailedMount, CNI, sandbox"]
  B -->|"ErrImagePull, ImagePullBackOff"| E["describe: image name, tag, registry, pull secret"]
  B -->|CrashLoopBackOff| F["logs --previous, exit code, command, config"]
  B -->|"Running, not Ready"| G["describe: readiness probe"]
  B -->|"Running and Ready"| H["exec or debug, then check access (13.5)"]
```

```bash
k get pods -A -o wide
k describe pod <p>                 # read the Events at the bottom first
k logs <p> [-c container] [--previous]
k get pod <p> -o yaml              # compare what you asked for with what you got
k exec -it <p> -- sh               # running, but misbehaving
```

> 💡 For a pod owned by a Deployment, fix the Deployment (`k edit deploy`, `k set image`), not the pod. An edited or deleted pod is replaced from the old template.

### 13.4 Troubleshooting Cluster Nodes

**How Kubernetes decides a node is healthy.** The kubelet regularly renews a Lease object in `kube-node-lease` and reports node conditions in the Node's status. The node controller in kube-controller-manager watches those heartbeats. If they stop, it sets `Ready` to `Unknown` and adds the taints `node.kubernetes.io/unreachable` or `not-ready` with effect `NoExecute`. Pods tolerate those taints for 300 seconds by default, then they are evicted and recreated elsewhere by their controllers.

```mermaid
sequenceDiagram
  participant KL as kubelet on w1
  participant API as API server
  participant NC as node controller
  loop every few seconds
    KL->>API: renew Lease, update conditions
  end
  Note over KL: kubelet stops or node loses network
  NC->>API: no heartbeat, set Ready Unknown
  NC->>API: add taint unreachable NoExecute
  Note over API: after the toleration time pods are evicted and rescheduled
```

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

```mermaid
flowchart TD
  A["Node NotReady"] --> B{"systemctl status kubelet"}
  B -->|"inactive or failed"| C["journalctl -u kubelet:<br/>config path, cert, swap, runtime socket"]
  C --> C2["fix, then systemctl enable --now kubelet"]
  B -->|active| D{"systemctl status containerd"}
  D -->|"not running"| E["start containerd, check its config"]
  D -->|running| F{"Conditions in describe node"}
  F -->|"NetworkUnavailable or CNI not ready"| G["CNI pods in kube-system"]
  F -->|"Disk or Memory pressure"| H["df -h, free -m, clean up"]
  F -->|"cert errors in kubelet log"| I["check kubelet certs and dates"]
```

**Node pressure and eviction.** The kubelet protects the node by watching signals such as `memory.available`, `nodefs.available` (the root or kubelet filesystem), `imagefs.available` (where images live) and free inodes. When a signal crosses an eviction threshold, the kubelet sets the matching condition, taints the node so no new pods land there, and evicts pods to reclaim resources: for disk it first deletes unused images and dead containers, then evicts pods. Default hard thresholds on Linux include `memory.available<100Mi`, `nodefs.available<10%` and `imagefs.available<15%`.

| Signal | Condition | Taint | Kubelet reclaims by |
|---|---|---|---|
| `memory.available` | `MemoryPressure` | `node.kubernetes.io/memory-pressure:NoSchedule` | evicting pods, BestEffort and over-request first |
| `nodefs.available`, `imagefs.available`, inodes | `DiskPressure` | `node.kubernetes.io/disk-pressure:NoSchedule` | deleting unused images and dead containers, then evicting pods |
| `pid.available` | `PIDPressure` | `node.kubernetes.io/pid-pressure:NoSchedule` | evicting pods |

**Disk pressure, the course demo in short:** fill a worker's root filesystem (`dd if=/dev/zero of=bigfile bs=1M`, then `df -h`). Pods move to other nodes, `describe node` shows `DiskPressure=True`, the taint `node.kubernetes.io/disk-pressure:NoSchedule` and eviction events. Fix the cause (`rm -f bigfile*`). The kubelet owns that taint and clears it after the pressure is gone (it waits out an eviction transition period, 5 minutes by default). Removing the taint by hand does not help: the kubelet puts it back while it still sees pressure. If it is slow to notice, restart the kubelet (`sudo systemctl restart kubelet`).

Note that `k get nodes` still showed the node as `Ready` during the demo: pressure does not make a node NotReady. The symptom you notice first is pods piling up on the other nodes.

**Certificates.** Kubernetes components talk over mutual TLS. An expired certificate shows as `x509: certificate has expired` in kubelet or API server logs and can make a node NotReady or kubectl fail. Kubeadm certificates last one year and are renewed by `kubeadm upgrade` or `kubeadm certs renew`; kubelet client certificates rotate automatically. This is rare on the exam but quick to check.

**When `kubectl` is dead: the control plane.** The control-plane components are static pods, so go below Kubernetes:

```mermaid
flowchart LR
  K["kubectl: connection refused on 6443"] --> CR["sudo crictl ps -a<br/>which component is exiting?"]
  CR --> LG["sudo crictl logs id<br/>why?"]
  LG --> MF["fix the YAML in<br/>/etc/kubernetes/manifests"]
  MF --> KL["kubelet notices the change<br/>recreates the static pod"]
  KL --> OK["k get nodes works again"]
  CR -.->|"nothing at all running"| J["journalctl -u kubelet"]
```

```bash
sudo crictl ps -a | grep -E 'apiserver|etcd|scheduler|controller'   # which one is crashing?
sudo crictl logs <container-id>                                      # why?
ls /etc/kubernetes/manifests/                                        # the manifests the kubelet runs
sudo journalctl -u kubelet -n 100 --no-pager                         # kubelet complaining about a manifest?
```

Fix the manifest; the kubelet recreates the pod by itself. Certificates live in `/etc/kubernetes/pki/`. Keep backups **outside** `/etc/kubernetes/manifests/`. Container logs are also on disk under `/var/log/pods/`, useful when `crictl` shows nothing because the container was already removed.

| Component down | What you notice |
|---|---|
| kube-apiserver | every `kubectl` command fails (connection refused) |
| etcd | API server crashes or times out, since it cannot store or read anything |
| kube-scheduler | new pods stay `Pending` with no events, existing pods keep running |
| kube-controller-manager | Deployments do not create ReplicaSets or pods, nothing self-heals |
| kubelet on a node | that node goes `NotReady`; its pods are evicted after the toleration time |
| CoreDNS | pods cannot resolve Service names, IPs still work |

```mermaid
flowchart TD
  A[Something is broken] --> B{What fails?}
  B -->|A pod| P["get → describe → logs"]
  B -->|"A Service or Ingress"| S["endpoints → selector → port → DNS"]
  B -->|A node| N["describe node → systemctl kubelet and containerd → journalctl"]
  B -->|"The whole cluster or kubectl"| C["crictl ps -a → static pod manifests → kubelet logs"]
  P --> F["Fix the cause, not the symptom"]
  S --> F
  N --> F
  C --> F
```

> 💡 "Fix it permanently" for a node usually means `systemctl enable --now kubelet`, not just `start`: the grader may reboot or check the unit state.

### 13.5 Fixing Application Access Problems

**How access is wired.** The chain is Ingress → Service → pods. A Service finds pods by **selector labels**; the matching, Ready pods become its endpoints (EndpointSlices). An Ingress points at a Service, and its controller sends traffic to that Service's endpoints. At minimum you need a Service; Ingress adds HTTP routing from outside. Most access problems are a label, port or missing controller somewhere in that chain.

```mermaid
flowchart LR
  Cl["Client"] -->|"DNS: myapp.example"| IC["Ingress controller pod"]
  IC -->|"reads rules from"| Ing["Ingress: host, path, backend svc:port"]
  IC --> Svc["Service myapp<br/>port 80, targetPort 8080"]
  Svc -->|"selector app=myapp"| ES["EndpointSlice: Ready pod IPs"]
  ES --> P1["Pod app=myapp :8080"]
  ES --> P2["Pod app=myapp :8080"]
```

Test each hop from the outside in:

| Hop | Check |
|---|---|
| Name resolution | `ping`/`getent hosts myapp.example`; in a lab, an `/etc/hosts` entry pointing at the controller |
| Ingress | `k describe ingress <i>`: host, path, backend Service and port |
| Ingress controller | is one running at all? `k get pods -A \| grep -iE 'ingress\|traefik'`, `k get ingressclass` |
| Service | `k get svc`, then `curl <cluster-ip>:<port>` from a node, or a test pod |
| Endpoints | `k get endpointslices -l kubernetes.io/service-name=<svc>`; none = selector matches nothing |
| Labels and ports | `k get pods --show-labels` vs the Service selector; `port` vs `targetPort` in `k describe svc` |

| Symptom | Most likely cause |
|---|---|
| Service has no endpoints | selector does not match pod labels, or the pods are not Ready |
| Endpoints exist, connection refused | `targetPort` differs from the port the container listens on |
| Works by IP, not by name | DNS: CoreDNS pods, or wrong namespace in the name |
| Service works, Ingress does not | no Ingress controller, wrong `ingressClassName`, wrong backend name or port |
| Works from one namespace only | a NetworkPolicy blocks the other |

```bash
k get endpointslices -l kubernetes.io/service-name=<svc>
k get pods --show-labels
k describe svc <svc>
k run t --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- --timeout=3 http://<svc>
```

In the course demo every object looked right and the Service answered on its ClusterIP: the namespace of the Ingress controller existed but held nothing. No controller, no Ingress traffic.

> 💡 Split the chain in the middle: if `curl <cluster-ip>` works from a node, everything from the Service to the pods is fine and the problem is in front (DNS, Ingress, controller). If it fails, look behind (endpoints, labels, ports).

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

## 📖 Key terms

| Term | Meaning |
|---|---|
| metrics-server | add-on that scrapes kubelets and serves current CPU and memory through `metrics.k8s.io` |
| Resource metrics pipeline | kubelet → metrics-server → aggregated API → `kubectl top` and HPA |
| Event | API object recording what a component did to an object; kept about an hour |
| Pod phase | high-level pod summary: Pending, Running, Succeeded, Failed, Unknown |
| Container state | Waiting, Running or Terminated, with reason and exit code |
| CrashLoopBackOff | Waiting reason: the container keeps exiting and the kubelet backs off between restarts |
| ImagePullBackOff | Waiting reason: image pull failed, retrying with back-off |
| OOMKilled | container killed for exceeding its memory limit (exit code 137) |
| Readiness probe | check that decides whether a pod receives Service traffic |
| Ephemeral container | temporary debug container added to a running pod with `k debug` |
| Node condition | Ready, MemoryPressure, DiskPressure, PIDPressure, NetworkUnavailable |
| Node lease | heartbeat object in `kube-node-lease` that the kubelet renews |
| Eviction threshold | resource level at which the kubelet starts evicting pods |
| Node-pressure eviction | kubelet removing pods to protect a node short on memory, disk or PIDs |
| `NoExecute` taint | taint that evicts running pods that do not tolerate it |
| `crictl` | CLI for the CRI runtime; works when kubectl does not |
| Static pod | pod run by the kubelet from a file in `/etc/kubernetes/manifests` |
| `journalctl -u kubelet` | the kubelet's log on systemd nodes |
| EndpointSlice | list of Ready pod IPs and ports behind a Service |
| Selector | label query a Service uses to find its pods |
| `targetPort` | the container port a Service forwards to |
| Ingress controller | pod that implements Ingress rules; without it an Ingress does nothing |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Read `/proc` inside a container that has no `ps` | still works, but prefer `k debug -it <pod> --image=busybox:1.36 --target=<c>` | ephemeral containers are GA and bring their own tools |
| Remove the disk-pressure taint with `kubectl edit node` | free the space, then wait or restart the kubelet; leave the taint alone | the kubelet manages `node.kubernetes.io/*` taints and re-adds them |
| `openssl x509` on `/var/lib/kubelet/pki/kubelet.crt` to check certs | also `sudo kubeadm certs check-expiration` for control-plane certs; kubelet client certs rotate automatically (`kubelet-client-current.pem`) | kubeadm clusters manage cert lifetimes for you |
| Ingress demo with the community ingress-nginx controller | this repo uses Traefik; on the exam a controller is pre-installed. Check it with `k get ingressclass` | community ingress-nginx was retired in March 2026 |
| `kubectl get endpoints` to see Service backends | `k get endpointslices -l kubernetes.io/service-name=<svc>` | the v1 Endpoints API is deprecated (1.33); `get endpoints` still works but warns |
| `kubectl exec -it pod` followed by the command | `k exec -it <pod> -- sh` | current kubectl rejects the form without `--` |
| `kubectl get events` only | `k events --for <kind>/<name>` and `--types=Warning` | the `kubectl events` command is GA and filters and sorts for you |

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

## ✅ Self-check

<details><summary>Q: A pod is Pending with no events at all, and other new pods are Pending too. Existing pods run fine. Which component do you suspect?</summary>

A: The scheduler. Without it nobody assigns nodes, so no `FailedScheduling` (or any) event is written. Check `k -n kube-system get pods` and, if needed, `crictl ps -a` and the `kube-scheduler.yaml` manifest on the control plane.
</details>

<details><summary>Q: What is the difference between a pod's phase and its STATUS column showing CrashLoopBackOff?</summary>

A: The phase is the high-level summary (here usually `Running`). CrashLoopBackOff is a container `Waiting` reason that kubectl shows because it is more informative: the container keeps exiting and the kubelet is backing off before the next restart.
</details>

<details><summary>Q: A container is in CrashLoopBackOff and `k logs` shows nothing useful. What do you run next?</summary>

A: `k logs <p> --previous` to read the output of the run that crashed, and `k describe pod` for the Last State reason and exit code (for example 137 with OOMKilled, or 127 for a missing command).
</details>

<details><summary>Q: `k top pods` fails with "Metrics API not available". Is the cluster broken?</summary>

A: No. `kubectl top` depends on metrics-server serving the aggregated `metrics.k8s.io` API. It is missing or unhealthy; pods and nodes can be perfectly fine.
</details>

<details><summary>Q: A worker has DiskPressure. You delete the taint with `k edit node`, and it comes back. Why, and what is the correct fix?</summary>

A: The kubelet owns `node.kubernetes.io/disk-pressure` and re-adds it as long as it measures pressure. Free disk space (images, logs, big files), then let the kubelet clear the condition after its transition period, or restart the kubelet to make it re-evaluate.
</details>

<details><summary>Q: Every kubectl command returns "connection refused" on port 6443. How do you investigate without kubectl?</summary>

A: On the control-plane node: `sudo crictl ps -a` to see whether kube-apiserver or etcd is exiting, `sudo crictl logs <id>` for the reason, then fix the manifest in `/etc/kubernetes/manifests/`. If no containers run at all, check `systemctl status kubelet` and `journalctl -u kubelet`.
</details>

<details><summary>Q: A node shows NotReady. In what order do you check things on that node, and why that order?</summary>

A: kubelet first (it reports node status, so if it is down the node is NotReady by definition), then containerd (the kubelet needs the runtime), then CNI and resources. `systemctl status`, then `journalctl -u kubelet` for the reason.
</details>

<details><summary>Q: A Service exists, but `k get endpointslices -l kubernetes.io/service-name=web` lists no addresses. Name two causes.</summary>

A: The Service selector does not match any pod's labels, or the matching pods are not Ready (failing readiness probe). Compare `k describe svc web` with `k get pods --show-labels`.
</details>

<details><summary>Q: `curl <cluster-ip>` from a node works, but the Ingress host returns nothing. Where is the problem?</summary>

A: In front of the Service: name resolution, the Ingress rules (host, path, backend name and port, `ingressClassName`) or the Ingress controller itself, which may not be running at all, as in the course demo.
</details>

<details><summary>Q: Why does a pod on a node that lost power get replaced only after several minutes?</summary>

A: The node controller first has to notice missing heartbeats and taint the node `unreachable` with `NoExecute`. Pods tolerate that taint for 300 seconds by default before they are evicted and their controllers create replacements.
</details>

## 🔗 References

- [Troubleshooting](https://kubernetes.io/docs/tasks/debug/): entry page for all debugging tasks
- [Debug Pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-pods/): Pending, Waiting and crashing pods
- [Debug Running Pods](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/): `kubectl debug`, ephemeral containers, node debugging
- [Debug Services](https://kubernetes.io/docs/tasks/debug/debug-application/debug-service/): step-by-step Service, endpoint and DNS checks
- [Troubleshooting Clusters](https://kubernetes.io/docs/tasks/debug/debug-cluster/): nodes and control-plane failure modes
- [Debugging Kubernetes nodes with crictl](https://kubernetes.io/docs/tasks/debug/debug-cluster/crictl/): crictl commands when kubectl is not enough
- [Resource metrics pipeline](https://kubernetes.io/docs/tasks/debug/debug-cluster/resource-metrics-pipeline/): how metrics-server and `kubectl top` work
- [Pod Lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/): phases, container states, restart policy, back-off, probes
- [Nodes](https://kubernetes.io/docs/concepts/architecture/nodes/): node status, conditions, heartbeats and the node controller
- [Node-pressure Eviction](https://kubernetes.io/docs/concepts/scheduling-eviction/node-pressure-eviction/): eviction signals, thresholds and pressure taints
- [Certificate Management with kubeadm](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-certs/): check and renew certificates
- [Logging Architecture](https://kubernetes.io/docs/concepts/cluster-administration/logging/): where container and system component logs live
