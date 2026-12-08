# Lesson 11 · Managing Storage

> **Unit 4** · **Exam domain:** Storage (10 %) · **Course videos:** 7
> [⬅️ Unit 4](../README.md) · [Previous: Lesson 10](../../unit-3-networking/lesson-10-managing-networking/README.md) · [Next: Lesson 12](../lesson-12-auto-provisioning-storage/README.md)

Storage tasks on the exam are short and mechanical: write a PV, a PVC and a pod that mounts it, or explain why a claim is `Pending`. Practise the YAML once from the docs and these are easy points.

## 🎯 Learning objectives

- Explain how a pod reaches storage: directly through a pod volume, or indirectly through a PVC that binds to a PV.
- Use `emptyDir` and `hostPath` pod volumes and know when each fits.
- Write a PersistentVolume, a PersistentVolumeClaim and a pod that uses the claim.
- Predict whether a PVC binds, and fix it when it stays `Pending`.
- Choose a reclaim policy and recover a `Released` PV.
- Mount a ConfigMap and a Secret as files, and use them as environment variables.

## 📚 Notes

### 11.1 Understanding Kubernetes Storage Options

A pod spec has two lists that matter here: `containers` and `volumes`. A container only sees a volume after a `volumeMounts` entry points at it by name.

There are two ways to give a pod storage:

| Way | How | Portable? |
|---|---|---|
| **Pod volume** | the storage type (`hostPath`, `nfs`...) is written in the pod spec | no, the pod is tied to one storage backend |
| **PVC** | the pod names a claim; the claim asks for size and access mode only | yes, each cluster supplies its own backend |

```mermaid
flowchart LR
  P[Pod] -->|volumes.persistentVolumeClaim| C[PVC<br/>a request]
  C -->|binds to| V[PV<br/>the storage]
  V --> B[(Backend: hostPath, NFS, CSI disk...)]
  SC[StorageClass + provisioner] -.->|dynamic provisioning creates a PV for the PVC| V
```

| Object | Who creates it | Scope | What it is |
|---|---|---|---|
| Volume (in pod) | developer | part of the pod | `emptyDir`, `hostPath`, `configMap`, `secret`, `persistentVolumeClaim`... |
| **PersistentVolume** | admin, or a provisioner | cluster | a piece of storage |
| **PersistentVolumeClaim** | developer | namespace | a request for storage |
| **StorageClass** | admin | cluster | a template that creates PVs on demand (lesson 12) |

The ideal setup is dynamic: the PVC goes to a StorageClass, a provisioner creates a PV, the PV binds to the PVC. Without a provisioner, an admin creates PVs by hand (static provisioning). This lesson does it by hand; lesson 12 automates it.

### 11.2 Accessing Storage Through Pod Volumes

Pod volumes are the simplest option. Two you will use constantly:

| Type | Lives as long as | Typical use |
|---|---|---|
| `emptyDir` | the pod | scratch space, sharing files between containers in one pod |
| `hostPath` | the node's disk | lab storage, node-level agents reading `/var/log` |

Example in [`manifests/02-pod-volumes.yaml`](manifests/02-pod-volumes.yaml): two containers share one `emptyDir`.

```bash
k apply -f manifests/02-pod-volumes.yaml
k describe pod volumes-demo                         # Volumes section shows type EmptyDir
k exec volumes-demo -c writer -- sh -c 'echo shared > /shared/note'
k exec volumes-demo -c reader -- cat /shared/note   # same file, other container
```

With more than one container, `kubectl exec` needs `-c <container>`.

### 11.3 Configuring PersistentVolume (PV) Storage

A PV is a separate API object that describes one piece of storage, so the pod never has to know about it. There is no `kubectl create pv`: copy the example from the docs page *Configure a Pod to Use a PersistentVolume for Storage*.

The fields you set:

| Field | Purpose |
|---|---|
| `storageClassName` | a matching key for PVCs, even if no StorageClass object exists |
| `capacity.storage` | size, e.g. `1Gi` |
| `accessModes` | how it can be mounted (table below) |
| `persistentVolumeReclaimPolicy` | what happens after the claim is gone (11.6) |
| the backend | `hostPath`, `nfs`, `local`, `csi`... |

| Access mode | Short | Meaning |
|---|---|---|
| ReadWriteOnce | RWO | read-write by one **node** (several pods on that node may share it) |
| ReadOnlyMany | ROX | read-only by many nodes |
| ReadWriteMany | RWX | read-write by many nodes (NFS yes, most block disks no) |
| ReadWriteOncePod | RWOP | read-write by exactly one **pod** |

`hostPath` is fine for learning, but the data lives on whichever node the pod runs on. Move the pod or add replicas and the data does not follow. PVs are cluster-scoped: `k get pv` needs no `-n`.

### 11.4 Configuring PersistentVolumeClaim (PVC)

A PVC is the shopping list: size, access mode, class. It says nothing about the backend, which is why the same claim works in a cheap test cluster and an expensive production one.

Static binding happens when **all** of these hold:

- `storageClassName` is equal on PV and PVC.
- The PV offers the requested access mode.
- PV capacity is at least the request.
- A `selector` or `claimRef`, if set, fits.

Binding is one to one. A 500Mi claim bound to a 1Gi PV takes the whole 1Gi PV; nobody else can use the rest.

```bash
k get pv,pvc                  # PV CLAIM column shows <namespace>/<pvc>
k describe pvc <name>         # Events explain a Pending claim
```

### 11.5 Configuring Pod Storage with PVs and PVCs

The pod refers to the claim by name, then mounts the volume:

```yaml
spec:
  volumes:
  - name: web
    persistentVolumeClaim:
      claimName: lab-pvc
  containers:
  - name: nginx
    image: nginx:1.26
    volumeMounts:
    - name: web                         # must match the volume name
      mountPath: /usr/share/nginx/html
```

Full example: [`manifests/01-hostpath-pv-pvc-pod.yaml`](manifests/01-hostpath-pv-pvc-pod.yaml). To trace where data really lands with `hostPath`:

```bash
k get pod pv-pod -o wide           # which node?
k describe pv lab-pv               # Source: HostPath, Path: /storage
ssh w1 ls /storage                 # the files the pod wrote
```

With network or CSI storage you usually cannot browse the files like this; that depends on the backend.

### 11.6 Using Volume Reclaim Policies

The reclaim policy on a PV decides what happens once its PVC is deleted.

| Policy | Result | Default for |
|---|---|---|
| `Retain` | PV goes to `Released`, data kept; an admin cleans up before reuse | manually created PVs |
| `Delete` | PV and backing storage removed (needs a provisioner or plugin that can delete) | most dynamically provisioned PVs |
| `Recycle` | deprecated; it wiped and reused the volume, so a new claim could see old data | do not use |

A `Released` PV still holds a `claimRef` to the old claim, so new claims will not bind to it. To reuse it:

```bash
k patch pv <pv> -p '{"spec":{"claimRef":null}}'    # Released -> Available
k patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'   # change policy on an existing PV
```

### 11.7 Using ConfigMaps and Secrets as Volumes

ConfigMaps hold site-specific configuration in the cluster instead of on a server's disk. A Secret works the same way, but its values are base64-encoded (encoded, **not** encrypted) and handled a bit more carefully by the kubelet.

They feed a pod in three ways:

| Content | Consumed as |
|---|---|
| a config file | a volume: each key becomes a file in the mount path |
| variables | `env` / `envFrom`, or `k set env deploy/<d> --from=configmap/<cm>` |
| startup parameters | env vars referenced in `command`/`args` |

```bash
echo 'hello world' > index.html
k create cm web-index --from-file=index.html       # a directory works too: one key per file
k create secret generic db --from-literal=password=S3cret
k describe cm web-index                            # data: key = file name, value = file content
k create deploy webserver --image=nginx:1.26
k edit deploy webserver                            # add the volume and the volumeMount (below)
k exec deploy/webserver -- ls /usr/share/nginx/html
```

```yaml
    spec:                       # deployment .spec.template.spec
      volumes:
      - name: cmvol
        configMap:
          name: web-index
      containers:
      - name: nginx
        volumeMounts:
        - name: cmvol
          mountPath: /usr/share/nginx/html
```

- `items` mounts selected keys only; `subPath` mounts one key as a single file without hiding the rest of the directory (but a `subPath` mount does **not** receive updates).
- Mounted files update after the ConfigMap changes (within about a minute). Env vars never update; restart the pods.
- Example with both files and env vars: [`manifests/03-configmap-secret-volumes.yaml`](manifests/03-configmap-secret-volumes.yaml).

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k apply -f <file>` (or `k create -f <file>`) | create PV, PVC, pod from YAML (no imperative `create pv/pvc`) |
| `k get pods`, `k describe pod <p>` | pod status; Volumes section shows each volume's type |
| `k exec -it <p> -c <container> -- touch /path/file` | act inside one container of a multi-container pod |
| `k exec -it <p> -- sh` | shell in the pod, e.g. to write a file onto a mounted volume |
| `k get pv`, `k get pv,pvc` | PV status and the `CLAIM` it is bound to |
| `k describe pv <pv>` | source type and path (e.g. HostPath `/storage`) |
| `k describe pvc <pvc>` | Events explain a `Pending` claim |
| `k get storageclass` | which classes exist (none in a fresh kubeadm cluster) |
| `k get pod <p> -o wide` | which node runs the pod (where hostPath data lands) |
| `ssh <node> ls <path>` | look at hostPath data on that node |
| `k patch pv <pv> -p '{"spec":{"claimRef":null}}'` | `Released` → `Available` |
| `k patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'` | change reclaim policy |
| `k create cm <cm> --from-file=<file or dir>` | ConfigMap from a file, or one key per file in a directory |
| `k create cm <cm> --from-literal=k=v` | ConfigMap from values |
| `k create secret generic <s> --from-literal=k=v` | generic Secret |
| `k describe cm <cm>`, `k edit cm <cm>` | see or change the data section |
| `k create deploy webserver --image=nginx:1.26` | app to mount the ConfigMap into |
| `k edit deploy <d>` | add `volumes` and `volumeMounts` to the pod template |
| `k exec deploy/<d> -- ls <mountPath>` | check the mounted files |
| `k get deploy <d> -o yaml \| less` | the spec references the ConfigMap; its content is not copied in |
| `k set env deploy/<d> --from=configmap/<cm>` | load all keys as env vars |
| `k get secret <s> -o jsonpath='{.data.<key>}' \| base64 -d` | decode a Secret value |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| `Recycle` named as a third reclaim policy | use `Retain` or `Delete` only | `Recycle` is deprecated; dynamic provisioning replaced it |
| Cloud disk types (Azure Disk and similar) listed as PV backends | use the vendor's **CSI** driver (`csi:` in the PV, or a StorageClass) | the in-tree cloud volume plugins were migrated to CSI and their in-tree code removed |
| `kubectl exec -it pod` followed by the command | `k exec -it <pod> -- <cmd>` | current kubectl rejects the form without `--` |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 11 lab: Setting up storage](lesson-11-lab-setting-up-storage.md) | course lab | 7 min |
| [Reclaim policy and access modes](extra-lab-reclaim-policy-and-access-modes.md) | extra practice | 7 min |
| [ConfigMaps and Secrets as volumes](extra-lab-configmaps-and-secrets.md) | extra practice | 5 min |

## ⚠️ Common mistakes

- `storageClassName` differs between PV and PVC (`manual` on one, empty on the other): the PVC stays `Pending`.
- Requesting more than any PV offers, or an access mode no PV has.
- Writing the PV and PVC files and forgetting to `apply` one of them. Check `k get pv,pvc` after every step.
- hostPath data exists on **one** node; the pod landed on another and sees an empty directory.
- Expecting a `Retain` PV to bind again without clearing `claimRef`.
- Expecting env vars from a ConfigMap or Secret to change after an edit. Only mounted files update.
- Volume name in `volumeMounts` does not match the name under `volumes`.
