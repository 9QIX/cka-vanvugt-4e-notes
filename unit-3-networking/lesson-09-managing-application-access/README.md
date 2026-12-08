# Lesson 9 · Managing Application Access

> **Unit 3** · **Exam domain:** Services & Networking (20 %) · **Course videos:** 10
> [⬅️ Unit 3](../README.md) · [Previous: Lesson 8](../../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) · [Next: Lesson 10](../lesson-10-managing-networking/README.md)

Almost every exam has a task that ends with "make the app reachable": a Service, an Ingress rule or a Gateway API route. This lesson is the whole path from a client to a pod, and how to test it fast.

## 🧭 Context: where this lesson fits

- **The problem:** pods are disposable. They get a new IP every time they are recreated, and a Deployment may run 1 or 50 of them. Clients need one stable address, inside and outside the cluster, that keeps working while pods come and go.
- **What you already have:** a cluster with a network plugin from [Lesson 2](../../unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md), Deployments from [Lesson 6](../../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) and Helm from [Lesson 7](../../unit-2-workloads-scheduling/lesson-07-using-templating-tools/README.md) (used here to install controllers).
- **What this lesson adds:** the layers of the network, Services (the stable front door), Ingress and Gateway API (HTTP routing by host and path), and `port-forward` (a quick test tunnel).
- **What comes next:** [Lesson 10](../lesson-10-managing-networking/README.md) goes under the hood (CNI, DNS) and adds NetworkPolicy to *restrict* traffic. [Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) reuses the request path from this lesson as a troubleshooting checklist.
- **On the exam:** "expose Deployment X on NodePort 30080", "create an Ingress so that host Y path /Z goes to Service S", "create a Gateway and HTTPRoute for host Y", "add TLS with Secret T", "the Service has no endpoints, fix it".

```mermaid
flowchart LR
  U[External user] -->|"DNS or LB"| E{"Entry point"}
  E -->|"any TCP or UDP"| NP["NodePort or LoadBalancer Service"]
  E -->|"HTTP or HTTPS"| C["Ingress or Gateway controller"]
  C --> S["ClusterIP Service"]
  NP --> P1((Pod))
  S --> P1
  S --> P2((Pod))
  T["k port-forward"] -.->|"test tunnel via API server"| P2
```

## 🎯 Learning objectives

- Describe the network layers in a cluster and which component builds each one.
- Expose a workload with a `ClusterIP` or `NodePort` Service and explain `port`, `targetPort` and `nodePort`.
- Explain how kube-proxy and EndpointSlices turn a Service into working load balancing.
- Route a host name or path to a Service with an Ingress, using the right `ingressClassName` and `pathType`.
- Test any app with `kubectl port-forward`, without exposing it.
- Build a `Gateway` + `HTTPRoute` for HTTP, then add TLS termination with a `kubernetes.io/tls` Secret.
- Explain why Gateway API is replacing Ingress, and who owns which Gateway API object.

## 📚 Notes

### 9.1 Exploring Kubernetes Networking

**What it is.** Kubernetes networking is not one network but several layers, each solved by a different component. Knowing which component owns which layer tells you where to look when something breaks.

**The Kubernetes network model.** Kubernetes does not ship a network, it ships *rules* that any network must follow:

| Rule | What it means in practice |
|---|---|
| Every pod gets its own IP | no port juggling between pods; two pods can both listen on port 80 |
| Pods reach all other pods **without NAT** | a pod sees the real source IP of the pod that called it, on any node |
| Nodes (and their agents, like the kubelet) reach all pods | health probes and `kubectl exec` work |
| Containers in one pod share one IP | they talk over `localhost`, and must not use the same port |

The result is a **flat pod network**: from a pod's point of view, every other pod is one hop away, whatever node it runs on. The network plugin (CNI) builds this; Kubernetes itself only checks that pods get an IP.

Traffic moves on four levels, and each one has a different owner:

| Level | Implemented by |
|---|---|
| Container ↔ container (same pod) | shared network namespace, `localhost` (really inter-process communication, no routing) |
| Pod ↔ pod (any node) | the **network plugin** (CNI), e.g. Calico |
| Pod ↔ Service | the **Service** resource (kube-proxy programs the rules) |
| External user ↔ Service | `NodePort` / `LoadBalancer` Services, **Ingress** or **Gateway API** |

Three IP ranges exist in a kubeadm cluster:

| Network | Who sets it | This repo's lab default |
|---|---|---|
| Node network | your hypervisor / LAN | `192.168.56.0/24` (Vagrant) |
| Service (cluster) network | `kube-apiserver --service-cluster-ip-range` | `10.96.0.0/12` |
| Pod network | the CNI plugin, from the kubeadm `podSubnet` | `10.244.0.0/16` |

The three ranges must **not overlap** with each other. If the pod range overlaps the LAN, pods cannot reach hosts on the LAN that share those addresses.

```mermaid
flowchart TB
  subgraph EXT["Node network (LAN), owned by your infrastructure"]
    N1["node1 192.168.56.11"]
    N2["node2 192.168.56.12"]
  end
  subgraph POD["Pod network, owned by the CNI plugin"]
    PA["pod 10.244.1.5"]
    PB["pod 10.244.2.7"]
  end
  subgraph SVC["Service network, owned by the API server"]
    S1["Service 10.96.14.20"]
  end
  N1 --- PA
  N2 --- PB
  S1 -.->|"kube-proxy rules"| PA
  S1 -.->|"kube-proxy rules"| PB
```

The Service network is special: no interface on any machine carries those IPs. A ClusterIP is a **virtual IP** that exists only as packet-rewriting rules on every node (see 9.3).

The overall picture of how a user reaches an app:

```mermaid
flowchart LR
  U[User] --> DNS["DNS or external LB"]
  DNS -->|"node-ip:nodePort"| NP[NodePort Service]
  DNS -->|"host name"| CTRL["Ingress or Gateway controller"]
  CTRL --> SVC[ClusterIP Service]
  NP --> P1((Pod))
  SVC --> P1
  SVC --> P2((Pod))
```

- `ClusterIP` is the default, so a new Service is reachable **only inside the cluster**. Secure by default.
- A `NodePort` opens the same port on every node and works for any TCP/UDP protocol. In production an external load balancer (outside Kubernetes) receives the users' traffic and spreads it over the nodes.
- Ingress and Gateway API are **HTTP(S) reverse proxies** with host and path routing (one IP, many virtual host names). They need a **controller** that you install separately; the API objects alone do nothing. The Ingress object is the controller's configuration file, stored in etcd instead of on disk.
- A typical microservice app: the backend gets a ClusterIP Service (internal only), the frontend gets a NodePort, Ingress or Gateway route (public).

> 💡 Run one HTTP entry controller per set of ports. Two controllers fighting over the same node ports or host names give confusing results. In this repo's lab, Traefik (Ingress) uses NodePorts 30080/30443 and NGINX Gateway Fabric gets its own NodePorts, so they do not clash.

### 9.2 Understanding Network Plugins

**What it is.** A network plugin is the add-on that actually implements the pod network: it gives each pod an interface and an IP, and makes pod-to-pod traffic work between nodes.

**Why it exists.** Networks differ a lot (cloud VPCs, bare metal, BGP routers, overlays). Kubernetes stays neutral and lets the ecosystem compete. The price: vanilla Kubernetes ships **no** network plugin.

- Nodes stay `NotReady` and CoreDNS stays `Pending` until you install one.
- Plugins differ in features. Calico and Cilium enforce NetworkPolicy; Flannel on its own does not. Calico is popular largely because of its policy support.
- Plugins often add their own API types as **CRDs** (custom resource definitions, which extend the Kubernetes API). Calico's address range lives in an `IPPool`.

**How pod-to-pod traffic crosses nodes.** Each node gets a slice of the pod range. When a pod on node 1 talks to a pod on node 2, the plugin either *encapsulates* the packet (overlay) or *routes* it (no wrapping). The pod IPs stay unchanged end to end: no NAT.

```mermaid
flowchart LR
  subgraph NODE1["node1, pods 10.244.1.0/24"]
    A["pod A 10.244.1.5"] --> V1["veth + node routing"]
  end
  subgraph NODE2["node2, pods 10.244.2.0/24"]
    V2["veth + node routing"] --> B["pod B 10.244.2.7"]
  end
  V1 -->|"overlay: wrap in VXLAN or IPIP<br/>routed: plain packet via BGP routes"| V2
```

| Approach | How | Examples | Trade-off |
|---|---|---|---|
| Overlay | wrap the pod packet inside a node-to-node packet (VXLAN, IP-in-IP) | Flannel (VXLAN), Calico (VXLAN or IPIP mode) | works on any network, small overhead per packet |
| Routed (underlay) | tell the network where each node's pod range is, often with BGP | Calico (BGP mode), cloud VPC-native plugins | no wrapping, but the network must accept the routes |
| eBPF | programs in the Linux kernel handle forwarding and policy | Cilium, Calico eBPF mode | fast, rich features, needs a recent kernel |

```bash
k get crd | grep -i calico                       # Calico's custom resources
k get ippools.crd.projectcalico.org -o yaml      # spec.cidr = pod address range
k get pods -A -o wide                            # pod IPs come from that range
ps aux | grep -o -- '--service-cluster-ip-range=[^ ]*'   # Service range (on the control plane)
grep service-cluster-ip-range /etc/kubernetes/manifests/kube-apiserver.yaml
```

What this proves: pod IPs come from the plugin's pool, Service IPs come from the API server's flag. Two different owners, two different ranges. Both can be changed, but you rarely need to.

More on the CNI itself and how to choose a plugin in [Lesson 10.1](../lesson-10-managing-networking/README.md#101-managing-the-cni-and-network-plugins).

### 9.3 Using Services to Access Applications

**What it is.** A Service gives a stable virtual IP and DNS name to a changing set of pods, picked by **label selector**, and load balances across them. Typically one Deployment has one Service: the single entry point for all its replicas.

**Why it exists.** Pod IPs change on every restart, rescheduling or scale event. Clients should never track pod IPs. They talk to the Service; Kubernetes keeps the list of pods behind it up to date.

**How it works.** Three cooperating pieces:

1. The **Service** object stores the selector and ports. The API server assigns a ClusterIP from the Service range.
2. The **EndpointSlice controller** (in kube-controller-manager) watches Services and pods. For each Service it writes **EndpointSlice** objects listing the IPs and ports of the matching pods, and marks which ones are Ready.
3. **kube-proxy** (a DaemonSet, one per node) watches Services and EndpointSlices and programs the node's kernel (iptables or nftables rules) so that packets for `ClusterIP:port` are rewritten (DNAT) to one of the Ready pod IPs.

```mermaid
sequenceDiagram
  participant U as You
  participant API as kube-apiserver
  participant EC as EndpointSlice controller
  participant KP as kube-proxy on every node
  U->>API: create Service with selector app=webshop
  API-->>U: ClusterIP assigned from the Service range
  EC->>API: watch Services and Pods
  EC->>API: write EndpointSlice with Ready pod IPs
  KP->>API: watch Services and EndpointSlices
  KP->>KP: program iptables or nftables DNAT rules
  Note over KP: a pod becomes NotReady, the slice is updated, the rules follow
```

No process listens on the ClusterIP. The "load balancer" is the kernel picking a rule at random per connection. That is why `ping <ClusterIP>` usually fails while `curl <ClusterIP>:<port>` works: only the configured ports are rewritten.

| Type | Reachable from | Use |
|---|---|---|
| `ClusterIP` (default) | inside the cluster | internal traffic, backends behind Ingress/Gateway |
| `NodePort` | `<any-node-ip>:30000-32767` | quick external access, labs |
| `LoadBalancer` | external IP from a cloud or MetalLB | production on cloud |
| `ExternalName` | DNS CNAME to an outside host | alias for an external service |
| Headless (`clusterIP: None`) | DNS returns pod IPs | StatefulSets |

The types build on each other: a `NodePort` Service also has a ClusterIP, and a `LoadBalancer` Service also has a NodePort and a ClusterIP. `ExternalName` and headless are the exceptions: no virtual IP, no kube-proxy, only DNS.

**The traffic path for each type:**

```mermaid
flowchart LR
  subgraph CIP["ClusterIP"]
    C1["client pod"] -->|"10.96.x.x:80"| K1["kube-proxy rules on client node"] --> P1((pod))
  end
  subgraph NPT["NodePort"]
    C2["external client"] -->|"any-node-ip:30080"| K2["kube-proxy rules on that node"] --> P2((pod on any node))
  end
  subgraph LBT["LoadBalancer"]
    C3["external client"] -->|"public IP:80"| LB["cloud LB or MetalLB"] -->|"node:nodePort"| K3["kube-proxy rules"] --> P3((pod))
  end
```

| Type | Path | Notes |
|---|---|---|
| ClusterIP | client pod → rules on its own node → pod | stays inside the cluster |
| NodePort | client → any node's IP on the nodePort → rules → pod (maybe on another node) | the pod may not be on the node you hit; the packet is forwarded over the pod network |
| LoadBalancer | client → external LB → a node's nodePort → rules → pod | the cloud controller manager creates the LB; on bare metal use MetalLB or similar |
| ExternalName | client asks DNS → gets a CNAME (e.g. `db.example.com`) → connects directly | no selector, no endpoints, no proxying |
| Headless | client asks DNS → gets the pod IPs → connects straight to a pod | used by StatefulSets for stable per-pod names |

For the exam, `ClusterIP` and `NodePort` matter most.

| Field | Where it lives |
|---|---|
| `port` | on the Service's cluster IP |
| `targetPort` | on the **container** (must match what the app listens on) |
| `nodePort` | on every node (NodePort/LoadBalancer only) |

The chain is `nodePort` → `port` → `targetPort`: a client hits `node:32266`, which maps to the Service `port` 80, which is delivered to the container's `targetPort` 80.

```bash
k create deploy webshop --image=nginx --replicas=3
k get pods -l app=webshop -o wide
k expose deploy webshop --type=NodePort --port=80          # targetPort defaults to port
k describe svc webshop                                     # Port, TargetPort, NodePort, Endpoints
k get endpointslices -l kubernetes.io/service-name=webshop # the pod IPs behind it
curl http://<any-node-ip>:<nodePort>

# Fixed nodePort, or a different target port: generate YAML and edit
k create service nodeport webshop --tcp=80:80 --node-port=30085 --dry-run=client -o yaml
```

What this proves: the EndpointSlice lists exactly the pod IPs from `get pods -o wide`, and any node IP answers on the nodePort, even a node without a webshop pod.

- Use at least 2-3 replicas when learning Services: with one pod you cannot see the load balancing.
- `kubectl expose` copies the selector from the object you expose (pods, ReplicaSets, Deployments, StatefulSets, DaemonSets and more). `kubectl expose -h` lists the kinds it accepts; for anything else use `kubectl create service` or write the YAML (and fix the selector by hand).
- No endpoints = the selector does not match any **Ready** pod. That is the number one Service bug.

> 💡 Debug a Service in this order: `k get svc` (port right?), `k get endpointslices -l kubernetes.io/service-name=<svc>` (any IPs?), `k get pods --show-labels` (labels match the selector?), `k get pods` (Ready?), then `curl` from a pod.

### 9.4 Running an Ingress Controller

**What it is.** Ingress is an API object that manages external HTTP(S) access to Services, with URL-based routing that works together with external DNS.

**Why it exists.** One NodePort or LoadBalancer per app wastes ports and public IPs, and offers no HTTP features. An Ingress puts one HTTP reverse proxy in front of many apps and routes by host name and path.

An Ingress has two halves:

| Part | What it is | Ships with Kubernetes? |
|---|---|---|
| `Ingress` (+ `IngressClass`) API objects | the routing rules, stored in etcd | yes |
| Ingress **controller** | a proxy (pods + Service) that reads the rules and moves traffic | **no**, you install one |

**How it works.** The controller watches Ingress objects through the API and rewrites its proxy configuration whenever a rule changes. It uses the Service's selector to find the pod endpoints, so a broken Service means a broken Ingress. Many controllers send traffic straight to the pod IPs they read from the EndpointSlices, skipping the ClusterIP. Features (TLS termination, name-based virtual hosts, load balancing) depend on the controller, so they vary a little between products.

| Controller feature | Meaning |
|---|---|
| Externally reachable URLs | apps get a host name instead of `node:port` |
| Load balancing | spreads requests over the backend pods |
| TLS termination | HTTPS ends at the controller, which holds the certificate |
| Name-based virtual hosting | many host names on one IP and port |

```bash
# run from this lesson folder
bash ../../lab-setup/scripts/install-ingress-controller.sh   # lab: Traefik via Helm, NodePort 30080/30443
k get pods -n traefik
k get ingressclass                                    # the class name to use in your Ingress
```

The full request path, which is also your troubleshooting checklist:

```mermaid
flowchart LR
  C["curl my.fruit"] --> D["DNS or /etc/hosts"]
  D --> CS["Controller Service<br/>NodePort or LB"]
  CS --> CP["Controller pod<br/>reads Ingress rules"]
  CP --> S[App Service]
  S --> P((App pods))
  IR["Ingress resource in etcd"] -.->|"watched by"| CP
```

Every box must work. A missing `/etc/hosts` entry, a controller that is not running, a wrong class name or an app Service without endpoints each give a different symptom.

| Symptom | Likely broken link |
|---|---|
| `Could not resolve host` | DNS or `/etc/hosts` |
| connection refused / timeout | controller Service or controller pod |
| controller answers 404 | no rule matches: wrong host, path or `ingressClassName` |
| 503 / bad gateway | app Service has no endpoints |

The course's demo flow, with this repo's controller:

```bash
k create deploy nginx-svc --image=nginx --port=80
k expose deploy nginx-svc --port=80                   # ClusterIP is enough behind an Ingress
k describe svc nginx-svc                              # check Endpoints is not empty
k create ingress nginx-svc --class=traefik --rule="nginx-svc.info/*=nginx-svc:80"

# no DNS in a lab: forward a local port to the CONTROLLER Service, point the name at 127.0.0.1
k -n traefik port-forward svc/traefik 8080:80 &
echo "127.0.0.1 nginx-svc.info" | sudo tee -a /etc/hosts
curl http://nginx-svc.info:8080
```

> 🆕 The course installs the community **ingress-nginx** controller with Helm. That project was retired in March 2026, so this repo uses **Traefik**. On the exam a controller is already installed: find its name with `k get ingressclass`.

### 9.5 Configuring Ingress

**What it is.** An Ingress rule matches an optional **host** and a **path**, then sends traffic to a Service and port.

**How matching works.** The controller first picks the rule whose `host` matches the request's `Host` header (a rule without a host matches any host). Inside that rule it picks the path, longest match first. A request that matches nothing goes to `spec.defaultBackend` if set, otherwise the controller answers 404.

```mermaid
flowchart TB
  R["Request: Host and path"] --> H{"Host matches a rule?"}
  H -->|"shop.example"| PS{"Path match"}
  H -->|"blog.example"| BL["Service blog:80"]
  H -->|"no match"| DB["defaultBackend or 404"]
  PS -->|"/shop prefix"| WS["Service webshop:80"]
  PS -->|"/hello prefix"| HE["Service hello:8080"]
```

| Routing style | What decides the backend | Example |
|---|---|---|
| Host-based (virtual hosts) | the host name | `shop.example` → webshop, `blog.example` → blog |
| Path-based (fan-out) | the URL path on one host | `/shop` → webshop, `/hello` → hello |
| Both | host, then path | `shop.example/api` → api |

**pathType** decides how a path is compared:

| pathType | Matches | `/shop` matches `/shop/cart`? |
|---|---|---|
| `Exact` | exactly that path, case sensitive | no |
| `Prefix` | path elements split by `/` (so `/shop` matches `/shop` and `/shop/cart`, not `/shopping`) | yes |
| `ImplementationSpecific` | whatever the controller decides | depends |

```bash
k create ingress -h                                       # the examples are excellent, read them in the exam

# Host-based (virtual hosts)
k create ingress apples --class=traefik --rule="my.fruit/*=apples:80"
k create ingress multi  --class=traefik \
  --rule="shop.example/*=webshop:80" --rule="blog.example/*=blog:80"

# Path-based on any host
k create ingress paths --class=traefik --rule="/shop=webshop:80" --rule="/hello=hello:8080"

# TLS (Secret must exist in the same namespace)
k create ingress secure --class=traefik --rule="my.fruit/*=apples:80,tls=fruit-tls"

k get ingress
k describe ingress paths            # each backend shows its endpoints, or "service not found"
```

| `--rule` piece | Becomes |
|---|---|
| `host/` before the path | `spec.rules[].host` (omit for any host) |
| `/*` at the end | `pathType: Prefix`, path `/` |
| `/shop` with no `*` | `pathType: Exact` |
| `=svc:port` | `backend.service.name` / `port.number` |
| `,tls=SECRET` | `spec.tls[]` with that Secret and host |

The YAML that `k create ingress apples --class=traefik --rule="my.fruit/*=apples:80"` produces, trimmed:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: apples
spec:
  ingressClassName: traefik
  rules:
  - host: my.fruit
    http:
      paths:
      - path: /
        pathType: Prefix
        backend:
          service:
            name: apples
            port:
              number: 80
```

**IngressClass.** A cluster can run several controllers (common in big clusters, rare in small ones); each one owns an `IngressClass`, created when the controller is installed. Set `spec.ingressClassName` (or `--class`). If you leave it out, the Ingress only works when one class carries the annotation `ingressclass.kubernetes.io/is-default-class: "true"`.

```mermaid
flowchart LR
  I1["Ingress A<br/>ingressClassName traefik"] --> IC1["IngressClass traefik"] --> CT1["Traefik controller"]
  I2["Ingress B<br/>ingressClassName nginx"] --> IC2["IngressClass nginx"] --> CT2["other controller"]
  I3["Ingress C<br/>no class"] -.->|"only if a class is default"| IC1
```

```bash
k get ingressclass -o yaml          # name, controller, default-class annotation
```

The course's path-based demo, which also shows a backend that does not exist yet:

```bash
k create ingress webshop-ingress --class=traefik --rule="/=webshop:80" --rule="/hello=newdep:8080"
k describe ingress webshop-ingress    # /hello: service "newdep" not found
k create deploy newdep --image=us-docker.pkg.dev/google-samples/containers/gke/hello-app:2.0
k expose deploy newdep --port=8080
k describe ingress webshop-ingress    # both paths now list endpoints
```

- An Ingress may point at a Service that does not exist yet. `describe` shows the error until you create it.
- The Service type does not matter to an Ingress; `ClusterIP` is enough. The controller reads the Service through the API, so node firewalls and NodePorts play no role.

> 💡 The course's own lab solution got a 404 from the controller until `ingressClassName` was added. If the controller answers but does not route, check the class first.

### 9.6 Using Port Forwarding for Direct Application Access

**What it is.** `kubectl port-forward` tunnels a local port on the **kubectl machine** to a pod, through the API server. No Service, Ingress or NodePort needed, so it is the quickest "does the app answer at all?" test.

**How it works.** kubectl opens a streaming connection to the API server, which passes it to the kubelet on the pod's node, which connects into the pod's network namespace. Because it rides on your kubeconfig, it works from any machine that can reach the API server, not only from the control plane.

```mermaid
sequenceDiagram
  participant C as curl on your machine
  participant K as kubectl port-forward
  participant A as kube-apiserver
  participant L as kubelet on the pod node
  participant P as pod port 80
  C->>K: connect 127.0.0.1 port 1234
  K->>A: streaming request over HTTPS
  A->>L: forward the stream
  L->>P: connect inside the pod network namespace
  P-->>C: response flows back the same way
```

```bash
k port-forward pod/nginx 1234:80 &          # local 1234 -> pod port 80
k port-forward svc/apples 8080:80 &         # picks one pod behind the Service
k port-forward deploy/apples 8080:80 &
curl http://127.0.0.1:8080
kill %1                                     # stop the background job
```

- It runs in the foreground; add `&` (or Ctrl-Z then `bg`).
- It listens on `127.0.0.1` only. Add `--address 0.0.0.0` to accept connections from other machines.
- Forwarding to a Service still lands on **one** pod, so it does not show load balancing.
- It is for testing and debugging, not for serving users: it stops when kubectl stops.

| Need | Use |
|---|---|
| "Does the container answer at all?" | `port-forward` to the pod |
| Reach the app from other pods | ClusterIP Service |
| Reach the app from outside, any protocol | NodePort / LoadBalancer |
| Reach many HTTP apps by host/path | Ingress or Gateway API |

### 9.7 Understanding Gateway API

**What it is.** Gateway API is the successor of Ingress: a set of CRDs maintained by SIG Network, GA (`gateway.networking.k8s.io/v1`) since v1.0 in 2023. Ingress is stable but **feature-frozen**; new traffic features go into Gateway API.

**Why it replaces Ingress.**

| Ingress limitation | Gateway API answer |
|---|---|
| Only host and path matching in the spec | header, query parameter and method matching, traffic splitting by weight, redirects, rewrites, header changes, all in the spec |
| Extra features live in **controller-specific annotations**, so YAML is not portable | features are typed fields; a conformance test suite checks implementations |
| One object mixes infrastructure (ports, TLS) and app routing | separate objects for infrastructure owners and app teams |
| HTTP(S) only | HTTPRoute, GRPCRoute and more route kinds (TLS, TCP, UDP in the experimental channel) |
| No safe cross-namespace sharing | routes in many namespaces attach to one shared Gateway, controlled by `allowedRoutes` and `ReferenceGrant` |

**The resource model and roles:**

| Resource | Role | Who owns it |
|---|---|---|
| `GatewayClass` | which controller implements Gateways (`spec.controllerName`) | cluster / platform admin |
| `Gateway` | an entry point: listeners (port, protocol, hostname, TLS) | infra / cluster operator |
| `HTTPRoute` | host/path matches → `backendRefs` (Services) | app team |

```mermaid
flowchart TB
  subgraph INFRA["Infrastructure provider"]
    GC["GatewayClass<br/>which controller"]
  end
  subgraph OPS["Cluster operator"]
    GW["Gateway<br/>ports, protocols, TLS, allowed namespaces"]
  end
  subgraph APP["Application developers, per namespace"]
    R1["HTTPRoute team-a"]
    R2["HTTPRoute team-b"]
  end
  GW --> GC
  R1 -->|parentRefs| GW
  R2 -->|parentRefs| GW
  R1 --> S1["Service a"]
  R2 --> S2["Service b"]
```

The split is the key idea: the cluster operator controls *where* traffic enters and with which certificate; each app team controls *how* its own traffic is routed, without touching shared infrastructure.

| | Ingress | Gateway API |
|---|---|---|
| Objects | `Ingress` (+ `IngressClass`) | `GatewayClass` → `Gateway` → `HTTPRoute` |
| Roles | one object does everything | infra (Gateway) and app (Route) split |
| Status | stable, frozen | actively developed, GA since v1.0 |
| Needs | an Ingress controller | Gateway API **CRDs** + a Gateway controller |
| Imperative command | `kubectl create ingress` | none, write YAML |

Steps on a fresh cluster: install the CRDs, install a controller (this repo: **NGINX Gateway Fabric**, installed with Helm), check the `GatewayClass` is `Accepted`. Like Ingress, the API objects do nothing without a controller, and several controller products exist.

The course removes its Ingress controller before installing a Gateway controller. If you want a clean slate too:

```bash
helm list -A                              # find the release and its namespace
helm uninstall traefik -n traefik         # "helm delete" is an alias of uninstall
k get ingress                             # the Ingress objects stay, but nothing serves them now
k delete ingress nginx-svc webshop-ingress
```

Ingress objects without a controller are like a config file for a program you just uninstalled: harmless, but confusing. Delete them.

### 9.8 Configuring Gateway API

**What each object does:**

- `GatewayClass` only names the controller (`spec.controllerName`). It has almost no other configuration.
- `Gateway` is where the real entry configuration lives. It points to a class with `gatewayClassName` and defines **listeners** (port, protocol, optional hostname, TLS). Many Gateways can share one class; you need at least one Gateway.
- `HTTPRoute` matches requests by `hostnames` and rules, attaches to a Gateway with `parentRefs`, and sends traffic to Services with `backendRefs`.

How the three objects link to each other, and to your app:

```mermaid
flowchart LR
  GC["GatewayClass<br/>name nginx"] -->|controllerName| CTRL[Gateway controller]
  GW["Gateway<br/>gatewayClassName nginx<br/>listeners"] --> GC
  HR["HTTPRoute<br/>hostnames, rules"] -->|parentRefs| GW
  HR -->|backendRefs| S[Service] --> P((Pods))
```

| Link | Field | Must match |
|---|---|---|
| Gateway → GatewayClass | `spec.gatewayClassName` | the class name from `k get gatewayclass` |
| HTTPRoute → Gateway | `spec.parentRefs[].name` (+ `sectionName` for one listener) | the Gateway name |
| HTTPRoute → app | `spec.rules[].backendRefs[].name` / `port` | an existing Service and its port |
| Host names | `listeners[].hostname` and `HTTPRoute.spec.hostnames` | must overlap, or the route is not accepted |
| Namespaces | `listeners[].allowedRoutes.namespaces.from` (`Same`, `All`, `Selector`) | the route's namespace must be allowed |

The status conditions tell you which link is broken:

```mermaid
stateDiagram-v2
  [*] --> ClassAccepted: controller claims the GatewayClass
  ClassAccepted --> GatewayAccepted: Gateway names a valid class
  GatewayAccepted --> GatewayProgrammed: controller set up the data plane
  GatewayProgrammed --> RouteAccepted: route parentRefs, hostname and namespace fit
  RouteAccepted --> RouteResolved: backendRefs and Secrets exist
  RouteResolved --> [*]
```

| Condition | On | False usually means |
|---|---|---|
| `Accepted` | GatewayClass, Gateway, route | wrong class name, controller not running, route not allowed on the listener, host names do not overlap |
| `Programmed` | Gateway | data plane not ready yet (wait), or no address available |
| `ResolvedRefs` | listener, route | Secret or Service missing, wrong port, cross-namespace ref without `ReferenceGrant` |

HTTPRoute rules can do more than Ingress, which is why the course calls it "more advanced traffic management":

| Rule feature | Example use |
|---|---|
| `matches.path` (`PathPrefix`, `Exact`) | same as Ingress paths |
| `matches.headers`, `queryParams`, `method` | send `X-Version: beta` to a test Service |
| several `backendRefs` with `weight` | canary: 90 % v1, 10 % v2 |
| `filters` (`RequestRedirect`, `URLRewrite`, header modifiers) | HTTP to HTTPS redirect, strip a path prefix |

There is no `kubectl create` for Gateway API objects. Copy from the docs (gateway-api.sigs.k8s.io, which is allowed in the exam) or from [`manifests/03-gateway-http.yaml`](manifests/03-gateway-http.yaml).

### 9.9 Using Gateway API to Provide Access to Applications

**The procedure:** CRDs first (without them the API server does not know the kinds), then the controller in its own namespace, check it is ready, create the app, then GatewayClass (usually created by the controller install), Gateway and HTTPRoute, then test through the controller's Service.

```mermaid
flowchart LR
  A["1 install CRDs"] --> B["2 install controller<br/>own namespace"]
  B --> C["3 GatewayClass Accepted"]
  C --> D["4 app Deployment + Service"]
  D --> E["5 Gateway + HTTPRoute"]
  E --> F["6 test via the Gateway Service"]
```

```bash
# run from this lesson folder
bash ../../lab-setup/scripts/install-gateway-controller.sh    # CRDs (standard channel) + NGINX Gateway Fabric
k get gatewayclass                                      # nginx   Accepted=True
k api-resources --api-group=gateway.networking.k8s.io

k create deploy apples --image=nginx --replicas=3
k expose deploy apples --port=80
k apply -f manifests/03-gateway-http.yaml               # Gateway fruit-gw + HTTPRoute apples
k get gateway,httproute
k describe gateway fruit-gw                             # Accepted, Programmed = True

k get svc                                               # data-plane Service for the Gateway, e.g. fruit-gw-nginx
k port-forward svc/fruit-gw-nginx 8080:80 &
curl -H 'Host: my.fruit' http://127.0.0.1:8080/
```

The request path in this test:

```mermaid
sequenceDiagram
  participant C as curl
  participant PF as port-forward 8080
  participant GS as Gateway Service port 80
  participant DP as NGINX data plane pod
  participant S as Service apples
  participant P as apples pod
  C->>PF: GET / with Host my.fruit
  PF->>GS: tunnel
  GS->>DP: deliver
  DP->>DP: match listener, then HTTPRoute hostname and path
  DP->>S: backendRef apples port 80
  S->>P: one Ready endpoint
  P-->>C: Welcome to nginx
```

What the install script does, in case you need it by hand (check the controller's install guide for the current version):

```bash
# 1. CRDs, standard channel (the URL pins a Gateway API or controller release)
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=<version>" \
  | kubectl apply --server-side -f -
k get crd | grep gateway.networking.k8s.io
# 2. controller in its own namespace
helm upgrade --install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric -n nginx-gateway --create-namespace
k get all -n nginx-gateway                # controller Deployment Ready
k get gc                                  # short name for gatewayclass ("gtw" for gateway)
```

- Focus on `GatewayClass`, `Gateway` and `HTTPRoute`. The CRD bundle has more kinds (GRPCRoute, ReferenceGrant and others); the list grows each release.
- The Gateway's entry Service type depends on the controller install. In the cloud it is usually `LoadBalancer`; in a home lab use `NodePort` or `port-forward`. The course edits that Service by hand (`k edit svc`, `type: NodePort`, fixed `nodePort` values). With current NGF the controller owns the per-Gateway Service and may undo manual edits, so set the type at install time (the repo script does) and read the assigned port with `k get svc`.
- Without DNS, the course adds the host name to `/etc/hosts` (`127.0.0.1 whatever.com`) and port-forwards. `curl -H 'Host: ...'` or `curl --resolve` does the same without editing files.
- Read the `status.conditions` of the Gateway and the route: `Accepted`, `ResolvedRefs`, `Programmed` tell you exactly which link is broken.
- Names must match exactly across the chain (class name, Gateway name, Service name). One typo and nothing routes.

### 9.10 Configuring Gateway API for TLS Access

**What it is.** TLS termination is the point where HTTPS is decrypted. Whoever terminates TLS needs the certificate and private key, stored in Kubernetes as a `kubernetes.io/tls` Secret (Kubernetes keeps configuration in the API, not in files on a server).

Where TLS ends decides where the certificate lives:

| Mode | Certificate Secret lives | Gateway → pod traffic |
|---|---|---|
| **Terminate** at the Gateway (`tls.mode: Terminate`, HTTPS listener) | referenced by the Gateway listener | plain HTTP (unless you re-encrypt) |
| **Passthrough** (`tls.mode: Passthrough`, TLS listener + `TLSRoute`) | in the application | still encrypted, Gateway never sees it |

```mermaid
flowchart LR
  subgraph TERM["Terminate at the Gateway"]
    C1[client] -->|HTTPS| G1["Gateway listener 443<br/>holds the Secret"] -->|"plain HTTP"| A1["app pod port 80"]
  end
  subgraph PASS["Passthrough"]
    C2[client] -->|HTTPS| G2["Gateway listener 443<br/>routes on SNI only"] -->|"still HTTPS"| A2["app pod port 443<br/>holds the cert"]
  end
```

Termination at the Gateway is the common choice: one place to manage certificates, and the Gateway can still read the HTTP request to route on path and headers. Passthrough is for apps that must hold their own keys (end-to-end encryption); the Gateway can only route on the TLS SNI host name.

For the exam, know termination at the Gateway:

```bash
# 1. certificate (self-signed for the lab), CN/SAN must match the host name
openssl req -x509 -nodes -newkey rsa:2048 -days 30 -keyout tls.key -out tls.crt \
  -subj "/CN=my.fruit" -addext "subjectAltName=DNS:my.fruit"
# 2. TLS Secret (files are read from the current directory)
k create secret tls fruit-tls --cert=tls.crt --key=tls.key
# 3. HTTPS listener that references the Secret, plus a route for it
k apply -f manifests/04-gateway-tls.yaml
k describe gateway fruit-gw-tls          # listener ResolvedRefs=True means the Secret was found
# 4. test (-k accepts the self-signed cert)
k port-forward svc/fruit-gw-tls-nginx 8443:443 &
curl -k --resolve my.fruit:8443:127.0.0.1 https://my.fruit:8443/
```

`tls.key` is the private key, `tls.crt` the signed public certificate. Creating the certificate is not an exam topic; creating the Secret and referencing it is.

Key listener fields:

```yaml
listeners:
- name: https
  protocol: HTTPS
  port: 443
  hostname: my.fruit
  tls:
    mode: Terminate
    certificateRefs:
    - kind: Secret
      name: fruit-tls
```

The course puts the HTTP and HTTPS listeners on one Gateway and adds a route that redirects HTTP to HTTPS. A route with a `RequestRedirect` filter, attached to the HTTP listener only (docs page "HTTP redirects and rewrites"):

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: redirect-to-https
spec:
  parentRefs:
  - name: my-gateway          # a Gateway with listeners "http" and "https"
    sectionName: http         # attach to the HTTP listener only
  hostnames:
  - my.fruit
  rules:
  - filters:
    - type: RequestRedirect
      requestRedirect:
        scheme: https
        statusCode: 301
```

The route that serves the traffic attaches to the `https` listener (`sectionName: https`) and has the normal `backendRefs` to the app Service on its **plain HTTP** port, because TLS ends at the Gateway.

```mermaid
sequenceDiagram
  participant C as client
  participant H as listener http 80
  participant S as listener https 443
  participant A as app Service port 80
  C->>H: plain HTTP request for my.fruit
  H-->>C: 301 redirect to the HTTPS URL
  C->>S: TLS handshake, cert from Secret fruit-tls
  S->>A: plain HTTP request
  A-->>C: response, encrypted by the Gateway
```

In real life an external load balancer forwards 80/443 to the controller's NodePorts. The course fakes that on the node with `socat` (`socat TCP-LISTEN:443,fork TCP:localhost:<nodePort>`). It is a lab trick only; `kubectl port-forward` is simpler and nothing like it is needed in the exam.

> 💡 TLS checklist: Secret type `kubernetes.io/tls`, in the **same namespace** as the Gateway, certificate CN/SAN matches the listener hostname, listener `protocol: HTTPS` with `tls.mode: Terminate`, route attached to that listener.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k get crd` | list custom resource types (Calico, Gateway API) |
| `k get ippools.crd.projectcalico.org -o yaml` | show Calico's pod address range |
| `k get pods -o wide` | pod IPs and nodes |
| `ps aux \| grep service-cluster-ip-range` | show the Service IP range the API server uses |
| `k create deploy webshop --image=nginx --replicas=3` | app with 3 pods to load balance |
| `k get pods --selector app=webshop -o wide` | pods behind a label, with IPs |
| `k expose deploy webshop --type=NodePort --port=80` | Service reachable on every node |
| `k create service nodeport NAME --tcp=80:80 --node-port=30085` | Service with a fixed nodePort |
| `k describe svc webshop` | Port, TargetPort, NodePort, Endpoints |
| `k get endpointslices -l kubernetes.io/service-name=webshop` | the pod IPs behind a Service |
| `curl http://<node-ip>:<nodePort>` | test a NodePort from outside |
| `helm upgrade --install traefik traefik/traefik -n traefik --create-namespace ...` | install/upgrade the lab Ingress controller (see the repo script) |
| `helm list -A` / `helm uninstall REL -n NS` | find / remove a Helm release |
| `k get ingressclass -o yaml` | controller class name and default-class annotation |
| `k create ingress -h` | built-in examples for every rule form |
| `k create ingress NAME --class=CLS --rule="host/*=svc:port"` | host-based rule |
| `k create ingress NAME --rule="/path=svc:port" --rule="/p2=svc2:port"` | path-based rules |
| `k create ingress NAME --rule="host/*=svc:port,tls=SECRET"` | rule with TLS |
| `k get ingress` / `k describe ingress NAME` | rules, backends, missing Services |
| `k edit ingress NAME` | fix it, e.g. add `spec.ingressClassName` |
| `k delete ingress NAME ...` | remove Ingress objects |
| `k port-forward pod/NAME 1234:80 &` | local port to a pod |
| `k -n traefik port-forward svc/traefik 8080:80 &` | local port to the Ingress controller |
| Ctrl-Z, `bg` / `kill %1` | background a foreground command / stop the job |
| `echo "127.0.0.1 my.fruit" \| sudo tee -a /etc/hosts` | fake DNS for a lab host name |
| `curl -H 'Host: my.fruit' URL` / `curl --resolve host:port:ip URL` | send a host name without DNS |
| `kubectl kustomize <crd-url> \| kubectl apply --server-side -f -` | install the Gateway API CRDs |
| `helm upgrade --install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric -n nginx-gateway --create-namespace` | install NGINX Gateway Fabric |
| `k get all -n nginx-gateway` | controller pods and Services |
| `k get gc` / `k get gtw` / `k get httproute` | Gateway API objects (short names) |
| `k describe gateway NAME` / `k describe httproute NAME` | `Accepted`, `ResolvedRefs`, `Programmed` conditions |
| `k edit svc NAME` | change a Service type or nodePort |
| `k apply -f FILE.yaml` | create Gateway / HTTPRoute objects (no imperative command exists) |
| `openssl req -x509 -nodes -newkey rsa:2048 -keyout tls.key -out tls.crt -subj "/CN=host"` | self-signed certificate |
| `k create secret tls NAME --cert=tls.crt --key=tls.key` | TLS Secret for a Gateway or Ingress |
| `curl -k https://host` | test HTTPS with a self-signed certificate |
| `socat TCP-LISTEN:443,fork TCP:localhost:<nodePort>` | lab-only port forward on a node (course demo) |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Kubernetes network model | the rules any cluster network must follow: one IP per pod, pod-to-pod without NAT, nodes reach pods |
| Pod network | the flat address range for pods, built by the CNI plugin |
| Service network | the range for ClusterIPs, set by `--service-cluster-ip-range`; virtual, no interface carries it |
| Network plugin (CNI plugin) | add-on that gives pods interfaces and IPs and connects nodes (Calico, Cilium, Flannel) |
| Overlay | pod packets wrapped in node-to-node packets (VXLAN, IPIP) |
| Service | stable virtual IP and DNS name for a set of pods chosen by label selector |
| ClusterIP | default Service type, reachable only inside the cluster |
| NodePort | Service type that opens one port (30000-32767) on every node |
| LoadBalancer | Service type that asks a cloud or MetalLB for an external IP in front of the NodePorts |
| ExternalName | Service that is only a DNS CNAME to an outside name |
| Headless Service | `clusterIP: None`; DNS returns the pod IPs directly |
| EndpointSlice | object listing the Ready pod IPs and ports behind a Service |
| kube-proxy | per-node agent that turns Services and EndpointSlices into iptables/nftables rules |
| `port` / `targetPort` / `nodePort` | Service port / container port / port on every node |
| Ingress | API object with HTTP host and path rules to Services |
| Ingress controller | the proxy that implements Ingress rules; installed separately |
| IngressClass | names a controller; `ingressClassName` picks it |
| pathType | `Exact`, `Prefix` or `ImplementationSpecific` path matching |
| port-forward | kubectl tunnel from a local port to a pod, through the API server |
| Gateway API | role-oriented successor of Ingress, delivered as CRDs |
| GatewayClass | names the Gateway controller (`controllerName`) |
| Gateway | entry point with listeners (port, protocol, hostname, TLS) |
| HTTPRoute | host/path rules that attach to a Gateway (`parentRefs`) and send to Services (`backendRefs`) |
| TLS termination | decrypting HTTPS at a proxy that holds the certificate Secret |
| ReferenceGrant | allows a Gateway API object to reference a Secret or Service in another namespace |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Installs the community **ingress-nginx** controller with Helm | This repo installs **Traefik** (`lab-setup/scripts/install-ingress-controller.sh`); use its class `traefik`. On the exam, use the class that `k get ingressclass` shows | ingress-nginx was retired in March 2026 and gets no more fixes |
| Ingress is in the exam objectives, Gateway API "may come later" | The CKA curriculum lists **Gateway API** alongside Ingress. Learn both (check the current curriculum PDF) | curriculum update in 2025 |
| Edits the NGINX Gateway Fabric controller Service to `NodePort` after install | Current NGINX Gateway Fabric (2.x) creates a separate data-plane Deployment and Service **per Gateway** (e.g. `fruit-gw-nginx`). The repo script sets its type to NodePort at install time; test that Service | NGF 2.x split control plane and data plane |
| Gateway API CRD bundle has "five CRDs" | The standard channel bundle has more kinds and grows each release; only GatewayClass, Gateway and HTTPRoute matter for the exam | Gateway API releases add GA kinds |
| `kubectl get endpoints` / Endpoints in output | Prefer `k get endpointslices -l kubernetes.io/service-name=<svc>` (or `k describe svc`) | the v1 Endpoints API is deprecated since 1.33; kubectl prints a warning |
| Path demo uses the image `gcr.io/google-samples/hello-app:2.0` | Use `us-docker.pkg.dev/google-samples/containers/gke/hello-app:2.0` (any small web image works) | Google moved its sample images from Container Registry (gcr.io, deprecated) to Artifact Registry |
| `helm delete` to remove a release | `helm uninstall` (`delete` still works as an alias) | `uninstall` is the documented Helm 3+ command |
| `socat` on the node to forward 80/443 to NodePorts | `k port-forward svc/<gateway-svc>` (lab) or a real load balancer | simpler, nothing to install, not needed on the exam |
| kube-proxy not discussed | kube-proxy's `nftables` mode is GA (since 1.33) next to the default `iptables` mode; `ipvs` mode is deprecated. Some CNIs (Cilium) can replace kube-proxy entirely | good to know when you read `k -n kube-system get cm kube-proxy -o yaml` |
| Service range fixed by the API server flag | The **ServiceCIDR** API (GA since 1.33) lets you add extra Service ranges at runtime: `k get servicecidr` | full Service ranges no longer need an API server restart to fix |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 9 lab: Managing networking (Services, Ingress, port-forward)](lesson-9-lab-managing-networking.md) | course lab | 10 min |
| [Gateway API: HTTP, then TLS](extra-lab-gateway-api.md) | extra practice | 12 min |

## ⚠️ Common mistakes

- Service with **no endpoints**: selector does not match the pod labels, or the pods are not Ready.
- Mixing up `port` (Service), `targetPort` (container) and `nodePort` (node).
- Forgetting `ingressClassName`, so no controller picks up the Ingress (the course's own lab solution hits this).
- Testing an Ingress or Gateway without the right `Host` header. Use `curl -H 'Host: my.fruit'` or an `/etc/hosts` entry.
- `--rule="my.fruit=apples:80"` without the `/`: the path part is required (`my.fruit/*` or `my.fruit/`).
- Gateway `gatewayClassName` or HTTPRoute `parentRefs` with a typo: the route stays `Accepted: False`. Always `describe` it.
- TLS Secret in a different namespace from the Gateway (cross-namespace refs need a `ReferenceGrant`).
- Certificate CN/SAN that does not match the host name the client requests.
- Running an Ingress controller and a Gateway controller on the same node ports: neither works reliably.
- Pinging a ClusterIP to test a Service. Use `curl` or `wget` on the Service port instead.

## ✅ Self-check

<details><summary>Q: A pod on node1 calls a pod on node2. Which component makes that work, and does the receiving pod see the caller's real IP?</summary>

A: The CNI network plugin, by encapsulating (overlay) or routing the packet between nodes. Yes: the network model requires pod-to-pod traffic without NAT, so the source IP is the calling pod's IP.
</details>

<details><summary>Q: You can curl a ClusterIP on port 80 but ping to the same IP fails. Is the Service broken?</summary>

A: No. A ClusterIP is virtual: kube-proxy only installs rewrite rules for the Service's configured ports. Nothing answers ICMP on that IP.
</details>

<details><summary>Q: A Service exists, but `k get endpointslices -l kubernetes.io/service-name=web` shows no addresses. Name two causes.</summary>

A: The Service selector does not match the pod labels, or the matching pods are not Ready (failing readiness probe, still starting). The EndpointSlice controller only lists Ready pods as serving.
</details>

<details><summary>Q: A NodePort Service has 1 pod, running on node2. You curl node1's IP on the nodePort. What happens?</summary>

A: It works. Every node opens the nodePort, and kube-proxy on node1 forwards the packet over the pod network to the pod on node2 (with the default `externalTrafficPolicy: Cluster`).
</details>

<details><summary>Q: You created an Ingress and the controller answers with 404. The app Service has endpoints. What do you check first?</summary>

A: The `ingressClassName` (does it match `k get ingressclass`?), then whether the request's Host header and path match the rule. A 404 from the controller means it got the request but no rule matched.
</details>

<details><summary>Q: With `pathType: Prefix` and path `/shop`, which of these match: `/shop`, `/shop/cart`, `/shopping`?</summary>

A: `/shop` and `/shop/cart`. Prefix matching works on whole path elements split by `/`, so `/shopping` does not match.
</details>

<details><summary>Q: Why does Gateway API split Gateway and HTTPRoute into separate objects?</summary>

A: To separate roles. The cluster operator owns the Gateway (ports, TLS certificates, which namespaces may attach); app teams own their HTTPRoutes and can change routing without touching shared infrastructure. Ingress mixes both in one object.
</details>

<details><summary>Q: An HTTPRoute shows `Accepted: True` but `ResolvedRefs: False`. What is wrong?</summary>

A: The route attached to the Gateway fine, but a reference cannot be resolved: usually the backend Service name or port is wrong or missing, or it points to another namespace without a ReferenceGrant.
</details>

<details><summary>Q: TLS is terminated at the Gateway. On which port should the HTTPRoute's backendRef point, the app's 443 or 80?</summary>

A: The app's plain HTTP port (80 here). The Gateway decrypts the traffic and forwards plain HTTP, so the backend does not need TLS at all.
</details>

<details><summary>Q: When would you use `kubectl port-forward` instead of a Service?</summary>

A: To test or debug a single pod or app quickly from your own machine, without exposing it. It goes through the API server, reaches only one pod, and stops when kubectl stops, so it is not for real users.
</details>

## 🔗 References

- [Services, Load Balancing, and Networking](https://kubernetes.io/docs/concepts/services-networking/): overview of the network model and every networking object
- [Cluster Networking](https://kubernetes.io/docs/concepts/cluster-administration/networking/): the network model and how plugins implement it
- [Service](https://kubernetes.io/docs/concepts/services-networking/service/): all Service types, ports, headless and ExternalName
- [Virtual IPs and Service Proxies](https://kubernetes.io/docs/reference/networking/virtual-ips/): how kube-proxy implements ClusterIPs (iptables, nftables, ipvs modes)
- [EndpointSlices](https://kubernetes.io/docs/concepts/services-networking/endpoint-slices/): how the pod IPs behind a Service are tracked
- [Ingress](https://kubernetes.io/docs/concepts/services-networking/ingress/): Ingress spec, pathType, IngressClass, TLS, default backend
- [Ingress Controllers](https://kubernetes.io/docs/concepts/services-networking/ingress-controllers/): why a controller is needed and which ones exist
- [Use Port Forwarding to Access Applications in a Cluster](https://kubernetes.io/docs/tasks/access-application-cluster/port-forward-access-application-cluster/): `kubectl port-forward` examples
- [Gateway API](https://kubernetes.io/docs/concepts/services-networking/gateway/): the Kubernetes docs page on GatewayClass, Gateway and HTTPRoute
- [Gateway API project docs](https://gateway-api.sigs.k8s.io/): full API reference, guides for HTTP routing, redirects and TLS
- [Gateway API v1.0: GA release](https://kubernetes.io/blog/2023/10/31/gateway-api-ga/): why Gateway API exists and what went GA
