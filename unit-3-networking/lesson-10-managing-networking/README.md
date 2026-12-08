# Lesson 10 · Managing Networking

> **Unit 3** · **Exam domain:** Services & Networking (20 %) · **Course videos:** 5
> [⬅️ Unit 3](../README.md) · [Previous: Lesson 9](../lesson-09-managing-application-access/README.md) · [Next: Lesson 11](../../unit-4-storage/lesson-11-managing-storage/README.md)

NetworkPolicy is one of the most common exam tasks and one of the easiest to get subtly wrong. This lesson also covers the plumbing it depends on: the CNI plugin and cluster DNS.

## 🧭 Context: where this lesson fits

- **The problem:** [Lesson 9](../lesson-09-managing-application-access/README.md) made apps reachable. This lesson explains the layers underneath (how a pod gets its network, how names become IPs) and how to *limit* who may talk to whom.
- **Builds on:** the Calico install in [Lesson 2](../../unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md), the CRI/CNI/CSI idea from [Lesson 1](../../unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md), and Services from [Lesson 9.3](../lesson-09-managing-application-access/README.md#93-using-services-to-access-applications).
- **Leads to:** [Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md), where "node NotReady", "CoreDNS Pending" and "app cannot reach the database" are classic troubleshooting tasks rooted here.
- **On the exam:** "create a NetworkPolicy so that only pods with label X in namespace Y can reach app Z on port P", "deny all ingress in namespace N", "find the pod CIDR", "a pod cannot resolve a Service, fix it", "add an upstream DNS server to CoreDNS".

```mermaid
flowchart LR
  K["kubelet + container runtime"] -->|"CNI ADD"| PL["Network plugin<br/>Calico"]
  PL --> IP["pod gets IP and routes"]
  IP --> DNS["pod resolv.conf points to kube-dns"]
  DNS --> CD["CoreDNS answers Service names"]
  CD --> CONN["pod connects to Service"]
  NPOL["NetworkPolicy"] -.->|"enforced by the plugin"| CONN
```

## 🎯 Learning objectives

- Explain what the CNI is, where its config lives on a node, and where the pod CIDR comes from.
- Describe what happens when a pod starts: who calls the plugin and what the plugin does.
- Compare Flannel, Calico and Cilium and pick one that enforces NetworkPolicy.
- Resolve Services by short name and by FQDN, explain the search domains, and know when you need the FQDN.
- Write NetworkPolicies with `podSelector`, `namespaceSelector` and `ipBlock`, and predict AND vs OR.
- Build a default-deny policy without breaking DNS.
- Find and safely change the CoreDNS configuration (Corefile, forwarding).

## 📚 Notes

### 10.1 Managing the CNI and Network Plugins

**What it is.** The **Container Network Interface** (a CNCF spec) is the plug between the kubelet/container runtime and a network plugin, the same idea as the CRI (runtimes) and CSI (storage). It is used outside Kubernetes too.

| Interface | Plugs in | Examples |
|---|---|---|
| CRI | container runtime | containerd, CRI-O |
| CNI | pod networking | Calico, Cilium, Flannel |
| CSI | storage | NFS, cloud disks, Ceph |

**Why it exists.** Kubernetes should not favour one networking product. The CNI spec only defines *how* to ask for a network (a JSON config plus a binary called with `ADD` or `DEL`), so any plugin from the ecosystem can be dropped in.

- The CNI spec does no networking itself; the **plugin** does. Kubernetes stays neutral and lets you choose.
- Config on each node: `/etc/cni/net.d/` (Calico writes `10-calico.conflist` and `calico-kubeconfig`). Plugin binaries: `/opt/cni/bin/`.
- Some plugins keep everything in that directory; others (Calico) keep most settings in **CRDs**.
- The pod range starts as kubeadm's `networking.podSubnet`, which becomes `kube-controller-manager --cluster-cidr`. The plugin then manages it (Calico: the `IPPool`).
- Most plugins run an agent **DaemonSet**, one pod per node. Every node needs the agent, or pods on it get no network.

**How it works: what happens when a pod starts.**

```mermaid
sequenceDiagram
  participant KL as kubelet
  participant CR as containerd
  participant CF as CNI config dir
  participant PB as CNI plugin binary
  participant AG as plugin agent DaemonSet pod
  KL->>CR: create pod sandbox
  CR->>CR: create a network namespace for the pod
  CR->>CF: read the first config file
  CR->>PB: call with ADD, namespace path, pod name
  PB->>PB: create veth pair, one end in the pod
  PB->>PB: IPAM picks an IP from the node's pod block
  PB->>PB: set the pod route and node route
  PB-->>CR: result with the pod IP
  CR-->>KL: sandbox ready, pod IP reported
  AG->>AG: share routes with other nodes, enforce NetworkPolicy
```

Since dockershim was removed (1.24), the **container runtime** calls the plugin, not the kubelet itself. The kubelet reports the node `NotReady` (network not ready) until a CNI config file exists, which is why a fresh kubeadm node stays `NotReady` until you install the plugin.

What lives where on a node:

```mermaid
flowchart TB
  subgraph NODE["Each node"]
    D1["/etc/cni/net.d/<br/>10-calico.conflist, calico-kubeconfig"]
    D2["/opt/cni/bin/<br/>calico, calico-ipam, loopback, portmap"]
    AG["calico-node pod<br/>DaemonSet agent"]
  end
  subgraph API["Kubernetes API"]
    CRD["Calico CRDs<br/>IPPool, Installation"]
    KCM["kube-controller-manager<br/>--cluster-cidr"]
  end
  AG -->|"writes"| D1
  AG -->|"installs"| D2
  AG -->|"reads config"| CRD
  KCM -.->|"initial pod range"| CRD
```

**Choosing a plugin.** The main exam-relevant difference is NetworkPolicy support: a plugin that does not enforce it accepts your policies and silently ignores them.

| Plugin | Data path | NetworkPolicy | Notes |
|---|---|---|---|
| **Flannel** | VXLAN overlay (simple) | **no** (on its own) | easiest to run; pair with Calico policy ("Canal") if you need policies |
| **Calico** | BGP routing, or VXLAN / IPIP overlay, optional eBPF | **yes**, plus its own `GlobalNetworkPolicy` CRD | very common; this repo and the course use it |
| **Cilium** | eBPF in the kernel | **yes**, plus L7 (HTTP-aware) `CiliumNetworkPolicy` | can replace kube-proxy; Hubble for flow visibility |
| Weave Net | overlay | yes | no longer maintained; do not choose it today |

> 💡 On the exam the plugin is already installed. If a task says "the policy has no effect", check which plugin runs (`k get pods -A | grep -Ei 'calico|cilium|flannel'`).

```bash
k get pods -n calico-system -o wide                     # calico-node on every node
k get installation default -o yaml | grep -A5 ipPools   # operator config (Tigera operator installs)
k get ippools.crd.projectcalico.org -o yaml             # spec.cidr
grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml
sudo ls /etc/cni/net.d/ /opt/cni/bin/
sudo cat /etc/cni/net.d/10-calico.conflist      # plugin chain the kubelet/runtime calls
sudo cat /etc/cni/net.d/calico-kubeconfig       # how the plugin talks to the API server
```

What this proves: one agent pod per node, the pod range in the IPPool matches `--cluster-cidr`, and the node-local files are what the runtime actually executes.

Generic CNI spec and docs: the `containernetworking/cni` project on GitHub.

### 10.2 Understanding Service Auto-Registration and Kubernetes DNS

**What it is.** Cluster DNS gives every Service a name automatically ("auto-registration"), so apps connect to `webserver` instead of an IP.

**How it works.**

- **CoreDNS** pods run in `kube-system`, behind the Service `kube-dns` (default IP `10.96.0.10` with the default Service range).
- Every Service gets a DNS record automatically. CoreDNS's `kubernetes` plugin watches Services and EndpointSlices through the API, so there is nothing to register by hand.
- The kubelet writes the `kube-dns` IP into each pod's `/etc/resolv.conf` (pod `dnsPolicy: ClusterFirst`, the default).
- Same namespace: the **short name** works. Other namespace: use `<svc>.<ns>` or the FQDN.

A pod's `/etc/resolv.conf` in namespace `remote`:

```text
search remote.svc.cluster.local svc.cluster.local cluster.local
nameserver 10.96.0.10
options ndots:5
```

| Line | Meaning |
|---|---|
| `nameserver` | the ClusterIP of the `kube-dns` Service |
| `search` | suffixes tried in order for names that are not fully qualified; the first one is the pod's **own namespace** |
| `ndots:5` | a name with fewer than 5 dots goes through the search list first |

That search list explains every cross-namespace surprise:

```mermaid
flowchart TB
  Q["lookup webserver from a pod in namespace remote"] --> S1["try webserver.remote.svc.cluster.local"]
  S1 -->|"NXDOMAIN"| S2["try webserver.svc.cluster.local"]
  S2 -->|"NXDOMAIN"| S3["try webserver.cluster.local"]
  S3 -->|"NXDOMAIN"| F["bad address: the Service lives in default"]
  Q2["lookup webserver.default"] --> T1["try webserver.default.remote.svc.cluster.local"]
  T1 -->|"NXDOMAIN"| T2["try webserver.default.svc.cluster.local"]
  T2 -->|"found"| OK["10.96.x.x"]
```

So `webserver.default` works from any namespace (the second search suffix completes it), and the full FQDN `webserver.default.svc.cluster.local` always works.

The full resolution flow:

```mermaid
sequenceDiagram
  participant A as app in pod
  participant R as pod resolv.conf
  participant KD as kube-dns Service 10.96.0.10
  participant CD as CoreDNS pod
  participant API as kube-apiserver
  participant UP as upstream DNS
  A->>R: resolve webserver.default
  R->>KD: query with search suffix added
  KD->>CD: kube-proxy sends it to a CoreDNS pod
  CD->>CD: kubernetes plugin, answer from its watch cache
  API-->>CD: Services and EndpointSlices, watched continuously
  CD-->>A: ClusterIP of webserver
  A->>KD: resolve example.com
  CD->>UP: not a cluster name, forward plugin
  UP-->>A: public IP, cached by CoreDNS
```

| Record | Name |
|---|---|
| Service | `<svc>.<ns>.svc.cluster.local` |
| Pod | `<ip-with-dashes>.<ns>.pod.cluster.local` |
| StatefulSet pod (headless Service) | `<pod>.<svc>.<ns>.svc.cluster.local` |

| Service type | DNS answer |
|---|---|
| ClusterIP / NodePort / LoadBalancer | the ClusterIP (one A record) |
| Headless (`clusterIP: None`) | one A record per Ready pod |
| ExternalName | a CNAME to the external name |

The cluster domain (`cluster.local`) is set in the CoreDNS Corefile and the kubelet config.

```bash
k run webserver --image=nginx && k expose pod webserver --port=80
k run testpod --image=busybox -- sleep 3600
k exec -it testpod -- wget --spider --timeout=1 webserver          # same ns: short name works

k create ns remote
k run remotebox -n remote --image=busybox -- sleep 3600
k exec -n remote remotebox -- cat /etc/resolv.conf                 # search remote.svc.cluster.local ...
k exec -n remote remotebox -- nslookup webserver                   # fails: searched in "remote"
k exec -n remote remotebox -- nslookup webserver.default.svc.cluster.local   # works
```

`wget --spider` checks a URL exists without downloading it; `--timeout=1` makes a blocked connection fail fast.

> 💡 Read the error. `bad address` / `can't resolve` = DNS problem (wrong name or namespace). `download timed out` = the name resolved but the connection was dropped (often a NetworkPolicy). `connection refused` = reached the IP but nothing listens on that port.

### 10.3 Using NetworkPolicies to Manage Traffic Between Pods

**What it is.** A NetworkPolicy is a **namespaced firewall rule set based on labels**, not IPs. It says which traffic is *allowed* to or from the pods it selects.

**Why it exists.** By default every pod can reach every other pod in every namespace. That is convenient but means one compromised pod can reach your database. NetworkPolicies give least-privilege networking.

**How it works.**

- **Default is allow-all.** A pod selected by *no* policy accepts and sends everything.
- Once a pod is selected by a policy for a direction (`policyTypes: Ingress` / `Egress`), everything in that direction is **denied unless a rule allows it**.
- Rules are **allow-lists only** and are **additive**. Several policies on one pod never conflict; their allows are combined. There is no "deny" rule.
- Policies are **stateful**: if a connection is allowed, its reply traffic is allowed automatically. You do not write rules for return packets.
- A pod can always reach itself, and traffic between a pod and its own node (for example kubelet probes) is not blocked.
- `ingress` here means "incoming traffic", nothing to do with the Ingress resource. Egress (outgoing) policies exist too but are less common.
- Your CNI must enforce policies. Calico and Cilium do; Flannel alone does not, and the policy is then silently ignored. The plugin agent on each node turns policies into kernel rules.

```mermaid
flowchart TB
  P["packet arrives for pod X"] --> Q1{"Is pod X selected by any policy<br/>with policyTypes Ingress?"}
  Q1 -->|no| A1["allowed: default allow-all"]
  Q1 -->|yes| Q2{"Does any ingress rule of any<br/>such policy match the source and port?"}
  Q2 -->|yes| A2["allowed"]
  Q2 -->|no| D["dropped"]
```

The same flow applies to egress, with the destination instead of the source.

**Anatomy of a policy:**

```mermaid
flowchart LR
  NP["NetworkPolicy<br/>in namespace N"] --> PS["spec.podSelector<br/>WHICH pods in N are protected"]
  NP --> PT["spec.policyTypes<br/>Ingress, Egress"]
  NP --> IN["ingress from + ports<br/>WHO may connect in"]
  NP --> EG["egress to + ports<br/>WHERE pods may connect out"]
```

| Selector | Matches |
|---|---|
| `spec.podSelector` | the pods the policy **applies to** (in its own namespace); `{}` = all pods there |
| `from/to: podSelector` | peer pods **in the policy's namespace** |
| `from/to: namespaceSelector` | all pods in matching namespaces |
| `from/to: namespaceSelector` + `podSelector` (one item) | matching pods **in** matching namespaces |
| `from/to: ipBlock` | CIDR ranges (used for traffic from outside the cluster), with optional `except` |

| Field | Notes |
|---|---|
| `policyTypes` | if omitted: `Ingress` always, plus `Egress` when the policy has egress rules. Listing a type with no rules = deny all in that direction |
| `ports` | `protocol` (TCP default, UDP, SCTP), `port` (number or named port), optional `endPort` for a range |
| `ipBlock` | for IPs outside the cluster; pod IPs change, so select pods by label instead |

Course-style example: only pods labelled `access=true` may reach `app=nginx`. Start from a clean namespace (the course wipes `default` with `k delete all --all`, which deletes every Deployment, Service and pod there, so only do that on a practice cluster).

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: access-nginx
spec:
  podSelector:
    matchLabels:
      app: nginx
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          access: "true"
```

```bash
k apply -f access-nginx.yaml                         # the policy above
k run nginx --image=nginx --labels=app=nginx
k run busybox --image=busybox --labels=app=sleepy -- sleep 3600
k expose pod nginx --port=80
k exec busybox -- wget --spider --timeout=1 nginx    # download timed out
k label pod busybox access=true
k exec busybox -- wget --spider --timeout=1 nginx    # remote file exists
```

What this proves: the moment `nginx` is selected, unlabelled clients are dropped; adding the label opens access without touching the policy. Policies follow labels, not IPs.

```mermaid
flowchart LR
  B1["busybox<br/>app=sleepy"] -->|"dropped"| N["nginx<br/>app=nginx<br/>selected by access-nginx"]
  B2["busybox<br/>app=sleepy, access=true"] -->|"allowed"| N
```

### 10.4 Configuring NetworkPolicies to Manage Traffic Between Namespaces

**Scope.** A policy only affects pods **in its own namespace** (the namespace you create it in, or the current one). Put an ingress policy in the namespace of the **destination** pods. For egress, put it in the namespace of the **source** pods.

| Policy fragment | Meaning |
|---|---|
| `podSelector: {}` with `ingress: [{from: [{podSelector: {}}]}]` | allow from all pods in this namespace only; other namespaces blocked |
| `namespaceSelector: {}` + `podSelector: {access: "true"}` (one item) | pods labelled `access=true` in **any** namespace |
| `policyTypes: [Ingress]`, no `ingress` rules | deny all incoming |
| `ingress: [{}]` | allow all incoming (an empty rule matches everything) |

**AND vs OR**, the one-hyphen difference:

```yaml
# AND: one list item, two selectors -> pods labelled app=sleepybox1 IN namespace default
- namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: default}}
  podSelector:       {matchLabels: {app: sleepybox1}}

# OR: two list items -> pods labelled app=sleepybox1 in THIS namespace, OR any pod in namespace default
- podSelector:       {matchLabels: {app: sleepybox1}}
- namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: default}}
```

```mermaid
flowchart TB
  subgraph AND["One item, two selectors = AND"]
    A1["namespace default"] --> A3{"both true?"}
    A2["label app=sleepybox1"] --> A3
    A3 -->|yes| A4["allowed"]
  end
  subgraph OR["Two items = OR"]
    O1["label app=sleepybox1<br/>in the policy namespace"] --> O3{"either true?"}
    O2["any pod in namespace default"] --> O3
    O3 -->|yes| O4["allowed"]
  end
```

Most exam tasks want the **AND** form ("pod X from namespace Y"). Read the task wording carefully, then count the hyphens.

- Every namespace has the automatic label `kubernetes.io/metadata.name=<name>`, so you do not need to add your own label to select a namespace by name.
- A `podSelector` alone in `from` never matches pods in other namespaces. To admit pods from elsewhere you need a `namespaceSelector`.
- Test with the **FQDN** across namespaces. A short name that does not resolve ("bad address") looks like a blocked connection ("download timed out") if you do not read the error. DNS failure ≠ policy block.
- Do not memorise the YAML. Copy the example from the docs page "Network Policies" and trim it.

```bash
k get netpol -A
k describe netpol <name> -n <ns>          # shows the selectors in plain words
k get pods --show-labels -n <ns>          # does the selector really match?
k get ns --show-labels
```

The course's cross-namespace demo, in short:

```bash
k create ns nwp
k run nwp-nginx --image=nginx
k run nwp-busybox -n nwp --image=busybox -- sleep 3600
k expose pod nwp-nginx --port=80
k exec -n nwp nwp-busybox -- wget --spider --timeout=1 nwp-nginx            # bad address (DNS, wrong namespace)
k exec -n nwp nwp-busybox -- nslookup nwp-nginx                             # shows the search domains tried
k exec -n nwp nwp-busybox -- wget --spider --timeout=1 nwp-nginx.default.svc.cluster.local   # works

# allow only pods from the same namespace into "default"
cat <<'EOF' | k apply -f -
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: same-namespace-only
  namespace: default
spec:
  podSelector: {}
  ingress:
  - from:
    - podSelector: {}
EOF
k exec -n nwp nwp-busybox -- wget --spider --timeout=1 nwp-nginx.default.svc.cluster.local   # download timed out
k create deploy busybox --image=busybox -- sleep 3600                       # a client inside "default"
k exec deploy/busybox -- wget --spider --timeout=1 nwp-nginx                # works: same namespace
k delete netpol same-namespace-only                                         # do not leave it on "default"
```

```mermaid
flowchart LR
  subgraph NWP["namespace nwp"]
    BB["nwp-busybox"]
  end
  subgraph DEF["namespace default, policy same-namespace-only"]
    BD["busybox Deployment pod"]
    NG["nwp-nginx"]
  end
  BB -->|"dropped: other namespace"| NG
  BD -->|"allowed: same namespace"| NG
```

**Default deny egress breaks DNS.** If you deny egress, also allow UDP and TCP 53 to CoreDNS (see `default-deny-egress-allow-dns` in [`manifests/06-networkpolicy-patterns.yaml`](manifests/06-networkpolicy-patterns.yaml)).

Why: every connection by name starts with a DNS query to `kube-dns` in `kube-system`. A default-deny egress policy drops that query, so the app fails with a *name resolution* error even though the real destination may be allowed.

```mermaid
sequenceDiagram
  participant P as pod with default-deny egress
  participant D as CoreDNS in kube-system
  participant DB as db Service, egress allowed
  P->>D: DNS query for db, UDP 53
  Note over P,D: dropped unless egress to kube-dns port 53 is allowed
  P--xDB: never attempted, the name did not resolve
```

| Default policy | YAML core | Effect |
|---|---|---|
| deny all ingress | `podSelector: {}`, `policyTypes: [Ingress]` | nothing gets in |
| deny all egress | `podSelector: {}`, `policyTypes: [Egress]` | nothing gets out, **DNS included** |
| deny egress but DNS | the above plus `egress` to `kube-system` pods `k8s-app=kube-dns` on UDP/TCP 53 | names resolve, everything else blocked |
| allow all ingress | `podSelector: {}`, `ingress: [{}]` | explicit open (overrides nothing, since rules are additive) |

### 10.5 Managing CoreDNS

**What it is.** CoreDNS is the cluster DNS server, a small plugin-based DNS server. Its behaviour is a chain of plugins defined in a config file called the **Corefile**.

- CoreDNS is a **Deployment** in `kube-system` (label `k8s-app=kube-dns`), normally 2 replicas, behind the `kube-dns` Service. The Service keeps the old name for compatibility.
- CoreDNS pods stay **Pending** until a network plugin is installed. Pending CoreDNS on a new cluster = install the CNI.
- Config is the `coredns` **ConfigMap** (key `Corefile`). Changes such as an extra upstream forwarder or a custom zone go there.

```bash
k -n kube-system get deploy coredns
k -n kube-system get cm coredns -o yaml > coredns-backup.yaml   # back up before editing
k -n kube-system edit cm coredns
k -n kube-system rollout restart deploy coredns                 # pick up changes now (the reload plugin also re-reads it after a short delay)
k -n kube-system logs -l k8s-app=kube-dns
```

A kubeadm Corefile (abridged), plus an extra zone:

```text
.:53 {
    errors
    health
    ready
    kubernetes cluster.local in-addr.arpa ip6.arpa {   # answers cluster names
       pods insecure
       fallthrough in-addr.arpa ip6.arpa
    }
    prometheus :9153
    forward . /etc/resolv.conf                          # everything else: the node's resolvers
    cache 30
    loop
    reload
    loadbalance
}
example.internal:53 {                                   # extra zone sent to a specific DNS server
    forward . 10.1.2.3
}
```

| Plugin | Job |
|---|---|
| `errors` | log errors |
| `health` / `ready` | endpoints for the liveness and readiness probes |
| `kubernetes` | answer `*.cluster.local` names (and reverse lookups) from the Kubernetes API |
| `prometheus` | metrics on port 9153 |
| `forward . /etc/resolv.conf` | send every other name to the upstream resolvers (here: those of the node); replace with IPs like `forward . 8.8.8.8 1.1.1.1` to use specific servers |
| `cache 30` | cache answers for up to 30 seconds |
| `loop` | detect forwarding loops and stop (CoreDNS then crash-loops with a "loop detected" message) |
| `reload` | re-read the Corefile when the ConfigMap changes |
| `loadbalance` | shuffle the order of A records in answers |

How a query moves through the Corefile:

```mermaid
flowchart TB
  Q["query arrives on port 53"] --> Z{"Which server block<br/>matches the zone?"}
  Z -->|"example.internal"| F2["forward to 10.1.2.3"]
  Z -->|"anything else, block ."| C{"in cache?"}
  C -->|yes| ANS["answer"]
  C -->|no| K{"cluster.local name?"}
  K -->|yes| KP["kubernetes plugin answers from the API"]
  K -->|no| FW["forward to upstream resolvers"]
  KP --> ANS
  FW --> ANS
```

The most specific zone wins, which is how you send a private domain (a "stub domain") to an internal DNS server while everything else uses the normal upstream.

> ⚠️ A typo in the Corefile crash-loops CoreDNS, and every DNS lookup in the cluster fails. Keep the backup.

> 💡 Check a change end to end: edit, `rollout restart`, watch the pods become Ready, read `logs -l k8s-app=kube-dns`, then `nslookup` from a test pod.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k get pods -n calico-system -o wide` | CNI agent pods, one per node |
| `k get ippools.crd.projectcalico.org -o yaml` | Calico pod CIDR |
| `k get installation default -o yaml` | Tigera operator's Calico config |
| `grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml` | pod CIDR given to the controller manager |
| `sudo ls /etc/cni/net.d/` / `sudo cat /etc/cni/net.d/10-calico.conflist` | CNI config on a node |
| `ls /opt/cni/bin/` | CNI plugin binaries |
| `k -n kube-system get svc kube-dns` | the cluster DNS Service IP |
| `k get cm -n kube-system coredns -o yaml` | the Corefile |
| `k run NAME --image=nginx` / `k expose pod NAME --port=80` | quick test server + Service |
| `k run NAME --image=busybox -- sleep 3600` | client pod to test from |
| `k exec -it POD -- wget --spider --timeout=1 SVC` | does the URL answer? (no download) |
| `k exec POD -- cat /etc/resolv.conf` | nameserver and search domains |
| `k exec POD -- nslookup SVC.NS.svc.cluster.local` | resolve a Service FQDN |
| `k create ns NAME` | namespace for cross-namespace tests |
| `k get all` / `k delete all --all` | list / wipe workloads in the current namespace (practice clusters only) |
| `k apply -f policy.yaml` / `k delete -f policy.yaml` | create / remove a NetworkPolicy |
| `k label pod POD access=true` | make a pod match a policy rule |
| `k label ns NAME key=value` | custom namespace label (usually not needed: use `kubernetes.io/metadata.name`) |
| `k create deploy busybox --image=busybox -- sleep 3600` | client Deployment with a command |
| `k get netpol -A` / `k describe netpol NAME -n NS` | list / read policies |
| `k get pods --show-labels` / `k get ns --show-labels` | check what selectors will match |
| `k -n kube-system edit cm coredns` | change the CoreDNS config |
| `k -n kube-system rollout restart deploy coredns` | reload CoreDNS now |
| `k -n kube-system logs -l k8s-app=kube-dns` | CoreDNS errors (e.g. a bad Corefile) |

## 📖 Key terms

| Term | Meaning |
|---|---|
| CNI | Container Network Interface: the CNCF spec for how runtimes ask a plugin to set up pod networking |
| Network plugin | the program that implements the CNI (Calico, Cilium, Flannel) |
| `/etc/cni/net.d/` | node directory with the CNI config the runtime reads |
| `/opt/cni/bin/` | node directory with the CNI plugin binaries |
| IPAM | IP address management: the part of the plugin that hands out pod IPs |
| Pod CIDR / `--cluster-cidr` | the address range for pods (kubeadm `podSubnet`) |
| IPPool | Calico CRD holding the pod CIDR and encapsulation mode |
| veth pair | virtual cable: one end in the pod, one on the node |
| CoreDNS | the cluster DNS server (Deployment in `kube-system`) |
| kube-dns | the Service in front of CoreDNS, usually `10.96.0.10` |
| Corefile | CoreDNS configuration, stored in the `coredns` ConfigMap |
| `forward` plugin | sends non-cluster names to upstream DNS servers |
| FQDN | fully qualified name, e.g. `web.default.svc.cluster.local` |
| Search domains | suffixes in `resolv.conf` tried for short names; the first is the pod's namespace |
| `ndots` | resolver option: names with fewer dots go through the search list first |
| NetworkPolicy | namespaced, label-based allow-list for pod ingress and/or egress |
| Isolated pod | a pod selected by at least one policy for a direction; only allowed traffic passes |
| `podSelector` | in `spec`: which pods the policy protects; in `from`/`to`: peer pods in the same namespace |
| `namespaceSelector` | selects peer pods by their namespace's labels |
| `ipBlock` | selects peers by CIDR, with optional `except` |
| `policyTypes` | which directions (Ingress, Egress) the policy isolates |
| `kubernetes.io/metadata.name` | automatic namespace label holding the namespace name |
| Default deny | `podSelector: {}` plus a policy type with no rules |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Calico from a single manifest, `calico-node` pods in `kube-system` | This repo installs Calico with the **Tigera operator**; its pods are in **`calico-system`**, and pool settings start in the `Installation` resource | the operator is Calico's recommended install |
| `kubectl get ippools` | `k get ippools.crd.projectcalico.org` (the short name works only when it is unambiguous; with the Calico API server installed you also get `projectcalico.org/v3` IPPools) | two API groups can serve the same kind name |
| Weave as the example of a plugin without policy support | Weave Net is no longer maintained. Use **Flannel** as the example of a plugin that does not enforce policy; Calico or Cilium do | Weaveworks shut down in 2024 |
| Labels the `default` namespace by hand (`project=myproject`) to select it | Select it with the automatic label `kubernetes.io/metadata.name: default` | every namespace has had this label automatically since 1.22 (GA) |
| "CNI is used when starting the kubelet" | The **container runtime** (containerd, CRI-O) reads `/etc/cni/net.d` and calls the plugin when it creates a pod sandbox; the kubelet only asks the runtime | dockershim, which made the kubelet call CNI directly, was removed in 1.24 |
| Nothing else significant | NetworkPolicy (`networking.k8s.io/v1`) and CoreDNS management work the same in 1.37 | stable APIs |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 10 lab: Using NetworkPolicies](lesson-10-lab-using-networkpolicies.md) | course lab | 7 min |
| [DNS (CoreDNS) and the CNI](extra-lab-dns-and-cni.md) | extra practice | 5 min |

## ⚠️ Common mistakes

- Writing an AND as an OR (an extra `-`) or the reverse.
- Putting the ingress policy in the **source** namespace instead of the destination namespace.
- Listing `Egress` in `policyTypes` with no egress rules (for example after copying the docs example): that silently denies all outgoing traffic, DNS included.
- Default-deny egress without a DNS exception.
- Testing across namespaces with the short Service name and blaming the policy for a DNS failure.
- Quoting: label values like `true` must be strings in YAML (`access: "true"`).
- Testing on a CNI that does not enforce policy, then believing it works.
- Editing the CoreDNS ConfigMap without a backup.
- Expecting a policy to "deny" something: policies only allow. To block, select the pod and leave the traffic out of every rule.

## ✅ Self-check

<details><summary>Q: A new kubeadm cluster shows all nodes NotReady and CoreDNS Pending. What is the single fix, and why does it fix both?</summary>

A: Install a network plugin. The kubelet reports the node NotReady while no CNI config exists in `/etc/cni/net.d`, and CoreDNS cannot be scheduled and started without pod networking. Once the plugin's DaemonSet writes its config, nodes turn Ready and CoreDNS starts.
</details>

<details><summary>Q: Who actually executes the CNI plugin binary when a pod starts, and what does the plugin do?</summary>

A: The container runtime (containerd or CRI-O), when the kubelet asks it to create the pod sandbox. The plugin creates the pod's interface (veth pair), assigns an IP through IPAM and sets the routes, then returns the IP.
</details>

<details><summary>Q: You write a NetworkPolicy in a cluster running Flannel only. `k apply` succeeds. Is traffic restricted?</summary>

A: No. The API server stores the policy, but Flannel does not enforce NetworkPolicy, so it is silently ignored. You need a plugin such as Calico or Cilium.
</details>

<details><summary>Q: From namespace `remote`, `nslookup webserver` fails but `nslookup webserver.default` works. Explain.</summary>

A: The search list starts with `remote.svc.cluster.local`, so the short name is tried as `webserver.remote.svc.cluster.local` and similar, none of which exist. With `webserver.default`, the second search suffix `svc.cluster.local` completes it to `webserver.default.svc.cluster.local`, which exists.
</details>

<details><summary>Q: Pod `db` has no NetworkPolicy. You add a policy that selects `db` and allows ingress from `app=api`. What happens to traffic from `app=web`?</summary>

A: It is now dropped. Before, `db` was not selected by any policy (allow-all). Once selected for Ingress, only explicitly allowed traffic passes, and `app=web` is not in any rule.
</details>

<details><summary>Q: Two policies select the same pod: one allows port 80 from `app=a`, the other allows port 443 from `app=b`. Which traffic is allowed?</summary>

A: Both: `app=a` on port 80 and `app=b` on port 443. Policies are additive; their allow rules are combined and never conflict.
</details>

<details><summary>Q: In `from`, what is the difference between one item with `namespaceSelector` and `podSelector`, and two items with one selector each?</summary>

A: One item = AND: pods with that label inside the matching namespaces. Two items = OR: pods with that label in the policy's own namespace, or any pod in the matching namespaces.
</details>

<details><summary>Q: You apply default-deny egress in namespace `shop`. Now every app reports "could not resolve host" even for allowed destinations. Why, and what is the fix?</summary>

A: DNS queries to CoreDNS are egress traffic too and are now dropped. Add an egress rule to pods `k8s-app=kube-dns` in namespace `kube-system` (selected with `kubernetes.io/metadata.name: kube-system`) on UDP and TCP port 53.
</details>

<details><summary>Q: Where does the NetworkPolicy go that protects pods in `restricted` from ingress, and where would an egress policy for clients in `default` go?</summary>

A: The ingress policy goes in `restricted` (destination namespace). The egress policy goes in `default` (source namespace). A policy only selects pods in its own namespace.
</details>

<details><summary>Q: Your company needs `corp.internal` names resolved by DNS server 10.1.2.3. Where and how do you configure that?</summary>

A: In the `coredns` ConfigMap in `kube-system`: add a server block `corp.internal:53 { forward . 10.1.2.3 }` to the Corefile, back up first, then restart or wait for the reload plugin and test with `nslookup` from a pod.
</details>

## 🔗 References

- [Network Plugins](https://kubernetes.io/docs/concepts/extend-kubernetes/compute-storage-net/network-plugins/): how Kubernetes uses CNI plugins and their requirements
- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the network model and how plugins implement it
- [Installing Addons](https://kubernetes.io/docs/concepts/cluster-administration/addons/): list of networking and network policy add-ons (Calico, Cilium, Flannel and others)
- [DNS for Services and Pods](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/): record formats, search domains, `dnsPolicy`
- [Customizing DNS Service](https://kubernetes.io/docs/tasks/administer-cluster/dns-custom-nameservers/): the Corefile, its plugins, stub domains and upstream forwarding
- [Debugging DNS Resolution](https://kubernetes.io/docs/tasks/administer-cluster/dns-debugging-resolution/): step-by-step checks when names do not resolve
- [Using CoreDNS for Service Discovery](https://kubernetes.io/docs/tasks/administer-cluster/coredns/): CoreDNS installation and kubeadm specifics
- [Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): the spec, AND vs OR, default policies (the page to copy from in the exam)
- [Declare Network Policy](https://kubernetes.io/docs/tasks/administer-cluster/declare-network-policy/): hands-on walkthrough of a first policy
