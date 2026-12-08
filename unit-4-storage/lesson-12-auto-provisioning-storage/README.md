# Lesson 12 · Auto-Provisioning Storage

> **Unit 4** · **Exam domain:** Storage (10 %) · **Course videos:** 3
> [⬅️ Unit 4](../README.md) · [Previous: Lesson 11](../lesson-11-managing-storage/README.md) · [Next: Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md)

On the exam a StorageClass and its provisioner are already there. You must know how a PVC picks a class, what the default class does, and why a dynamic claim can still sit in `Pending`.

## 🧭 Context: where this lesson fits

- **The problem:** static provisioning ([lesson 11](../lesson-11-managing-storage/README.md)) needs an admin to create a PV before every claim. That does not scale and wastes space, because claims bind to whatever PV happens to fit. Dynamic provisioning creates a PV of exactly the requested size, at the moment it is needed.
- **Pattern you already know:** a StorageClass without a provisioner is like an Ingress without an Ingress controller ([lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md)). The API object is only a description; a controller running in the cluster does the work.
- **Built on:** the provisioner is a pod with a ServiceAccount and RBAC permissions ([lesson 5](../../unit-1-cluster-setup/lesson-05-managing-security-settings/README.md)), usually installed with Helm ([lesson 7](../../unit-2-workloads-scheduling/lesson-07-using-templating-tools/README.md)). StatefulSets ([lesson 6](../../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md)) use it to give each replica its own volume.
- **Next:** when a dynamic claim stays `Pending`, you troubleshoot it with the method from [lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md): `describe pvc`, then the provisioner pod's `describe` and `logs`.
- **Exam shapes:** "create a PVC using class X and mount it", "make class Y the default", "a PVC is Pending, find out why", "expand a PVC to 2Gi", "create a StorageClass with `WaitForFirstConsumer`".

```mermaid
flowchart LR
  Dev["Developer creates PVC"] --> SC["StorageClass<br/>provisioner, parameters"]
  SC --> Prov["Provisioner pod"]
  Prov -->|"creates volume"| Back[("Storage backend")]
  Prov -->|"creates PV pvc-uid"| PV["PersistentVolume"]
  PV -->|binds| PVCobj["PVC Bound"]
  PVCobj --> Pod["Pod mounts the claim"]
```

## 🎯 Learning objectives

- Explain how a StorageClass and a provisioner create PVs on demand.
- Mark a StorageClass as the default and predict which class a PVC gets.
- Read `provisioner`, `reclaimPolicy` and `volumeBindingMode` and know what each changes.
- Install a provisioner with Helm or a manifest and verify it creates PVs.
- Diagnose a dynamic PVC stuck in `Pending`.

## 📚 Notes

### 12.1 Using StorageClass

**What it is.** A StorageClass is a cluster-scoped template for creating PVs automatically. It names a provisioner, passes it parameters (disk type, replication, NFS path...) and sets defaults such as the reclaim policy for every PV it creates.

**Why it exists.** It lets an admin offer storage "flavours" (`fast`, `standard`, `shared`) once, and lets developers pick one by name in their PVC, without either side touching the other's objects. One cluster can have many classes for different kinds of storage.

**How it works.** It does nothing alone: like an Ingress without a controller, it needs a **provisioner** running in the cluster that does the actual work.

`storageClassName` has two jobs:

- With static PVs (lesson 11) it is only a matching key between PV and PVC; no StorageClass object needs to exist.
- With dynamic provisioning it names the StorageClass that should create the PV.

| PVC says | Result |
|---|---|
| `storageClassName: fast` | use class `fast` |
| no `storageClassName` field | use the **default** class |
| `storageClassName: ""` | no class at all: bind only to a static PV with no class |

```mermaid
flowchart TD
  A["PVC created"] --> B{"storageClassName field?"}
  B -->|"set to a name"| C["Use that class"]
  B -->|"set to empty string"| D["No class: static PVs without class only"]
  B -->|absent| E{"Default class exists?"}
  E -->|yes| F["Admission sets the default class on the PVC"]
  E -->|no| G["Pending until a default appears"]
  C --> H["Static PV match or dynamic provisioning"]
  F --> H
```

```bash
k get storageclass                               # the default shows "(default)"
k patch storageclass <sc> -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

Keep exactly one default. With no default, a class-less PVC stays `Pending` until a default class appears; since Kubernetes 1.28 the PVC is then assigned that class automatically.

The fields you read on a class:

| Field | Meaning |
|---|---|
| `provisioner` | who creates volumes (`kubernetes.io/no-provisioner` = static PVs only) |
| `reclaimPolicy` | copied to each PV it creates; `Delete` if not set |
| `volumeBindingMode` | `Immediate` (default) or `WaitForFirstConsumer` (wait until a pod using the claim is scheduled, so node-local storage is created on the right node) |
| `allowVolumeExpansion` | lets you grow a PVC by editing `resources.requests.storage` |
| `parameters` | provisioner-specific settings |

Example classes: [`manifests/04-storageclass.yaml`](manifests/04-storageclass.yaml).

**volumeBindingMode in depth.** With `Immediate`, the volume is created and bound as soon as the PVC exists. That is fine for network storage reachable from every node. For storage that only exists in one place (a node-local disk, or a cloud disk in one zone) it is risky: the volume may be created where the pod can never be scheduled. `WaitForFirstConsumer` delays provisioning and binding until the scheduler has chosen a node for a pod that uses the claim, then creates the volume where that pod will run.

```mermaid
sequenceDiagram
  participant D as Developer
  participant PC as PV controller
  participant S as Scheduler
  participant P as Provisioner
  D->>PC: create PVC (WaitForFirstConsumer)
  Note over PC: PVC stays Pending, event WaitForFirstConsumer
  D->>S: create Pod that uses the PVC
  S->>S: pick node w2 that fits the pod
  S->>PC: annotate PVC with selected node w2
  PC->>P: provision for node w2
  P->>PC: PV created with node affinity w2
  PC->>D: PVC Bound, pod starts on w2
```

| | `Immediate` | `WaitForFirstConsumer` |
|---|---|---|
| PVC binds | right away | when a pod using it is scheduled |
| `Pending` without a pod | means a problem | is normal |
| Good for | network storage reachable everywhere | local volumes, zonal disks |
| Scheduler takes storage location into account | no | yes |

**Volume expansion.** If the class has `allowVolumeExpansion: true`, you grow a bound PVC by raising `spec.resources.requests.storage` (`k edit pvc` or `k patch`). The provisioner resizes the backend, then the filesystem is grown, often while the pod keeps running. You cannot shrink a PVC. If the class does not allow expansion, the API server rejects the edit.

```bash
k patch pvc data -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'
k get pvc data -w                    # CAPACITY changes when the resize completes
k describe pvc data                  # conditions such as FileSystemResizePending
```

> 💡 If two classes carry the default annotation, Kubernetes uses the most recently created one, which is rarely what you want. `k get sc` shows `(default)` next to each; fix it so only one remains.

### 12.2 Understanding Storage Provisioners

**What it is.** A provisioner is an application, usually a Deployment, that watches for PVCs naming its class and creates matching PVs (and deletes them when the policy is `Delete`). Provisioners come from the wider CNCF ecosystem, not from Kubernetes itself. Most are installed with Helm; [Artifact Hub](https://artifacthub.io) has a storage category to search. The right provisioner depends on the storage you actually have.

**Why they are external.** Storage is vendor-specific. Kubernetes once shipped "in-tree" code for each cloud disk and storage system, which tied vendor bug fixes to Kubernetes releases. Modern provisioners are **CSI drivers** (Container Storage Interface): a vendor-neutral plugin API, so storage code lives outside Kubernetes. `k get csidrivers` lists the installed ones.

**How a CSI driver is built.** A CSI driver usually has two parts:

| Part | Runs as | Does |
|---|---|---|
| Controller plugin | a Deployment, plus helper sidecars (`external-provisioner`, `external-attacher`, `external-resizer`) | creates, deletes, attaches and resizes volumes through the storage API |
| Node plugin | a DaemonSet on every node | mounts the volume on the node and into the pod when the kubelet asks |

```mermaid
flowchart LR
  PVC["PVC<br/>storageClassName: x"] --> SC["StorageClass x<br/>provisioner: p"]
  SC --> PR[Provisioner pod p<br/>ServiceAccount + RBAC]
  PR -->|creates| PV[PV pvc-uuid]
  PV -->|binds| PVC
  PR --> ST[(Real storage)]
```

**The full dynamic provisioning flow:**

```mermaid
sequenceDiagram
  participant U as Developer
  participant API as API server
  participant PC as PV controller
  participant EP as external-provisioner
  participant SB as Storage backend
  participant K as kubelet and node plugin
  U->>API: create PVC class nfs-client
  PC->>API: no static PV fits, mark PVC for provisioner
  EP->>API: watch sees the PVC
  EP->>SB: create volume of requested size
  EP->>API: create PV pvc-uid with claimRef
  PC->>API: bind PVC and PV
  U->>API: create Pod using the PVC
  K->>SB: mount volume on node and into the pod
```

| Static provisioning | Dynamic provisioning |
|---|---|
| admin creates PVs in advance | provisioner creates a PV per claim |
| PV size fixed in advance; a claim may get a bigger PV | PV is exactly the requested size |
| default reclaim policy `Retain` | reclaim policy from the class, default `Delete` |
| PV names chosen by the admin | PV names `pvc-<uid of the claim>` |
| fine for labs and fixed hardware | the normal production setup |

> 💡 On the exam you do not install provisioners, but you may need to recognise that a broken provisioner is why a claim is `Pending`. `describe pvc` says "waiting for a volume to be created ... by the external provisioner"; the next step is the provisioner's pod.

### 12.3 Setting Up an NFS Storage Provisioner

The provisioner runs as a pod and talks to the API, so it needs a ServiceAccount plus Roles/ClusterRoles and bindings. A decent Helm chart creates all of that. It must be allowed to watch PVCs, create and delete PVs, read StorageClasses and write events.

```mermaid
flowchart TB
  subgraph NS["namespace nfs-provisioner"]
    SA["ServiceAccount"] --- Pod["provisioner pod"]
  end
  CR["ClusterRole: PVs, PVCs, StorageClasses, events"] --- CRB["ClusterRoleBinding"]
  CRB --- SA
  Pod -->|"mounts the export"| NFS[("NFS server<br/>/srv/nfs/k8s")]
  Pod -->|"one subdirectory per PVC"| NFS
  Nodes["kubelets with nfs-common"] -->|"mount for pods"| NFS
```

**How the NFS subdir provisioner works.** It mounts one NFS export and, for each new claim, creates a subdirectory in it and a PV that points at that subdirectory. Every node mounts the same share, so the pod can run anywhere and RWX works. It does not enforce the requested size: the PV says 50Mi, but the subdirectory can grow until the share is full.

Steps in a lab (none of the Linux part is exam material: there, storage is ready):

1. An NFS server exports a directory; every node has the NFS client. Check from **every** worker with `showmount -e <server>`: an empty answer means mounts will fail.

```bash
# on the NFS server (cp1 in the lab)
sudo apt install -y nfs-kernel-server
sudo mkdir -p /srv/nfs/k8s
echo '/srv/nfs/k8s 192.168.56.0/24(rw,sync,no_subtree_check,no_root_squash)' | sudo tee -a /etc/exports   # lab only
sudo exportfs -ra
sudo systemctl enable --now nfs-kernel-server     # enabled, so it survives a reboot
# on every worker
sudo apt install -y nfs-common
showmount -e 192.168.56.11                        # example IP: your NFS server
```

2. Install the NFS subdir external provisioner (a kubernetes-sigs project) with Helm, passing the server and path:

```bash
helm repo add nfs-subdir-external-provisioner https://kubernetes-sigs.github.io/nfs-subdir-external-provisioner/
helm install nfs-provisioner nfs-subdir-external-provisioner/nfs-subdir-external-provisioner \
  --namespace nfs-provisioner --create-namespace \
  --set nfs.server=192.168.56.11 --set nfs.path=/srv/nfs/k8s     # example IP: use your NFS server
```

3. The chart creates the StorageClass `nfs-client`. Create a PVC that names it and a `pvc-<uuid>` PV appears with no manual step.

This repo wraps those steps in [`install-nfs-provisioner.sh`](../../lab-setup/scripts/install-nfs-provisioner.sh). Install into its own namespace, not `default`. Prefer projects from kubernetes-sigs or the storage vendor itself over random charts: they follow the Kubernetes project's review and release process.

```bash
k -n nfs-provisioner get pods
k get sc                            # nfs-client
k describe sc nfs-client            # provisioner, reclaim policy, parameters
k apply -f manifests/04-storageclass.yaml   # includes PVC nfs-claim (storageClassName: nfs-client)
k get pvc,pv                        # PVC Bound to pvc-<uuid>, the size you asked for
```

Last step: a pod that mounts the claim, exactly as in lesson 11.

For production NFS the CSI driver `csi-driver-nfs` (kubernetes-csi) is the CSI-based alternative.

**Debugging a broken provisioner, the course lab story.** In the course lab the hostPath provisioner pod went into `CrashLoopBackOff` on an ARM laptop. The chain of evidence is worth memorising:

```mermaid
flowchart TD
  A["k get pvc: Pending"] --> B["k describe pvc:<br/>waiting for external provisioner"]
  B --> C["k get pods -A, grep provisioner:<br/>CrashLoopBackOff"]
  C --> D["k describe pod:<br/>exit code 255"]
  D --> E["k logs:<br/>exec format error"]
  E --> F["Cause: image built for another CPU architecture"]
```

**StatefulSets and per-replica storage.** A Deployment's replicas all share the PVC named in the pod template. A StatefulSet instead has `volumeClaimTemplates`: the controller creates one PVC per replica, named `<template>-<statefulset>-<ordinal>` (for example `data-db-0`, `data-db-1`). Each claim is dynamically provisioned through the class. When pod `db-0` is recreated, it gets the same claim back, so its data follows its identity. Example: [`manifests/05-statefulset-with-pvc.yaml`](manifests/05-statefulset-with-pvc.yaml).

```mermaid
flowchart LR
  STS["StatefulSet db<br/>volumeClaimTemplates: data"] --> P0["Pod db-0"]
  STS --> P1["Pod db-1"]
  P0 --> C0["PVC data-db-0"]
  P1 --> C1["PVC data-db-1"]
  C0 --> V0["PV pvc-uid-a"]
  C1 --> V1["PV pvc-uid-b"]
```

| | Deployment + PVC | StatefulSet + volumeClaimTemplates |
|---|---|---|
| Claims | one, shared by all replicas | one per replica, created automatically |
| Needs | RWX if replicas run on several nodes | RWO is enough |
| Scale down | claim stays | claims stay by default (`persistentVolumeClaimRetentionPolicy` can change that) |

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k get storageclass` / `k get sc` | classes; the default shows `(default)` |
| `k describe sc <sc>` | provisioner, reclaim policy, binding mode, parameters |
| `k patch sc <sc> -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'` | make a class the default (`"false"` to undo) |
| `k edit sc <sc>` | add the same annotation by hand |
| `k get csidrivers` | installed CSI drivers |
| `k patch pvc <pvc> -p '{"spec":{"resources":{"requests":{"storage":"2Gi"}}}}'` | expand a claim (class must allow expansion) |
| `sudo apt install -y nfs-kernel-server` / `nfs-common` | NFS server / client packages (Ubuntu) |
| `/etc/exports` + `sudo exportfs -ra` | define and reload NFS exports |
| `sudo systemctl enable --now nfs-kernel-server`, `systemctl status nfs-kernel-server` | start the NFS server and keep it enabled |
| `showmount -e <server>` | list exports as a client sees them |
| `helm repo add <name> <url>` | add a chart repository (find charts on Artifact Hub) |
| `helm install <release> <repo>/<chart> -n <ns> --create-namespace --set k=v` | install a provisioner chart |
| `k apply -f <url-pinned-to-a-tag>` | install a provisioner from its manifest (lesson 12 lab) |
| `k get pvc`, `k get pv` | claim Bound to an auto-created `pvc-<uuid>` PV |
| `k describe pvc <pvc>` | "waiting for first consumer" or "waiting for external provisioner" |
| `k get pods -A \| grep -i provisioner` | find the provisioner pod |
| `k describe pod <p>`, `k logs <p>` | why the provisioner pod fails (exit code, `exec format error`) |

## 📖 Key terms

| Term | Meaning |
|---|---|
| StorageClass | cluster-scoped template that tells a provisioner how to create PVs |
| Provisioner | controller that creates (and deletes) PVs and backend volumes for claims |
| Dynamic provisioning | PVs created on demand when a PVC names a class |
| Default StorageClass | class with `storageclass.kubernetes.io/is-default-class: "true"`, given to PVCs without `storageClassName` |
| `kubernetes.io/no-provisioner` | provisioner value for classes that only group static PVs |
| CSI | Container Storage Interface: vendor-neutral plugin API for storage drivers |
| CSI controller plugin | part of a driver that creates, attaches and resizes volumes |
| CSI node plugin | DaemonSet part of a driver that mounts volumes on each node |
| external-provisioner | CSI sidecar that watches PVCs and calls the driver to create volumes |
| `volumeBindingMode` | `Immediate` or `WaitForFirstConsumer`: when a claim is provisioned and bound |
| `WaitForFirstConsumer` | delay binding until a pod using the claim is scheduled |
| `allowVolumeExpansion` | class flag that permits growing PVCs |
| `parameters` | provisioner-specific settings on a class |
| `volumeClaimTemplates` | StatefulSet field that creates one PVC per replica |
| `persistentVolumeClaimRetentionPolicy` | StatefulSet field that decides whether replica PVCs are deleted on scale-down or delete |
| Artifact Hub | search site for Helm charts, including storage provisioners |
| NFS subdir external provisioner | kubernetes-sigs provisioner that makes one subdirectory per claim on an NFS share |
| `exec format error` | binary built for a different CPU architecture |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Lesson 12 lab installs a hostPath provisioner Helm chart that has no ARM image | use the Rancher **local-path-provisioner**, pinned to a release tag (see the lab) | it is maintained, multi-arch (amd64 and arm64) and needs nothing but a node directory |
| A class-less PVC stays `Pending` forever if no default class exists | it stays `Pending` only until a default class appears, then binds | retroactive default StorageClass assignment (GA in 1.28) |
| `apt install nfs-server` / `nfs-client`, export to `*` | Ubuntu packages `nfs-kernel-server` / `nfs-common`; export only to your node subnet, then `exportfs -ra` | those are the real package names; `*` with `no_root_squash` opens the share to any host |
| Install the provisioner in `default` | install into its own namespace (`--namespace x --create-namespace`) | easier to find, upgrade and remove |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 12 lab: Using the hostPath storage provisioner](lesson-12-lab-using-the-hostpath-storage-provisioner.md) | course lab | 10 min |
| [StorageClass and NFS dynamic provisioning](extra-lab-nfs-storage-provisioner.md) | extra practice | 12 min |

## ⚠️ Common mistakes

- A StorageClass with no working provisioner behind it: PVCs stay `Pending`, and `describe pvc` says it is waiting for the external provisioner. Check the provisioner pod next (`k get pods -A | grep -i provisioner`, then `describe` and `logs`).
- Reading `WaitForFirstConsumer` as broken: the PVC is `Pending` on purpose until a pod uses it.
- Two default classes, or none. `k get sc` shows which.
- Setting `storageClassName` on a PVC that should use the default class, and spelling it wrong.
- Leaving out `storageClassName` when a default class exists, and expecting it to bind to your static PV. Set it explicitly.
- Expecting StatefulSet PVCs to vanish with the StatefulSet. By default they stay until you delete them (`persistentVolumeClaimRetentionPolicy` on the StatefulSet can change that).
- `exec format error` in a provisioner's logs: the image was built for another CPU architecture.

## ✅ Self-check

<details><summary>Q: A cluster has a StorageClass `fast` but no pods in any namespace mention a provisioner. A PVC using `fast` stays Pending. Why?</summary>

A: A StorageClass is only a description. Without a running provisioner that handles its `provisioner` name, nothing creates the PV. `describe pvc` will say it is waiting for the external provisioner.
</details>

<details><summary>Q: What is the difference between leaving out `storageClassName` and setting it to `""`?</summary>

A: Leaving it out means "use the default class" (the admission controller fills it in). An empty string means "no class": the claim only binds to a static PV that also has no class, and is never dynamically provisioned.
</details>

<details><summary>Q: A PVC with a `WaitForFirstConsumer` class has been Pending for ten minutes. Is something broken?</summary>

A: Not necessarily. It waits until a pod that uses it is scheduled. If no pod uses it yet, `Pending` is expected. If a pod exists and is itself Pending, look at the pod's scheduling events.
</details>

<details><summary>Q: Why would anyone choose `WaitForFirstConsumer` over `Immediate`?</summary>

A: For storage that only exists on one node or in one zone. Provisioning after scheduling makes sure the volume is created where the pod can actually run, instead of the scheduler being forced to a node that cannot reach the volume.
</details>

<details><summary>Q: A dynamically provisioned PV contains important data. What happens when someone deletes its PVC, and how do you prevent loss?</summary>

A: Dynamic PVs inherit the class reclaim policy, usually `Delete`, so the PV and the backend volume are removed. Patch the PV to `persistentVolumeReclaimPolicy: Retain` before the claim is deleted.
</details>

<details><summary>Q: You try to grow a PVC from 1Gi to 2Gi and the API server refuses. What is the likely cause, and can you shrink a PVC?</summary>

A: The StorageClass does not have `allowVolumeExpansion: true` (or the claim has no class). Shrinking is never allowed.
</details>

<details><summary>Q: A StatefulSet `db` with 3 replicas uses a volumeClaimTemplate named `data`. Which PVCs exist, and what happens to them when you scale to 1?</summary>

A: `data-db-0`, `data-db-1` and `data-db-2`. By default, scaling to 1 keeps all three claims, so scaling back up reattaches the same data. `persistentVolumeClaimRetentionPolicy` can change this.
</details>

<details><summary>Q: Why does the NFS provisioner pod need a ServiceAccount and a ClusterRole?</summary>

A: It is a client of the API server: it must watch PVCs in all namespaces and create cluster-scoped PVs. Without RBAC permissions its requests are denied and no PVs appear.
</details>

## 🔗 References

- [Storage Classes](https://kubernetes.io/docs/concepts/storage/storage-classes/): every StorageClass field, default class, binding mode, expansion
- [Dynamic Volume Provisioning](https://kubernetes.io/docs/concepts/storage/dynamic-provisioning/): how a class and a provisioner create PVs on demand
- [Change the default StorageClass](https://kubernetes.io/docs/tasks/administer-cluster/change-default-storage-class/): the exact annotation commands
- [Persistent Volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/): binding, reclaim policies and expanding claims
- [Storage Capacity](https://kubernetes.io/docs/concepts/storage/storage-capacity/): how the scheduler uses capacity information with `WaitForFirstConsumer`
- [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/): `volumeClaimTemplates` and PVC retention policy
- [Volumes](https://kubernetes.io/docs/concepts/storage/volumes/): the `csi` volume type and the in-tree to CSI migration
- [Container Storage Interface (CSI) for Kubernetes GA](https://kubernetes.io/blog/2019/01/15/container-storage-interface-ga/): why storage drivers moved out of tree
- [Using Helm](https://helm.sh/docs/intro/using_helm/): `helm repo add`, `helm install`, `--set`
