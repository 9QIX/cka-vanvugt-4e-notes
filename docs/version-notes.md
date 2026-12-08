# Course version vs the exam

The course (Pearson *Certified Kubernetes Administrator (CKA), 4th Edition* by Sander van Vugt) was recorded against **Kubernetes 1.31**. The exam environment tracks a **newer minor version**, so some commands in the videos need updating. The exam is open-book: where a video disagrees with the current docs, **follow the docs**.

> Verify everything on this page against the Linux Foundation CKA page and the candidate handbook the week you book. Versions and domain weights change. This page was last checked **8 December 2026**.

| | Version |
|---|---|
| Course videos | Kubernetes 1.31 |
| This repo's lab default | `K8S_MINOR=v1.37` (override to build any minor) |
| CKA exam environment | the current Kubernetes minor, per the Linux Foundation |

## Differences that matter

This is the cross-cutting list. Each lesson README also ends its notes with an **"Updated since the course"** table for that lesson's own commands.

| Area | Course (1.31 era) | What to do now |
|---|---|---|
| Package repo & upgrade target | `pkgs.k8s.io/core:/stable:/v1.31/…` | use the repo for the version you build (`v1.37`); upgrade by switching the repo to the next minor |
| Container runtime | containerd from the distro or the instructor's script | **containerd 2.x** is required from Kubernetes 1.36; Ubuntu 24.04's `containerd` package is 1.x, so [`00-common.sh`](../lab-setup/scripts/00-common.sh) installs the official release binaries |
| kubeadm config file | `kubeadm.k8s.io/v1beta3` | **`v1beta4`**; `v1beta3` is deprecated and slated for removal (convert with `kubeadm config migrate`) |
| `kubectl exec` | `kubectl exec pod ls` sometimes works | always `kubectl exec pod -- ls` |
| etcd restore | `etcdctl snapshot restore` | `etcdutl snapshot restore` is the modern command (`etcdctl`'s is deprecated). Use whichever the **current docs page** shows |
| Ingress controller | course uses a community NGINX-based controller | the community **ingress-nginx** project was retired in March 2026; this repo uses Traefik for Ingress. On the exam a controller is pre-installed |
| CNI manifest | a single Calico manifest URL | this repo installs Calico with the Tigera operator (script resolves the latest release) |
| Course setup scripts | the [course repo](https://github.com/sandervanvugt/cka)'s scripts | still work (see below); this repo also ships its own, readable scripts in [`lab-setup/`](../lab-setup/README.md) |

## The course's own Git repository

The course's supporting files are public at **[github.com/sandervanvugt/cka](https://github.com/sandervanvugt/cka)**: node setup scripts, demo YAML files, the HA load-balancer files and the **sample-exam grade scripts**. It has no licence file, so nothing from it is copied here. Clone it next to this repo when a lesson uses one of its files. Checked **8 December 2026** (last updated upstream July 2026):

| File(s) | Still useful? | Notes |
|---|---|---|
| `setup-container.sh`, `setup-kubetools.sh` | ✅ yes | resolve the latest containerd/runc/Kubernetes at run time; now also handle Ubuntu 26.04. This repo's [`lab-setup/scripts`](../lab-setup/scripts) do the same job |
| `setup-kubetools-previousversion.sh` | ✅ yes | builds one minor behind, for upgrade practice (same as `K8S_MINOR=v1.36` here) |
| `setup-kubetools-specific-version.sh` | ❌ no | uses the legacy `apt.kubernetes.io` repo, which was frozen in 2023 and no longer works; use pkgs.k8s.io |
| `setup-lb-ubuntu.sh`, `keepalived.conf`, `haproxy.cfg`, `check_apiserver.sh` | ✅ for the HA demo | check the interface name in `keepalived.conf` (it is hard-coded) |
| `exam1-grade.sh`, `exam2-grade.sh` + `labs/exam*-task*.sh` | ✅ yes | grade the course's sample exams. They look nodes up **by name** (`control1-3`, `worker1`, `worker2`; exam 2 uses `control`), so build those exams on VMs with those names, not on this repo's `cp1/w1/w2` |
| `kubeadm-config.yaml` | ⚠️ outdated | `kubeadm.k8s.io/v1beta3` and Kubernetes 1.24. Use [this repo's `v1beta4` file](../unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/manifests/kubeadm-config.yaml) |
| `cluster-setup.txt`, `calico.yaml` | ⚠️ outdated | pin Calico v3.25 or a very old manifest. Install the current Calico (this repo uses the Tigera operator) |
| `traefik-ds.yaml`, `traefik-in.yaml` | ❌ no | Traefik v1.7 and `extensions/v1beta1` Ingress, removed in Kubernetes 1.22. This repo installs current Traefik with Helm |
| `http-routing.yaml`, `https-routing.yaml`, `tls-gateway.yaml` | ✅ yes | Gateway API v1 demos for NGINX Gateway Fabric (the class history shows NGF v2.6.x via its OCI Helm chart; [`install-gateway-controller.sh`](../lab-setup/scripts/install-gateway-controller.sh) installs the latest) |
| `resize_pvc.yaml` | ⚠️ mostly | shows `allowVolumeExpansion: true`; its PV uses the deprecated `Recycle` policy |
| `*history*.txt`, `july2026`, `may26.txt` … | 📖 reference | shell histories from live classes. The July 2026 one upgrades to **v1.36.2** with `kubeadm upgrade plan/apply/node`, which matches this repo's approach |

## Topics the current curriculum emphasises (read the docs once, try each on your cluster)

- **Gateway API** (covered in the course): `GatewayClass`, `Gateway`, `HTTPRoute`, TLS termination.
- **Helm** and **Kustomize** (covered): install/upgrade/rollback/template; base + overlay.
- **CRDs and operators**: what a `CustomResourceDefinition` is, listing custom resources, installing an operator. The course barely covers it.
- **CNI / CSI / CRI**: what each interface is for, where each plugs in.
- **Native sidecar containers** (covered): `initContainers` entry with `restartPolicy: Always`.
- **kubeadm cluster lifecycle**: install, upgrade, certificate renewal (`kubeadm certs check-expiration`).

## Course unit → exam domain

| Exam domain | Weight | Course unit | This repo |
|---|---|---|---|
| Troubleshooting | **30 %** | Unit 5 (+ troubleshooting tasks in Unit 6) | [Unit 5](../unit-5-troubleshooting/README.md) |
| Cluster Architecture, Installation & Configuration | 25 % | Unit 1 + Unit 2 lesson 7 (Helm, Kustomize) | [Unit 1](../unit-1-cluster-setup/README.md) |
| Services & Networking | 20 % | Unit 3 | [Unit 3](../unit-3-networking/README.md) |
| Workloads & Scheduling | 15 % | Unit 2 | [Unit 2](../unit-2-workloads-scheduling/README.md) |
| Storage | 10 % | Unit 4 | [Unit 4](../unit-4-storage/README.md) |

The exam: **2 hours**, hands-on tasks in a live terminal, **66 %** to pass, open book (kubernetes.io + helm.sh docs). Check the candidate handbook for the current format, retake policy and what the exam purchase includes (killer.sh simulator sessions have been part of it).
