# Unit 1 · Cluster Setup, Maintenance & Security

> **Exam domain:** Cluster Architecture, Installation & Configuration, **25 %** of the exam · **Course:** Unit 1, lessons 1-5.

This is the unit where you *build the thing you will spend the rest of the course breaking*: architecture, a kubeadm install, node management, etcd backup and upgrades, and RBAC. Helm and Kustomize, the rest of this exam domain, are in [Unit 2, Lesson 7](../unit-2-workloads-scheduling/lesson-07-using-templating-tools/README.md). Do the labs with the video closed.

## 🎯 You are done with this unit when

- [ ] You built a cluster with `kubeadm` and joined two workers **without looking at notes**.
- [ ] You can back up etcd, delete something, restore, and get the something back.
- [ ] You upgraded the control plane **and** a worker by one minor version.
- [ ] You wrote a Role, a RoleBinding and a ServiceAccount binding from memory in under 5 minutes.
- [ ] You can explain `cordon` vs `drain` vs `uncordon`, and place a static pod on a given node.

## 📖 Lessons

| Lesson | Topics | Course lab | Extra labs |
|---|---|---|---|
| [1 · Understanding Kubernetes Architecture](lesson-01-understanding-kubernetes-architecture/README.md) | vanilla vs distributions, cloud vs on-prem, node roles, components | none | none |
| [2 · Creating a Kubernetes Cluster with kubeadm](lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) | node requirements, kernel settings, containerd, `kubeadm init`/`join`, kubeconfig, CNI, config file | [Building a Kubernetes cluster](lesson-02-creating-a-kubernetes-cluster-with-kubeadm/lesson-2-lab-building-a-kubernetes-cluster.md) | none |
| [3 · Managing Kubernetes Clusters](lesson-03-managing-kubernetes-clusters/README.md) | node analysis, `crictl`, static pods, cordon/drain, kubelet service | [Running static pods](lesson-03-managing-kubernetes-clusters/lesson-3-lab-running-static-pods.md) | [Node maintenance and crictl](lesson-03-managing-kubernetes-clusters/extra-lab-node-maintenance-and-crictl.md) |
| [4 · Performing Node Maintenance Tasks](lesson-04-performing-node-maintenance-tasks/README.md) | metrics-server, **etcd backup/restore**, **upgrades**, HA, cert expiry | [etcd backup and restore](lesson-04-performing-node-maintenance-tasks/lesson-4-lab-etcd-backup-and-restore.md) | [Cluster upgrade](lesson-04-performing-node-maintenance-tasks/extra-lab-cluster-upgrade.md) |
| [5 · Managing Security Settings](lesson-05-managing-security-settings/README.md) | API access, SecurityContext, ServiceAccounts, **RBAC**, user certificates | [Managing security](lesson-05-managing-security-settings/lesson-5-lab-managing-security.md) | parts 2-5 of the same lab |

Before Lesson 2, build (or at least read) the [lab setup](../lab-setup/README.md).

## ⚠️ Common mistakes (unit-wide)

- Forgetting `--` hurts nobody in the lab, but `kubectl exec pod ls` fails on current versions. Write `kubectl exec pod -- ls`.
- Editing the **wrong** data path in the etcd restore (the pod keeps running the old data).
- Upgrading `kubelet` **before** `kubeadm upgrade`, or skipping a minor version.
- `kubeadm.k8s.io/v1beta3` config files: current kubeadm wants `v1beta4`.
- Forgetting `--ignore-daemonsets` on `drain`.
- Doing a node task (static pod, kubelet fix) on the wrong node. Check the hostname in your prompt.
