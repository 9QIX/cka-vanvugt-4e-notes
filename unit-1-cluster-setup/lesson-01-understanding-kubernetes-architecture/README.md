# Lesson 1 · Understanding Kubernetes Architecture

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 4
> [⬅️ Unit 1](../README.md) · [Previous: Lab setup](../../lab-setup/README.md) · [Next: Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md)

No exam task asks you to "explain the architecture", but every troubleshooting task assumes you know which component runs where and how it is started. This lesson is that map.

## 🎯 Learning objectives

- Explain what "vanilla" Kubernetes includes and what you must add from the ecosystem.
- Tell the difference between a managed cloud service, an on-premises distribution and a learning tool.
- Name the control-plane components and the node components, and how each is started on a kubeadm cluster.
- Describe the path of a `kubectl run` request from the client to a running container.

## 📚 Notes

### 1.1 Vanilla Kubernetes and the Ecosystem

**Vanilla Kubernetes** = the upstream open-source project, installed with `kubeadm` from the project's own packages. It gives you the core (API server, scheduler, controllers, kubelet), but **not** a complete platform.

| Not included in vanilla | You add it from the ecosystem, for example |
|---|---|
| Pod networking (CNI plugin) | Calico, Cilium, Flannel |
| Ingress / Gateway controller | Traefik, Envoy Gateway, Cilium |
| Metrics for `kubectl top` / HPA | metrics-server |
| Dynamic storage provisioning | a CSI driver or provisioner |
| Dashboards, observability | Prometheus, Grafana, ... |

The **CNCF** (Cloud Native Computing Foundation) hosts Kubernetes and most of these add-on projects. Its landscape page is the catalogue.

Release rhythm: upstream ships about **three minor releases a year**, and each minor is supported for roughly 14 months. That is why the exam environment, this repo (1.37) and the course (1.31) differ.

### 1.2 Running Kubernetes in Cloud or On-Premises

| Where | What it looks like | Your control-plane work |
|---|---|---|
| Public cloud (managed) | EKS, AKS, GKE | none, the provider runs it |
| On-premises / own VMs | kubeadm or a distribution | all of it: install, upgrade, back up etcd |
| All-in-one learning | minikube, kind, k3s | minimal, single machine |

The CKA exam uses **kubeadm-built clusters**, so practise on one (see [Lab setup](../../lab-setup/README.md)). Minikube and kind hide exactly the parts the exam tests.

### 1.3 Kubernetes Distributions

A distribution = vanilla Kubernetes + chosen ecosystem products + support. Two traits to know:

- **Version lag:** distributions usually trail upstream by one or two minors.
- **Opinionated or not:** some pick one product per job (one CNI, one ingress) and support only that; others let you choose.

| Type | Examples |
|---|---|
| Cloud | Amazon EKS, Azure AKS, Google GKE |
| On-premises | Red Hat OpenShift, SUSE Rancher (RKE2), Canonical Kubernetes, Google's GKE Enterprise (formerly Anthos) |
| Minimal / learning | minikube, k3s, kind |

### 1.4 Kubernetes Node Roles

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

- **Control plane:** one node or several (HA). Runs the core services and should not run user workloads (kubeadm taints it `node-role.kubernetes.io/control-plane:NoSchedule`).
- **Workers:** run user pods. Every node, control plane included, needs a container runtime and the kubelet.
- You do not need Docker on the nodes. Kubernetes talks to the runtime through the **CRI**.

> 🔑 Static pod manifests live in `/etc/kubernetes/manifests/` on the control plane. The kubelet starts them directly, without the API server. Edit one and the kubelet recreates the pod. This is how you fix a broken control plane.

What happens on `kubectl run web --image=nginx`:

1. `kubectl` sends the request to **kube-apiserver**, which stores the pod in **etcd**.
2. **kube-scheduler** notices an unscheduled pod and writes a node name into it.
3. The **kubelet** on that node sees the assignment and asks **containerd** to start the containers.
4. The **CNI plugin** gives the pod an IP address.

### 🧾 Command reference

The course videos for this lesson are concept-only (no commands typed). These commands let you see the architecture on your own cluster:

| Command | What it does |
|---|---|
| `k get nodes -o wide` | lists nodes with role, version, IP and container runtime |
| `k get pods -n kube-system -o wide` | shows which components run as pods, and on which node |
| `ls /etc/kubernetes/manifests/` | (on cp1) the static pod manifests for etcd, apiserver, scheduler, controller-manager |
| `systemctl status kubelet containerd` | (on any node) the two components that are systemd services |
| `k describe node cp1 \| grep -i taint` | the control-plane taint that keeps user pods off |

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
