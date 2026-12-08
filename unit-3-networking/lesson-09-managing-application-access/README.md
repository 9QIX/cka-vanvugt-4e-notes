# Lesson 9 · Managing Application Access

> **Unit 3** · **Exam domain:** Services & Networking (20 %) · **Course videos:** 10
> [⬅️ Unit 3](../README.md) · [Previous: Lesson 8](../../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) · [Next: Lesson 10](../lesson-10-managing-networking/README.md)

Almost every exam has a task that ends with "make the app reachable": a Service, an Ingress rule or a Gateway API route. This lesson is the whole path from a client to a pod, and how to test it fast.

## 🎯 Learning objectives

- Describe the network layers in a cluster and which component builds each one.
- Expose a workload with a `ClusterIP` or `NodePort` Service and explain `port`, `targetPort` and `nodePort`.
- Route a host name or path to a Service with an Ingress, using the right `ingressClassName`.
- Test any app with `kubectl port-forward`, without exposing it.
- Build a `Gateway` + `HTTPRoute` for HTTP, then add TLS termination with a `kubernetes.io/tls` Secret.

## 📚 Notes

### 9.1 Exploring Kubernetes Networking

Traffic moves on four levels, and each one has a different owner:

| Level | Implemented by |
|---|---|
| Container ↔ container (same pod) | shared network namespace, `localhost` |
| Pod ↔ pod (any node) | the **network plugin** (CNI), e.g. Calico |
| Pod ↔ Service | the **Service** resource (kube-proxy programs the rules) |
| External user ↔ Service | `NodePort` / `LoadBalancer` Services, **Ingress** or **Gateway API** |

Three IP ranges exist in a kubeadm cluster:

| Network | Who sets it | This repo's lab default |
|---|---|---|
| Node network | your hypervisor / LAN | `192.168.56.0/24` (Vagrant) |
| Service (cluster) network | `kube-apiserver --service-cluster-ip-range` | `10.96.0.0/12` |
| Pod network | the CNI plugin, from the kubeadm `podSubnet` | `10.244.0.0/16` |

The Kubernetes network model has four rules: every pod gets its own IP, pods reach all other pods **without NAT**, nodes reach all pods, and the CNI plugin makes that true (and may enforce NetworkPolicy).

```mermaid
flowchart LR
  U[User] --> DNS[DNS / external LB]
  DNS -->|node-ip:nodePort| NP[NodePort Service]
  DNS -->|host name| CTRL[Ingress or Gateway controller]
  CTRL --> SVC[ClusterIP Service]
  NP --> P1((Pod))
  SVC --> P1 & P2((Pod))
```

- `ClusterIP` is the default, so a new Service is reachable **only inside the cluster**.
- A `NodePort` opens the same port on every node and works for any TCP/UDP protocol. In production an external load balancer spreads users over the nodes.
- Ingress and Gateway API are **HTTP(S) reverse proxies** with host and path routing. They need a **controller** that you install separately; the API objects alone do nothing.

> 💡 Run one HTTP entry controller per set of ports. Two controllers fighting over the same node ports or host names give confusing results. In this repo's lab, Traefik (Ingress) uses NodePorts 30080/30443 and NGINX Gateway Fabric gets its own NodePorts, so they do not clash.

### 9.2 Understanding Network Plugins

- Vanilla Kubernetes ships **no** network plugin. Nodes stay `NotReady` and CoreDNS stays `Pending` until you install one.
- Plugins differ in features. Calico and Cilium enforce NetworkPolicy; Flannel on its own does not.
- Plugins often add their own API types as **CRDs**. Calico's address range lives in an `IPPool`.

```bash
k get crd | grep -i calico                       # Calico's custom resources
k get ippools.crd.projectcalico.org -o yaml      # spec.cidr = pod address range
k get pods -A -o wide                            # pod IPs come from that range
ps aux | grep -o -- '--service-cluster-ip-range=[^ ]*'   # Service range (on the control plane)
grep service-cluster-ip-range /etc/kubernetes/manifests/kube-apiserver.yaml
```

More on the CNI itself in [Lesson 10.1](../lesson-10-managing-networking/README.md#101-managing-the-cni-and-network-plugins).

### 9.3 Using Services to Access Applications

A Service gives a stable virtual IP and DNS name to a changing set of pods, picked by **label selector**, and load balances across them.

| Type | Reachable from | Use |
|---|---|---|
| `ClusterIP` (default) | inside the cluster | internal traffic, backends behind Ingress/Gateway |
| `NodePort` | `<any-node-ip>:30000-32767` | quick external access, labs |
| `LoadBalancer` | external IP from a cloud or MetalLB | production on cloud |
| `ExternalName` | DNS CNAME to an outside host | alias for an external service |
| Headless (`clusterIP: None`) | DNS returns pod IPs | StatefulSets |

For the exam, `ClusterIP` and `NodePort` matter most.

| Field | Where it lives |
|---|---|
| `port` | on the Service's cluster IP |
| `targetPort` | on the **container** (must match what the app listens on) |
| `nodePort` | on every node (NodePort/LoadBalancer only) |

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

- `kubectl expose` copies the selector from the object you expose. `kubectl expose -h` lists the kinds it accepts; for anything else use `kubectl create service` or write the YAML (and fix the selector by hand).
- No endpoints = the selector does not match any **Ready** pod. That is the number one Service bug.

### 9.4 Running an Ingress Controller

An Ingress has two halves:

| Part | What it is | Ships with Kubernetes? |
|---|---|---|
| `Ingress` (+ `IngressClass`) API objects | the routing rules, stored in etcd | yes |
| Ingress **controller** | a proxy (pods + Service) that reads the rules and moves traffic | **no**, you install one |

The controller asks the **Service** which pods are its endpoints, so a broken Service means a broken Ingress. Features (TLS termination, name-based virtual hosts, load balancing) depend on the controller, so they vary a little between products.

```bash
# run from this lesson folder
bash ../../lab-setup/scripts/install-ingress-controller.sh   # lab: Traefik via Helm, NodePort 30080/30443
k get pods -n traefik
k get ingressclass                                    # the class name to use in your Ingress
```

The full request path, which is also your troubleshooting checklist:

```mermaid
flowchart LR
  C[curl my.fruit] --> D[DNS or /etc/hosts]
  D --> CS[Controller Service<br/>NodePort / LB]
  CS --> CP[Controller pod<br/>reads Ingress rules]
  CP --> S[App Service]
  S --> P((App pods))
```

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

An Ingress rule matches an optional **host** and a **path**, then sends traffic to a Service and port.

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

**IngressClass.** A cluster can run several controllers; each one owns an `IngressClass`. Set `spec.ingressClassName` (or `--class`). If you leave it out, the Ingress only works when one class carries the annotation `ingressclass.kubernetes.io/is-default-class: "true"`.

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
- The Service type does not matter to an Ingress; `ClusterIP` is enough.

### 9.6 Using Port Forwarding for Direct Application Access

`kubectl port-forward` tunnels a local port on the **kubectl machine** to a pod, through the API server. No Service, Ingress or NodePort needed, so it is the quickest "does the app answer at all?" test.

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

### 9.7 Understanding Gateway API

Ingress is stable but **feature-frozen**. New traffic features go into **Gateway API**, a set of CRDs maintained by SIG Network.

| Resource | Role | Who owns it |
|---|---|---|
| `GatewayClass` | which controller implements Gateways (`spec.controllerName`) | cluster / platform admin |
| `Gateway` | an entry point: listeners (port, protocol, hostname, TLS) | infra / cluster operator |
| `HTTPRoute` | host/path matches → `backendRefs` (Services) | app team |

| | Ingress | Gateway API |
|---|---|---|
| Objects | `Ingress` (+ `IngressClass`) | `GatewayClass` → `Gateway` → `HTTPRoute` |
| Roles | one object does everything | infra (Gateway) and app (Route) split |
| Status | stable, frozen | actively developed, GA since v1.0 |
| Needs | an Ingress controller | Gateway API **CRDs** + a Gateway controller |

Steps on a fresh cluster: install the CRDs, install a controller (this repo: **NGINX Gateway Fabric**), check the `GatewayClass` is `Accepted`.

The course removes its Ingress controller before installing a Gateway controller. If you want a clean slate too:

```bash
helm list -A                              # find the release and its namespace
helm uninstall traefik -n traefik         # "helm delete" is an alias of uninstall
k get ingress                             # the Ingress objects stay, but nothing serves them now
k delete ingress nginx-svc webshop-ingress
```

### 9.8 Configuring Gateway API

How the three objects link to each other, and to your app:

```mermaid
flowchart LR
  GC[GatewayClass<br/>name: nginx] -->|controllerName| CTRL[Gateway controller]
  GW[Gateway<br/>gatewayClassName: nginx<br/>listeners] --> GC
  HR[HTTPRoute<br/>hostnames, rules] -->|parentRefs| GW
  HR -->|backendRefs| S[Service] --> P((Pods))
```

| Link | Field | Must match |
|---|---|---|
| Gateway → GatewayClass | `spec.gatewayClassName` | the class name from `k get gatewayclass` |
| HTTPRoute → Gateway | `spec.parentRefs[].name` (+ `sectionName` for one listener) | the Gateway name |
| HTTPRoute → app | `spec.rules[].backendRefs[].name` / `port` | an existing Service and its port |
| Host names | `listeners[].hostname` and `HTTPRoute.spec.hostnames` | must overlap, or the route is not accepted |

There is no `kubectl create` for Gateway API objects. Copy from the docs (gateway-api.sigs.k8s.io, which is allowed in the exam) or from [`manifests/03-gateway-http.yaml`](manifests/03-gateway-http.yaml).

### 9.9 Using Gateway API to Provide Access to Applications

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

### 9.10 Configuring Gateway API for TLS Access

Where TLS ends decides where the certificate lives:

| Mode | Certificate Secret lives | Gateway → pod traffic |
|---|---|---|
| **Terminate** at the Gateway (`tls.mode: Terminate`, HTTPS listener) | referenced by the Gateway listener | plain HTTP (unless you re-encrypt) |
| **Passthrough** (`tls.mode: Passthrough`, TLS listener + `TLSRoute`) | in the application | still encrypted, Gateway never sees it |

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

In real life an external load balancer forwards 80/443 to the controller's NodePorts. The course fakes that on the node with `socat` (`socat TCP-LISTEN:443,fork TCP:localhost:<nodePort>`). It is a lab trick only; `kubectl port-forward` is simpler and nothing like it is needed in the exam.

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
