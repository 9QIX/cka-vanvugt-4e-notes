# Lesson 1 · Understanding Kubernetes Architecture

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 4
> [⬅️ Unit 1](../README.md) · [Previous: Lab setup](../../lab-setup/README.md) · [Next: Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md)

No exam task asks you to "explain the architecture", but every troubleshooting task assumes you know which component runs where and how it is started. This lesson is that map. Read it once now, and come back to it whenever a later lesson says "the kubelet does X" or "the API server stores Y".

## 🧭 Context: where this lesson fits

- **Problem it solves:** Kubernetes is not one program. It is a set of cooperating services spread over several machines. Before you can install, fix or upgrade it, you need to know what those services are and how they talk.
- **Builds towards:** [Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) installs exactly the components drawn here with `kubeadm`. [Lesson 3](../lesson-03-managing-kubernetes-clusters/README.md) manages them (static pods, kubelet, crictl). [Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md) backs up etcd and upgrades the components. [Lesson 5](../lesson-05-managing-security-settings/README.md) secures the API server front door.
- **Exam angle:** not tested as theory, but used everywhere. Typical task shapes that depend on it: "the API server on cp1 is down, fix it" (static pod manifest), "node w2 is NotReady" (kubelet or runtime), "pods cannot reach each other" (CNI agent). Troubleshooting (Unit 5) is 30 % of the exam, and it is this map in action.
- **Key idea:** the control plane *decides*, the nodes *do*. The API server is the only component that talks to etcd, and every other component talks to the API server.

```mermaid
flowchart TB
  U["You: kubectl"] -->|HTTPS 6443| API
  subgraph CP["Control plane: decides"]
    API["kube-apiserver"] <--> ETCD[("etcd: cluster state")]
    SCH["kube-scheduler"] --> API
    CM["kube-controller-manager"] --> API
  end
  subgraph WK["Worker nodes: do the work"]
    KL["kubelet"] --> RT["container runtime"]
    RT --> P["pods = containers"]
    NA["network agent: kube-proxy + CNI"]
  end
  KL --> API
  NA --> API
```

## 🎯 Learning objectives

- Explain what "vanilla" Kubernetes includes and what you must add from the ecosystem.
- Tell the difference between a managed cloud service, an on-premises distribution and a learning tool.
- Name the control-plane components and the node components, and how each is started on a kubeadm cluster.
- Describe the path of a `kubectl run` request from the client to a running container.

## 📚 Notes

### 1.1 Vanilla Kubernetes and the Ecosystem

**What it is.** **Vanilla Kubernetes** = the upstream open-source project, installed with `kubeadm` from the project's own packages. It gives you the core (API server, scheduler, controllers, kubelet), but **not** a complete platform.

**Why it is like this.** The Kubernetes project deliberately keeps the core small and defines *interfaces* instead of picking winners. Networking, storage and runtimes plug in through standard interfaces:

| Interface | Short for | What plugs in | Examples |
|---|---|---|---|
| **CRI** | Container Runtime Interface | the program that runs containers | containerd, CRI-O |
| **CNI** | Container Network Interface | pod networking, pod IP addresses | Calico, Cilium, Flannel |
| **CSI** | Container Storage Interface | volume provisioning and attach | cloud disk drivers, NFS, Ceph |

Because of this, a fresh vanilla cluster is missing pieces you would consider essential:

| Not included in vanilla | You add it from the ecosystem, for example |
|---|---|
| Pod networking (CNI plugin) | Calico, Cilium, Flannel |
| Ingress / Gateway controller | Traefik, Envoy Gateway, Cilium |
| Metrics for `kubectl top` / HPA | metrics-server |
| Dynamic storage provisioning | a CSI driver or provisioner |
| Dashboards, observability | Prometheus, Grafana, ... |

The **CNCF** (Cloud Native Computing Foundation) hosts Kubernetes and most of these add-on projects. Its landscape page is the catalogue. CNCF projects move through maturity levels (sandbox, incubating, graduated); graduated projects are the stable, widely used ones you meet inside distributions.

```mermaid
flowchart LR
  V["Vanilla Kubernetes<br/>API server, scheduler,<br/>controllers, kubelet"]
  E1["CNI plugin"] --> V
  E2["Ingress or Gateway controller"] --> V
  E3["metrics-server"] --> V
  E4["CSI storage driver"] --> V
  E5["Observability stack"] --> V
  V --> R["A usable platform"]
```

**How it is added.** Two ways: install each product yourself (what you do on vanilla, and in this course), or use a **distribution** that has already picked and integrated them (section 1.3).

**Release rhythm.** Upstream ships about **three minor releases a year** (roughly one every four months; it used to be four a year). The project maintains the three most recent minors, so each one gets patch releases for roughly 14 months. That is why the exam environment, this repo (1.37) and the course (1.31) differ.

> 💡 On the exam, the CNI plugin and other add-ons are usually already installed. You are expected to recognise them (for example `calico-node` pods in `kube-system`) and know which job each does.

### 1.2 Running Kubernetes in Cloud or On-Premises

**What it is.** Kubernetes was designed for cloud-native computing: many small, replaceable workloads on a pool of machines. *Where* that pool lives is a separate choice.

**Why it matters.** The location decides who owns the control plane. In a managed cloud service you never see etcd or the API server's manifest. On your own machines, every task in this unit is yours.

| Where | What it looks like | Your control-plane work |
|---|---|---|
| Public cloud (managed) | EKS, AKS, GKE | none, the provider runs it |
| On-premises / own VMs | kubeadm or a distribution | all of it: install, upgrade, back up etcd |
| All-in-one learning | minikube, kind, k3s | minimal, single machine |

```mermaid
flowchart TB
  Q{"Who runs the control plane?"}
  Q -->|"cloud provider"| M["Managed service<br/>EKS, AKS, GKE<br/>you manage workloads and nodes"]
  Q -->|"you, on your own hardware or VMs"| O["On-premises<br/>kubeadm or distribution<br/>you manage everything"]
  Q -->|"one laptop process"| L["All-in-one<br/>minikube, kind, k3s<br/>learning and dev only"]
```

| | Managed cloud | On-premises | All-in-one |
|---|---|---|---|
| Control plane visible? | no | yes | partly hidden |
| You back up etcd? | no | yes | rarely |
| Scales to many nodes? | yes | yes | not intended |
| Good for CKA practice? | no | **yes** | only for basic kubectl |

Even a single-node learning tool is still the same Kubernetes API, so your YAML and `kubectl` skills carry over. What does not carry over is cluster administration.

The CKA exam uses **kubeadm-built clusters**, so practise on one (see [Lab setup](../../lab-setup/README.md)). Minikube and kind hide exactly the parts the exam tests.

### 1.3 Kubernetes Distributions

**What it is.** A distribution = vanilla Kubernetes + chosen ecosystem products + support. Think of it like a Linux distribution: same kernel, different packaging and choices.

**Why it exists.** The ecosystem often offers several products for the same job (five ingress controllers, ten CNI plugins). A distribution makes the choice, tests the combination and gives you someone to call. Two traits to know:

- **Version lag:** distributions usually trail upstream by one or two minors, because they test and integrate first.
- **Opinionated or not:** some pick one product per job (one CNI, one ingress) and support only that; others let you choose.

| | Opinionated distribution | Less opinionated distribution |
|---|---|---|
| Choice of add-ons | one per job, chosen for you | several supported options |
| Pros | tested together, one support path | flexibility, fits existing tooling |
| Cons | hard to swap a component | more decisions, more combinations to test |

| Type | Examples |
|---|---|
| Cloud | Amazon EKS, Azure AKS, Google GKE |
| On-premises | Red Hat OpenShift, SUSE Rancher (RKE2), Canonical Kubernetes, Google's GKE Enterprise (formerly Anthos) |
| Minimal / learning | minikube, k3s, kind |

```mermaid
flowchart LR
  UP["Upstream release<br/>every ~4 months"] --> D["Distributor tests and<br/>integrates add-ons"]
  D --> S["Supported product<br/>1-2 minors behind"]
  UP --> K["kubeadm: you integrate<br/>add-ons yourself"]
```

> 💡 The course and the exam use no distribution. Everything here is vanilla Kubernetes plus a CNI plugin you choose.

### 1.4 Kubernetes Node Roles

**What it is.** Every machine in a cluster is a **node**. A node has one of two roles:

- **Control plane:** one node or several (HA, see Lesson 4). Runs the core services and should not run user workloads (kubeadm taints it `node-role.kubernetes.io/control-plane:NoSchedule`). It is called a "plane" because it can be spread across several machines.
- **Workers:** run user pods. You usually want at least two, so a workload survives losing one. Every node, control plane included, needs a container runtime and the kubelet.
- You do not need Docker on the nodes. Kubernetes talks to the runtime through the **CRI**, and only the small runtime part (containerd) is required.

**How the pieces start (layer by layer).** This is the most useful picture in the whole unit. Each layer starts the next one:

```mermaid
flowchart TB
  L1["Layer 1: Linux + systemd"] --> L2["Layer 2: systemd services<br/>containerd and kubelet, on every node"]
  L2 --> L3["Layer 3: static pods, started by kubelet<br/>from /etc/kubernetes/manifests on the control plane"]
  L3 --> L4["Layer 4: add-on pods via the API<br/>CNI agent and kube-proxy DaemonSets, CoreDNS"]
  L4 --> L5["Layer 5: your user pods"]
```

So if layer 2 is broken (kubelet stopped), nothing above it on that node runs. If layer 3 is broken on the control plane (API server manifest has a typo), `kubectl` stops working, but the kubelet and containerd are still there to fix it.

```mermaid
flowchart LR
  subgraph CP[Control plane node]
    API[kube-apiserver] --- ETCD[(etcd)]
    SCH[kube-scheduler] --> API
    CM[kube-controller-manager] --> API
  end
  subgraph W[Worker node]
    KL[kubelet] --> CRI[containerd]
    KP[kube-proxy]
    CRI --> PODS((Pods))
  end
  KL --> API
  KP --> API
```

| Component | Job | On a kubeadm cluster it runs as |
|---|---|---|
| kube-apiserver | the only front door, everything talks to it | static pod |
| etcd | stores all cluster state | static pod |
| kube-scheduler | picks a node for each new pod | static pod |
| kube-controller-manager | reconciliation loops (Deployments, nodes, ...) | static pod |
| kubelet | starts and watches pods on its node | **systemd service** (not a pod) |
| container runtime (containerd) | actually runs containers (CRI) | systemd service |
| kube-proxy | Service rules on each node | DaemonSet |
| CNI agent (e.g. calico-node) | pod networking on each node | DaemonSet |
| CoreDNS | cluster DNS | Deployment |

**Control plane vs worker components at a glance:**

| | Control plane node | Worker node |
|---|---|---|
| containerd + kubelet (systemd) | yes | yes |
| API server, etcd, scheduler, controller-manager | yes (static pods) | no |
| kube-proxy + CNI agent | yes | yes |
| User workloads | no (tainted) | yes |
| Lost one: impact | no new changes accepted (single CP), running pods keep running | its pods are rescheduled elsewhere (if managed by a controller) |

**The controller idea.** The controller-manager runs many small loops. Each loop compares *desired state* (what is stored in etcd) with *actual state* (what the kubelets report) and acts to close the gap. Example: a Deployment wants 3 replicas, 2 exist, so the ReplicaSet controller creates one more pod object. This "declare, then reconcile" pattern is why Kubernetes self-heals.

> 🔑 Static pod manifests live in `/etc/kubernetes/manifests/` on the control plane. The kubelet starts them directly, without the API server. Edit one and the kubelet recreates the pod. This is how you fix a broken control plane.

**How a request flows.** What happens on `kubectl run web --image=nginx`:

1. `kubectl` sends the request to **kube-apiserver**, which authenticates and authorizes it (Lesson 5) and stores the pod in **etcd**.
2. **kube-scheduler** notices an unscheduled pod and writes a node name into it.
3. The **kubelet** on that node sees the assignment and asks **containerd** to start the containers.
4. The **CNI plugin** gives the pod an IP address.

```mermaid
sequenceDiagram
  participant C as kubectl
  participant A as kube-apiserver
  participant E as etcd
  participant S as kube-scheduler
  participant K as kubelet on w1
  participant R as containerd
  C->>A: POST pod web
  A->>A: authenticate, authorize, admit
  A->>E: store pod, nodeName empty
  A-->>C: pod created
  S->>A: watch: unscheduled pod found
  S->>A: bind pod to w1
  A->>E: store nodeName w1
  K->>A: watch: new pod for w1
  K->>R: create sandbox and containers via CRI
  R-->>K: running, CNI assigned IP
  K->>A: update pod status Running
  A->>E: store status
```

Two details that are easy to get wrong:

- **Nobody but the API server touches etcd.** The scheduler, controllers and kubelets all *watch* the API server. When people say "the scheduler monitors etcd", it is really watching etcd's contents through the API.
- **`kubectl` returns before the pod runs.** "pod/web created" only means the object is stored. Scheduling and starting happen afterwards, which is why you check with `k get pods` or `k describe pod`.

With a **Deployment** instead of a bare pod, two extra controllers join in: the Deployment controller creates a ReplicaSet, and the ReplicaSet controller creates the pod objects. From there the flow is the same.

**The network agent.** Every node, control plane included, runs a network agent: the CNI plugin's DaemonSet pod (pod-to-pod traffic) and kube-proxy (Service traffic). Without it, pods start but stay unreachable, and nodes report `NotReady`. Pods are an abstraction for scheduling; on the node they are ordinary containers, which you can see with `crictl ps` (Lesson 3).

### 🧾 Command reference

The course videos for this lesson are concept-only (no commands typed). These commands let you see the architecture on your own cluster:

| Command | What it does |
|---|---|
| `k get nodes -o wide` | lists nodes with role, version, IP and container runtime |
| `k get pods -n kube-system -o wide` | shows which components run as pods, and on which node |
| `ls /etc/kubernetes/manifests/` | (on cp1) the static pod manifests for etcd, apiserver, scheduler, controller-manager |
| `systemctl status kubelet containerd` | (on any node) the two components that are systemd services |
| `k describe node cp1 \| grep -i taint` | the control-plane taint that keeps user pods off |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Vanilla Kubernetes | upstream Kubernetes as released by the project, with no add-ons |
| CNCF | Cloud Native Computing Foundation, the body that hosts Kubernetes and many ecosystem projects |
| Distribution | Kubernetes plus selected ecosystem products plus vendor support |
| Opinionated | a distribution that picks and supports one product per job |
| Managed service | cloud offering where the provider runs the control plane (EKS, AKS, GKE) |
| Node | one machine (VM or physical) in the cluster |
| Control plane | the nodes running the API server, etcd, scheduler and controller-manager |
| Worker node | a node that runs user workloads |
| kube-apiserver | the REST front door; the only component that reads and writes etcd |
| etcd | distributed key-value store holding all cluster state |
| kube-scheduler | assigns new pods to nodes |
| kube-controller-manager | runs the reconciliation loops that drive actual state to desired state |
| kubelet | node agent, a systemd service that starts pods and reports their status |
| Container runtime | the program that runs containers, reached through the CRI (containerd) |
| CRI / CNI / CSI | the plug-in interfaces for runtime, networking and storage |
| kube-proxy | per-node agent that programs Service forwarding rules |
| Static pod | pod defined by a file on a node and started by that node's kubelet directly |
| Taint | node marker that repels pods that do not tolerate it |
| Desired state | what you declared in the API; controllers work to make reality match it |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| "Google Anthos" as an on-prem distribution | it is now sold as GKE Enterprise | product rebrand; same idea |
| Weave listed among common CNI plugins | pick Calico or Cilium | Weave Net is no longer maintained |
| Community NGINX ingress as the usual add-on | Traefik in this repo, Gateway API as the direction | community ingress-nginx was retired in March 2026 |

## 🧪 Labs

This lesson has no course lab. Build the cluster first: [Lab setup](../../lab-setup/README.md), then [Lesson 2 lab](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/lesson-2-lab-building-a-kubernetes-cluster.md).

Quick self-check once your cluster runs:

```bash
k get pods -n kube-system -o wide           # which components are pods, and on which node
ls /etc/kubernetes/manifests/               # on cp1: the four static pod manifests
systemctl status kubelet containerd         # on any node: the two systemd services
```

## ⚠️ Common mistakes

- Looking for the kubelet with `kubectl get pods`. It is a systemd service: use `systemctl` and `journalctl -u kubelet`.
- Expecting `kubectl delete pod` to remove an API server pod. It is a static (mirror) pod; the kubelet brings it straight back.
- Practising only on minikube or kind. You never see static pods, kubeadm or etcd certificates there.

## ✅ Self-check

<details><summary>Q: The API server static pod on cp1 has crashed. Can you still use kubectl to fix it? What do you use instead?</summary>

A: No. `kubectl` only talks to the API server. You SSH to cp1, check the manifest in `/etc/kubernetes/manifests/kube-apiserver.yaml`, look at the container with `crictl ps -a` and `crictl logs`, and read `journalctl -u kubelet`. The kubelet and containerd are systemd services, so they are still running and will restart the pod once the manifest is fixed.
</details>

<details><summary>Q: Which component writes the node name into a new pod, and which component actually starts its containers?</summary>

A: The kube-scheduler chooses the node and binds the pod (writes `spec.nodeName` through the API server). The kubelet on that node then asks the container runtime (containerd) through the CRI to create the containers.
</details>

<details><summary>Q: Does the scheduler read etcd directly?</summary>

A: No. Only the API server talks to etcd. The scheduler, controllers and kubelets watch the API server for changes. This is why securing and backing up etcd focuses on one client: the API server.
</details>

<details><summary>Q: Pods get created but stay without an IP address and nodes show NotReady on a fresh kubeadm cluster. Which layer is missing?</summary>

A: The network agent: no CNI plugin is installed yet. Vanilla Kubernetes does not ship one. Install Calico or Cilium and the nodes become Ready.
</details>

<details><summary>Q: Why would a company choose an opinionated distribution over vanilla kubeadm?</summary>

A: The vendor has already chosen, tested and integrated the add-ons (network, ingress, storage, monitoring) and offers support for the combination. The trade-off is less freedom to swap components and a version that trails upstream by one or two minors.
</details>

<details><summary>Q: You run `kubectl create deployment web --image=nginx --replicas=3`. Which controllers act before the scheduler does?</summary>

A: The Deployment controller creates a ReplicaSet, then the ReplicaSet controller creates three pod objects. Both run inside kube-controller-manager. Only then does the scheduler see three unscheduled pods.
</details>

<details><summary>Q: If the single control plane node goes down, do the running user pods stop?</summary>

A: No. Containers on the workers keep running, because the kubelet and runtime are local. What you lose is the ability to change anything: no new pods, no rescheduling, no `kubectl`. That is the reason for HA control planes (Lesson 4).
</details>

## 🔗 References

- [Kubernetes Components](https://kubernetes.io/docs/concepts/overview/components/): one-page overview of every control-plane and node component
- [Cluster Architecture](https://kubernetes.io/docs/concepts/architecture/): how nodes and the control plane fit together
- [Nodes](https://kubernetes.io/docs/concepts/architecture/nodes/): node registration, status and heartbeats
- [Communication between Nodes and the Control Plane](https://kubernetes.io/docs/concepts/architecture/control-plane-node-communication/): which side opens which connection
- [Controllers](https://kubernetes.io/docs/concepts/architecture/controller/): the reconciliation loop explained
- [Container Runtime Interface (CRI)](https://kubernetes.io/docs/concepts/architecture/cri/): how the kubelet talks to containerd
- [Kubernetes Scheduler](https://kubernetes.io/docs/concepts/scheduling-eviction/kube-scheduler/): how a node is picked for a pod
- [Installing Addons](https://kubernetes.io/docs/concepts/cluster-administration/addons/): catalogue of network, DNS and other add-ons
- [Releases](https://kubernetes.io/releases/): current versions and the support window for each minor
