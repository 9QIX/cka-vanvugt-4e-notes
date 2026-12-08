# Lesson 12 · Auto-Provisioning Storage

> **Unit 4** · **Exam domain:** Storage (10 %) · **Course videos:** 3
> [⬅️ Unit 4](../README.md) · [Previous: Lesson 11](../lesson-11-managing-storage/README.md) · [Next: Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md)

On the exam a StorageClass and its provisioner are already there. You must know how a PVC picks a class, what the default class does, and why a dynamic claim can still sit in `Pending`.

## 🎯 Learning objectives

- Explain how a StorageClass and a provisioner create PVs on demand.
- Mark a StorageClass as the default and predict which class a PVC gets.
- Read `provisioner`, `reclaimPolicy` and `volumeBindingMode` and know what each changes.
- Install a provisioner with Helm or a manifest and verify it creates PVs.
- Diagnose a dynamic PVC stuck in `Pending`.

## 📚 Notes

### 12.1 Using StorageClass

A StorageClass is a cluster-scoped template for creating PVs automatically. It does nothing alone: like an Ingress without a controller, it needs a **provisioner** running in the cluster that does the actual work.

`storageClassName` has two jobs:

- With static PVs (lesson 11) it is only a matching key between PV and PVC; no StorageClass object needs to exist.
- With dynamic provisioning it names the StorageClass that should create the PV.

| PVC says | Result |
|---|---|
| `storageClassName: fast` | use class `fast` |
| no `storageClassName` field | use the **default** class |
| `storageClassName: ""` | no class at all: bind only to a static PV with no class |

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

### 12.2 Understanding Storage Provisioners

A provisioner is an application, usually a Deployment, that watches for PVCs naming its class and creates matching PVs (and deletes them when the policy is `Delete`). Most are installed with Helm; [Artifact Hub](https://artifacthub.io) has a storage category to search. The right provisioner depends on the storage you actually have.

Modern provisioners are **CSI drivers** (Container Storage Interface): a vendor-neutral plugin API, so storage code lives outside Kubernetes. `k get csidrivers` lists the installed ones.

```mermaid
flowchart LR
  PVC[PVC<br/>storageClassName: x] --> SC[StorageClass x<br/>provisioner: p]
  SC --> PR[Provisioner pod p<br/>ServiceAccount + RBAC]
  PR -->|creates| PV[PV pvc-uuid]
  PV -->|binds| PVC
  PR --> ST[(Real storage)]
```

### 12.3 Setting Up an NFS Storage Provisioner

The provisioner runs as a pod and talks to the API, so it needs a ServiceAccount plus Roles/ClusterRoles and bindings. A decent Helm chart creates all of that.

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

This repo wraps those steps in [`install-nfs-provisioner.sh`](../../lab-setup/scripts/install-nfs-provisioner.sh). Install into its own namespace, not `default`.

```bash
k -n nfs-provisioner get pods
k get sc                            # nfs-client
k describe sc nfs-client            # provisioner, reclaim policy, parameters
k apply -f manifests/04-storageclass.yaml   # includes PVC nfs-claim (storageClassName: nfs-client)
k get pvc,pv                        # PVC Bound to pvc-<uuid>, the size you asked for
```

Last step: a pod that mounts the claim, exactly as in lesson 11.

For production NFS the CSI driver `csi-driver-nfs` (kubernetes-csi) is the CSI-based alternative.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k get storageclass` / `k get sc` | classes; the default shows `(default)` |
| `k describe sc <sc>` | provisioner, reclaim policy, binding mode, parameters |
| `k patch sc <sc> -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'` | make a class the default (`"false"` to undo) |
| `k edit sc <sc>` | add the same annotation by hand |
| `k get csidrivers` | installed CSI drivers |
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
