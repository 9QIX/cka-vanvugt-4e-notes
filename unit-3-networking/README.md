# Unit 3 · Networking

> **Exam domain:** Services & Networking, **20 %** · **Course:** Unit 3, lessons 9-10.

How traffic reaches your apps (Services, Ingress, Gateway API, port-forward) and how you control it inside the cluster (CNI, DNS, NetworkPolicy). Expect several exam tasks from this unit, and networking shows up again in troubleshooting.

## 🗺️ The unit on one page

Every request in a cluster crosses the same layers. Lesson 9 covers the path *in* (top half), Lesson 10 the plumbing and the guard rails underneath (bottom half).

```mermaid
flowchart TB
  U["External client"] -->|"DNS name"| GW["Ingress or Gateway controller<br/>Lesson 9.4 to 9.10"]
  U -->|"node-ip:nodePort"| SVC
  GW -->|"host and path rules"| SVC["Service + EndpointSlices<br/>Lesson 9.3"]
  C["Client pod"] -->|"name lookup"| DNS["CoreDNS via kube-dns<br/>Lesson 10.2 and 10.5"]
  C -->|"ClusterIP"| SVC
  SVC -->|"kube-proxy rules"| NPOL{"NetworkPolicy allows it?<br/>Lesson 10.3 and 10.4"}
  NPOL -->|yes| P["Target pod"]
  NPOL -->|no| X["dropped"]
  CNI["CNI plugin gives every pod an IP<br/>Lesson 9.2 and 10.1"] -.-> P
  CNI -.-> C
```

## 🎯 You are done with this unit when

- [ ] You expose a Deployment with ClusterIP and NodePort, and explain how traffic reaches a pod.
- [ ] You route a host name to a Service with **Ingress** *and* with **Gateway API** (HTTPRoute), including TLS.
- [ ] You write a NetworkPolicy using both `podSelector` and `namespaceSelector`, and predict **AND vs OR**.
- [ ] You resolve a Service by DNS from a pod and know what CoreDNS's ConfigMap does.
- [ ] You can say what the CNI is and where its config lives on a node.

## 📖 Lessons

| Lesson | Topics | Course lab | Extra labs |
|---|---|---|---|
| [9 · Managing Application Access](lesson-09-managing-application-access/README.md) | network model, network plugins, Services, Ingress controller, Ingress rules, port-forward, **Gateway API** (+ TLS) | [Managing networking](lesson-09-managing-application-access/lesson-9-lab-managing-networking.md) | [Gateway API: HTTP, then TLS](lesson-09-managing-application-access/extra-lab-gateway-api.md) |
| [10 · Managing Networking](lesson-10-managing-networking/README.md) | CNI, Service auto-registration and DNS, **NetworkPolicy** (pods, namespaces), CoreDNS | [Using NetworkPolicies](lesson-10-managing-networking/lesson-10-lab-using-networkpolicies.md) | [DNS (CoreDNS) and the CNI](lesson-10-managing-networking/extra-lab-dns-and-cni.md) |

Lab controllers: `lab-setup/scripts/install-ingress-controller.sh` (Traefik, for Ingress) and `lab-setup/scripts/install-gateway-controller.sh` (Gateway API CRDs + NGINX Gateway Fabric). See [Lab setup](../lab-setup/README.md).

> ℹ️ The community **ingress-nginx** controller used in the course was retired in March 2026. On the exam a controller is pre-installed: run `kubectl get ingressclass` / `kubectl get gatewayclass` to find its name.

## ⚠️ Common mistakes (unit-wide)

- A Service with **no endpoints**: selector ≠ pod labels, or pods not Ready.
- `targetPort` is the **pod** port; `port` is the Service port; `nodePort` is on the node.
- Forgetting `ingressClassName`, so no controller picks the Ingress up.
- Writing an AND as an OR (a missing `-`) in a NetworkPolicy, or the reverse.
- Testing across namespaces with a short Service name and blaming the NetworkPolicy for a DNS failure.
- Testing a NetworkPolicy on a CNI that does not enforce it, then thinking "it works".
