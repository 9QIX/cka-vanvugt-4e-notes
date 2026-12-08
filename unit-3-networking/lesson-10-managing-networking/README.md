# Lesson 10 · Managing Networking

> **Unit 3** · **Exam domain:** Services & Networking (20 %) · **Course videos:** 5
> [⬅️ Unit 3](../README.md) · [Previous: Lesson 9](../lesson-09-managing-application-access/README.md) · [Next: Lesson 11](../../unit-4-storage/lesson-11-managing-storage/README.md)

NetworkPolicy is one of the most common exam tasks and one of the easiest to get subtly wrong. This lesson also covers the plumbing it depends on: the CNI plugin and cluster DNS.

## 🎯 Learning objectives

- Explain what the CNI is, where its config lives on a node, and where the pod CIDR comes from.
- Resolve Services by short name and by FQDN, and know when you need the FQDN.
- Write NetworkPolicies with `podSelector`, `namespaceSelector` and `ipBlock`, and predict AND vs OR.
- Build a default-deny policy without breaking DNS.
- Find and safely change the CoreDNS configuration.

## 📚 Notes

### 10.1 Managing the CNI and Network Plugins

The **Container Network Interface** (a CNCF spec) is the plug between the kubelet/container runtime and a network plugin, the same idea as the CRI (runtimes) and CSI (storage).

| Interface | Plugs in | Examples |
|---|---|---|
| CRI | container runtime | containerd, CRI-O |
| CNI | pod networking | Calico, Cilium, Flannel |
| CSI | storage | NFS, cloud disks, Ceph |

- The CNI spec does no networking itself; the **plugin** does. Kubernetes stays neutral and lets you choose.
- Config on each node: `/etc/cni/net.d/` (Calico writes `10-calico.conflist` and `calico-kubeconfig`). Plugin binaries: `/opt/cni/bin/`.
- Some plugins keep everything in that directory; others (Calico) keep most settings in **CRDs**.
- The pod range starts as kubeadm's `networking.podSubnet`, which becomes `kube-controller-manager --cluster-cidr`. The plugin then manages it (Calico: the `IPPool`).
- Most plugins run an agent **DaemonSet**, one pod per node.

```bash
k get pods -n calico-system -o wide                     # calico-node on every node
k get installation default -o yaml | grep -A5 ipPools   # operator config (Tigera operator installs)
k get ippools.crd.projectcalico.org -o yaml             # spec.cidr
grep cluster-cidr /etc/kubernetes/manifests/kube-controller-manager.yaml
sudo ls /etc/cni/net.d/ /opt/cni/bin/
sudo cat /etc/cni/net.d/10-calico.conflist      # plugin chain the kubelet/runtime calls
sudo cat /etc/cni/net.d/calico-kubeconfig       # how the plugin talks to the API server
```

Generic CNI spec and docs: the `containernetworking/cni` project on GitHub.

### 10.2 Understanding Service Auto-Registration and Kubernetes DNS

- **CoreDNS** pods run in `kube-system`, behind the Service `kube-dns` (default IP `10.96.0.10` with the default Service range).
- Every Service gets a DNS record automatically. The kubelet writes the `kube-dns` IP into each pod's `/etc/resolv.conf`.
- Same namespace: the **short name** works. Other namespace: use `<svc>.<ns>` or the FQDN.

| Record | Name |
|---|---|
| Service | `<svc>.<ns>.svc.cluster.local` |
| Pod | `<ip-with-dashes>.<ns>.pod.cluster.local` |
| StatefulSet pod (headless Service) | `<pod>.<svc>.<ns>.svc.cluster.local` |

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

### 10.3 Using NetworkPolicies to Manage Traffic Between Pods

A NetworkPolicy is a **namespaced firewall rule set based on labels**, not IPs.

- **Default is allow-all.** A pod selected by *no* policy accepts and sends everything.
- Once a pod is selected by a policy for a direction (`policyTypes: Ingress` / `Egress`), everything in that direction is **denied unless a rule allows it**.
- Rules are **allow-lists only** and are **additive**. Several policies on one pod never conflict; their allows are combined.
- `ingress` here means "incoming traffic", nothing to do with the Ingress resource.
- Your CNI must enforce policies. Calico and Cilium do; Flannel alone does not, and the policy is then silently ignored.

| Selector | Matches |
|---|---|
| `spec.podSelector` | the pods the policy **applies to** (in its own namespace); `{}` = all pods there |
| `from/to: podSelector` | peer pods **in the policy's namespace** |
| `from/to: namespaceSelector` | all pods in matching namespaces |
| `from/to: namespaceSelector` + `podSelector` (one item) | matching pods **in** matching namespaces |
| `from/to: ipBlock` | CIDR ranges (used for traffic from outside the cluster) |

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

### 10.4 Configuring NetworkPolicies to Manage Traffic Between Namespaces

A policy only affects pods **in its own namespace**. Put an ingress policy in the namespace of the **destination** pods.

| Policy fragment | Meaning |
|---|---|
| `podSelector: {}` with `ingress: [{from: [{podSelector: {}}]}]` | allow from all pods in this namespace only; other namespaces blocked |
| `namespaceSelector: {}` + `podSelector: {access: "true"}` (one item) | pods labelled `access=true` in **any** namespace |
| `policyTypes: [Ingress]`, no `ingress` rules | deny all incoming |

**AND vs OR**, the one-hyphen difference:

```yaml
# AND: one list item, two selectors -> pods labelled app=sleepybox1 IN namespace default
- namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: default}}
  podSelector:       {matchLabels: {app: sleepybox1}}

# OR: two list items -> pods labelled app=sleepybox1 in THIS namespace, OR any pod in namespace default
- podSelector:       {matchLabels: {app: sleepybox1}}
- namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: default}}
```

Most exam tasks want the **AND** form ("pod X from namespace Y").

- Every namespace has the automatic label `kubernetes.io/metadata.name=<name>`, so you do not need to add your own label to select a namespace by name.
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

**Default deny egress breaks DNS.** If you deny egress, also allow UDP and TCP 53 to CoreDNS (see `default-deny-egress-allow-dns` in [`manifests/06-networkpolicy-patterns.yaml`](manifests/06-networkpolicy-patterns.yaml)).

### 10.5 Managing CoreDNS

- CoreDNS is a **Deployment** in `kube-system` (label `k8s-app=kube-dns`).
- CoreDNS pods stay **Pending** until a network plugin is installed. Pending CoreDNS on a new cluster = install the CNI.
- Config is the `coredns` **ConfigMap** (key `Corefile`). Changes such as an extra upstream forwarder or a custom zone go there.

```bash
k -n kube-system get deploy coredns
k -n kube-system get cm coredns -o yaml > coredns-backup.yaml   # back up before editing
k -n kube-system edit cm coredns
k -n kube-system rollout restart deploy coredns                 # pick up changes now (the reload plugin also re-reads it after a short delay)
k -n kube-system logs -l k8s-app=kube-dns
```

```text
.:53 {
    errors
    health
    kubernetes cluster.local in-addr.arpa ip6.arpa {   # answers cluster names
       pods insecure
       fallthrough in-addr.arpa ip6.arpa
    }
    forward . /etc/resolv.conf                          # everything else: the node's resolvers
    cache 30
    loop
    reload
}
example.internal:53 {                                   # extra zone sent to a specific DNS server
    forward . 10.1.2.3
}
```

> ⚠️ A typo in the Corefile crash-loops CoreDNS, and every DNS lookup in the cluster fails. Keep the backup.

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

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Calico from a single manifest, `calico-node` pods in `kube-system` | This repo installs Calico with the **Tigera operator**; its pods are in **`calico-system`**, and pool settings start in the `Installation` resource | the operator is Calico's recommended install |
| `kubectl get ippools` | `k get ippools.crd.projectcalico.org` (the short name works only when it is unambiguous; with the Calico API server installed you also get `projectcalico.org/v3` IPPools) | two API groups can serve the same kind name |
| Weave as the example of a plugin without policy support | Weave Net is no longer maintained. Use **Flannel** as the example of a plugin that does not enforce policy; Calico or Cilium do | Weaveworks shut down in 2024 |
| Labels the `default` namespace by hand (`project=myproject`) to select it | Select it with the automatic label `kubernetes.io/metadata.name: default` | every namespace has had this label automatically since 1.22 (GA) |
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
