<div align="center">

# ☸️ CKA Study Notes & Hands-On Labs

**Certified Kubernetes Administrator prep, built around Sander van Vugt's *CKA 4th Edition* course.**
Notes you can skim, labs you can replay, drills you can time.

[![validate](https://github.com/9QIX/cka-vanvugt-4e-notes/actions/workflows/validate.yml/badge.svg)](https://github.com/9QIX/cka-vanvugt-4e-notes/actions/workflows/validate.yml)
![Kubernetes](https://img.shields.io/badge/Kubernetes-1.37-326CE5?logo=kubernetes&logoColor=white)
![kubeadm](https://img.shields.io/badge/cluster-kubeadm%20%C2%B7%203%20nodes-326CE5)
![Labs](https://img.shields.io/badge/labs-hands--on%20%26%20replicable-2ea44f)
![License](https://img.shields.io/badge/license-MIT-blue)

[Quick start](#-quick-start) · [How to study](#-how-to-study-with-this-repo) · [Curriculum](#-curriculum) · [Practice](#-practice-and-drills) · [Summary](#-summary)

</div>

> **Unofficial.** This is an independent, personal study repository. It is not affiliated with or endorsed by Pearson, Sander van Vugt, the Linux Foundation or the CNCF. It contains **no course videos, transcripts or real exam questions**, only original notes, scripts and manifests. Buy the course; read the [Linux Foundation CKA page](https://training.linuxfoundation.org/certification/certified-kubernetes-administrator-cka/) for the current exam rules.

---

## 🚀 Quick start

You need a machine with ~8 GB free RAM, virtualization on, and [Vagrant](https://developer.hashicorp.com/vagrant) + VirtualBox (or three Ubuntu 24.04 VMs of your own).

```bash
git clone https://github.com/9QIX/cka-vanvugt-4e-notes.git
cd cka-vanvugt-4e-notes/lab-setup

vagrant up                      # 1 control plane + 2 workers, kubeadm + containerd + Calico (~10-15 min)
vagrant ssh cp1
kubectl get nodes               # cp1, w1, w2 -> Ready
vagrant snapshot save clean     # (from the host) your undo button: break things freely
```

Then open [Lesson 1](unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md) and work forward, lesson by lesson. Full instructions are in [`lab-setup/`](lab-setup/README.md), including the **bring-your-own-VMs** path and a **[VMware Workstation (Windows) path](lab-setup/vmware-workstation/README.md)** that needs no Vagrant.

> Labs show example node IPs (`192.168.56.x`). Use your own wherever a command shows one.

> **Replicable by design:** every lab is a copy-paste command sequence with a *verify* step and a *done-when* checklist. Versions resolve at install time; record yours in [`lab-setup/VERSIONS.md`](lab-setup/VERSIONS.md).

---

## 🧭 How to study with this repo

The exam is **hands-on**: a live terminal, real tasks, a clock. So the method is:

```mermaid
flowchart LR
  A[📖 Skim the lesson notes<br/>+ cheat sheet] --> B[🎬 Watch the course lesson<br/>1.25x]
  B --> C[⌨️ Do the lab<br/>video CLOSED]
  C --> D{Clean and under<br/>7 minutes?}
  D -- no --> E[📸 Revert snapshot,<br/>read the docs page, redo]
  E --> C
  D -- yes --> F[✅ Tick 'Done when'<br/>move on]
  F --> G[⏱️ Saturday: timed drill + break.sh]
```

1. **Read first, then watch.** Each lesson README follows the course videos in order, flags what changed since the course was recorded, and lists what is *actually tested*.
2. **Close the video for the lab.** Watching someone type is not practice. Type it yourself.
3. **Generate YAML, don't write it.** Learn the imperative commands in the [cheat sheet](docs/exam-cheatsheet.md); the clock is your enemy.
4. **Use the docs like the exam does**: kubernetes.io and helm.sh only. Bookmark the pages in the cheat sheet.
5. **Time everything.** A task is *done* when it is correct **and** under ~7 minutes.
6. **Break things on purpose.** Troubleshooting is 30 % of the exam and has the least video. Use [`break.sh`](unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/scripts/break.sh).
7. **Redo what you missed**, the next day, from a clean snapshot.

Short on time? Follow the [10-week plan built for skipped nights](docs/study-plan.md).

---

## 📚 Curriculum

The repo mirrors the course: **6 units → 13 lessons → sample exams**. Every lesson folder has its own **notes** (one section per course video, rewritten and updated for current Kubernetes), the **course lab** for that lesson, **extra labs**, and the manifests they use.

| Unit | Exam domain | Weight | Lessons | Labs |
|------|-------------|:------:|---------|:----:|
| 🔧 [**Lab setup**](lab-setup/README.md) | the cluster everything runs on | - | builds what Lesson 2 teaches | build |
| 1 · [**Cluster setup, maintenance & security**](unit-1-cluster-setup/README.md) | Cluster Architecture, Installation & Configuration | **25 %** | 1-5 | 4 + 2 extra |
| 2 · [**Workloads & scheduling**](unit-2-workloads-scheduling/README.md) | Workloads & Scheduling | **15 %** | 6-8 | 3 + 3 extra |
| 3 · [**Networking**](unit-3-networking/README.md) | Services & Networking | **20 %** | 9-10 | 2 + 2 extra |
| 4 · [**Storage**](unit-4-storage/README.md) | Storage | **10 %** | 11-12 | 2 + 3 extra |
| 5 · [**Troubleshooting**](unit-5-troubleshooting/README.md) | Troubleshooting | **30 %** | 13 | 1 + 2 extra + 9 drills |
| 6 · [**Sample exams**](unit-6-sample-exams/README.md) | all five | 100 % | instructions · 2 exams · summary | 2 exams |

> 📊 Troubleshooting is the **biggest** domain and has the **least** course video, so it gets its own drill tooling.

### Lesson index

| # | Lesson | Course lab |
|:-:|--------|------------|
| 1 | [Understanding Kubernetes architecture](unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md) | - |
| 2 | [Creating a Kubernetes cluster with kubeadm](unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) | [Building a Kubernetes cluster](unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/lesson-2-lab-building-a-kubernetes-cluster.md) |
| 3 | [Managing Kubernetes clusters](unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/README.md) | [Running static pods](unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/lesson-3-lab-running-static-pods.md) |
| 4 | [Performing node maintenance tasks](unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md) | [etcd backup and restore](unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/lesson-4-lab-etcd-backup-and-restore.md) |
| 5 | [Managing security settings](unit-1-cluster-setup/lesson-05-managing-security-settings/README.md) | [Managing security](unit-1-cluster-setup/lesson-05-managing-security-settings/lesson-5-lab-managing-security.md) |
| 6 | [Deploying Kubernetes applications](unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) | [Running a DaemonSet](unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/lesson-6-lab-running-a-daemonset.md) |
| 7 | [Using templating tools](unit-2-workloads-scheduling/lesson-07-using-templating-tools/README.md) | [Managing applications with Helm](unit-2-workloads-scheduling/lesson-07-using-templating-tools/lesson-7-lab-managing-applications-with-helm.md) |
| 8 | [Managing scheduling](unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) | [Configuring taints](unit-2-workloads-scheduling/lesson-08-managing-scheduling/lesson-8-lab-configuring-taints.md) |
| 9 | [Managing application access](unit-3-networking/lesson-09-managing-application-access/README.md) | [Managing networking](unit-3-networking/lesson-09-managing-application-access/lesson-9-lab-managing-networking.md) |
| 10 | [Managing networking](unit-3-networking/lesson-10-managing-networking/README.md) | [Using NetworkPolicies](unit-3-networking/lesson-10-managing-networking/lesson-10-lab-using-networkpolicies.md) |
| 11 | [Managing storage](unit-4-storage/lesson-11-managing-storage/README.md) | [Setting up storage](unit-4-storage/lesson-11-managing-storage/lesson-11-lab-setting-up-storage.md) |
| 12 | [Auto-provisioning storage](unit-4-storage/lesson-12-auto-provisioning-storage/README.md) | [Using the hostPath storage provisioner](unit-4-storage/lesson-12-auto-provisioning-storage/lesson-12-lab-using-the-hostpath-storage-provisioner.md) |
| 13 | [Logging, monitoring and troubleshooting](unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) | [Troubleshooting nodes](unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/lesson-13-lab-troubleshooting-nodes.md) |

### What each unit teaches you to do

<details>
<summary><b>Unit 1 · Cluster setup, maintenance & security</b> (25 %)</summary>

Build a cluster with kubeadm · static pods & `crictl` · cordon/drain · **etcd backup & restore** · **one-minor upgrades** · HA concepts · RBAC (Roles, ServiceAccounts, user certificates) · SecurityContext.
</details>

<details>
<summary><b>Unit 2 · Workloads & scheduling</b> (15 %)</summary>

Deployments, DaemonSets, StatefulSets · init containers & native sidecars · HPA · **Helm** · **Kustomize** · nodeSelector, affinity, **taints/tolerations** · requests/limits, ResourceQuota, LimitRange, PriorityClass.
</details>

<details>
<summary><b>Unit 3 · Networking</b> (20 %)</summary>

Services (ClusterIP/NodePort) · **Ingress** · **Gateway API (+TLS)** · **NetworkPolicy** (AND vs OR, default-deny, egress + DNS) · CoreDNS · the CNI.
</details>

<details>
<summary><b>Unit 4 · Storage</b> (10 %)</summary>

hostPath PV → PVC → Pod · reclaim policies & `Released` · ConfigMaps & Secrets as volumes · **StorageClass & dynamic provisioning** (NFS) · StatefulSet volume claims.
</details>

<details>
<summary><b>Unit 5 · Troubleshooting</b> (30 %)</summary>

The pod/Service/node method · reading `describe` Events · `journalctl` & `crictl` when `kubectl` is down · **nine scripted break-and-fix scenarios** with spoiler-protected solutions.
</details>

---

## 🎯 Practice and drills

| Resource | What it is |
|---|---|
| [**Cheat sheet**](docs/exam-cheatsheet.md) | aliases, imperative generators, jsonpath, debugging reflexes, gotchas |
| [**break.sh**](unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/scripts/break.sh) | breaks your cluster on purpose (kubelet, runtime, scheduler, API server, DNS, selectors, images, resources, taints) |
| [**Practice exam 1**](unit-6-sample-exams/exam-1.md) | 14 weighted tasks, broad sweep, [solutions](unit-6-sample-exams/exam-1-solutions.md) |
| [**Practice exam 2**](unit-6-sample-exams/exam-2.md) | 12 weighted tasks: upgrade, Gateway TLS, NFS storage, hard troubleshooting, [solutions](unit-6-sample-exams/exam-2-solutions.md) |
| [**Study plan**](docs/study-plan.md) | 10 weeks, designed to survive missed sessions, with a readiness gate |
| [**Course repo**](https://github.com/sandervanvugt/cka) | the instructor's public files: setup scripts, demo YAML, sample-exam grade scripts. What's still current is listed in the [version notes](docs/version-notes.md#the-courses-own-git-repository) |
| [**Version notes**](docs/version-notes.md) | where the 1.31-era course differs from today's exam (`v1beta4`, `etcdutl`, ingress-nginx retired…) |

The practice exams are **original** and are not real exam questions.

---

## 🗂️ Repository layout

```text
.
├── lab-setup/                 Vagrantfile + scripts: kubeadm cluster, add-ons (metrics, ingress, gateway, NFS, etcd tools)
│   └── vmware-workstation/    VMware (Windows) path: cloud-image VMs, static IPs, SSH key, no Kubernetes yet
├── unit-1-cluster-setup/      Unit 1 · lessons 01-05
│   ├── README.md              unit overview, done-when checklist, lesson table
│   └── lesson-NN-<topic>/     one folder per course lesson:
│       ├── README.md            lesson notes, one section per course video, "updated since the course"
│       ├── lesson-N-lab-*.md    the course's lab for this lesson
│       ├── extra-lab-*.md       extra practice
│       └── manifests/           YAML used by the notes and labs
├── unit-2-workloads-scheduling/  lessons 06-08 (Kustomize base/overlay in lesson 07)
├── unit-3-networking/         lessons 09-10
├── unit-4-storage/            lessons 11-12
├── unit-5-troubleshooting/    lesson 13 (+ SOLUTIONS.md · scripts/break.sh)
├── unit-6-sample-exams/       exam instructions · two timed exams + solutions · course summary
├── docs/                      cheat sheet · study plan · version notes
└── .github/workflows/         CI: shellcheck, kubeconform, secret/media guard
```

## ✅ Quality and what is verified

| Check | Status |
|---|---|
| Shell scripts: syntax + shellcheck | ✅ in CI |
| Kubernetes manifests: schema validation (kubeconform) and Kustomize rendering | ✅ in CI |
| No private keys, join tokens or course media in the repo | ✅ in CI |
| **A full live run of every lab on a fresh cluster** | 🔲 **yours to confirm.** Tick the checklist in [`VERSIONS.md`](lab-setup/VERSIONS.md) and open an issue if a step breaks |

Labs were written from the official Kubernetes documentation and the course's lab objectives. The docs win if anything here disagrees.

## 🤝 Contributing

Found a wrong flag, a stale version, or a lab that does not work on your setup? Open an issue or a PR. A good PR includes the Kubernetes version you tested on. New `break.sh` scenarios are very welcome: add the scenario, a one-line ticket, and a solution in [`SOLUTIONS.md`](unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/SOLUTIONS.md).

Please do **not** submit real exam questions, course videos, transcripts or anything under a licence that forbids sharing.

---

## 🧾 Summary

**What this is:** a public, replicable, hands-on study kit for the CKA: lesson-by-lesson notes that follow the course and are updated for current Kubernetes, 24 labs (one course lab per lesson plus extras) and a 9-scenario fault-injection tool on a 3-node kubeadm cluster you can rebuild in minutes, two original timed practice exams, a cheat sheet, and a 10-week plan.

**The study loop in one line:** *skim → watch → type the lab with the video closed → time it → snapshot-revert and redo until it is clean and under 7 minutes.*

**Where the points are:**

| Priority | Domain (weight) | Non-negotiable skills |
|---|---|---|
| 1 | Troubleshooting (30 %) | node `NotReady` (kubelet/containerd), broken static pods with `kubectl` down, Service endpoints, `describe` Events |
| 2 | Cluster (25 %) | **etcd backup/restore, kubeadm upgrade**, RBAC, drain/uncordon |
| 3 | Networking (20 %) | **NetworkPolicy (AND vs OR)**, Ingress/Gateway API, DNS |
| 4 | Workloads (15 %) | taints/tolerations, quota/LimitRange, Helm/Kustomize, HPA |
| 5 | Storage (10 %) | PV/PVC/StorageClass, reclaim policy, ConfigMap/Secret volumes |

**Exam-day habits:** `kubectl config use-context` first · generate YAML with `$do` · `kubectl explain` for fields · flag anything over ~7 minutes · verify every task · last 15 minutes for flagged tasks.

**Before you sit:** both practice exams ≥ 66 % and the readiness gate in the [study plan](docs/study-plan.md) passed. Not ready means move the date, not sit anyway.

**Start here →** [`lab-setup/`](lab-setup/README.md), then [Lesson 1](unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md).

<div align="center">

*MIT licensed · Unofficial study notes · Good luck, and break things responsibly* ☸️

</div>
