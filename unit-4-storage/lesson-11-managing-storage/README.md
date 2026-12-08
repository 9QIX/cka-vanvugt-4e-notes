# Lesson 11 · Managing Storage

> **Unit 4** · **Exam domain:** Storage (10 %) · **Course videos:** 7
> [⬅️ Unit 4](../README.md) · [Previous: Lesson 10](../../unit-3-networking/lesson-10-managing-networking/README.md) · [Next: Lesson 12](../lesson-12-auto-provisioning-storage/README.md)

Storage tasks on the exam are short and mechanical: write a PV, a PVC and a pod that mounts it, or explain why a claim is `Pending`. Practise the YAML once from the docs and these are easy points. This lesson also explains *why* the objects look the way they do, so you can reason about a broken claim instead of guessing.

## 🧭 Context: where this lesson fits

- **The problem:** a container's filesystem is thrown away when the container is replaced. Restarts, rescheduling, rolling updates and node failures all replace containers, so anything written inside them is lost. Volumes give a pod storage that outlives one container, and persistent volumes give it storage that outlives the pod.
- **Earlier lessons:** Deployments and StatefulSets ([lesson 6](../../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md)) create the pods that use this storage. RBAC ([lesson 5](../../unit-1-cluster-setup/lesson-05-managing-security-settings/README.md)) decides who may create PVs (cluster-scoped, an admin job) and PVCs (namespaced, a developer job). Scheduling ([lesson 8](../../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md)) matters because a `hostPath` volume ties data to one node.
- **Next lesson:** [lesson 12](../lesson-12-auto-provisioning-storage/README.md) replaces the hand-made PV with a StorageClass and a provisioner that create PVs on demand.
- **Exam shapes:** "create a PV of 1Gi with hostPath /x and a PVC that binds to it", "mount the claim in a pod at /y", "a PVC is Pending, fix it", "change the reclaim policy", "mount a ConfigMap as a file", "expose a Secret as env vars".

```mermaid
flowchart LR
  subgraph Dev["Developer (namespace)"]
    Pod["Pod: volumes + volumeMounts"]
    PVC["PVC: size, access mode, class"]
    CM["ConfigMap / Secret"]
  end
  subgraph Admin["Admin (cluster)"]
    PV["PersistentVolume"]
    SC["StorageClass (lesson 12)"]
  end
  Pod -->|claimName| PVC
  Pod -->|"configMap / secret volume"| CM
  PVC -->|"binds 1:1"| PV
  SC -.->|creates on demand| PV
  PV --> Disk[("Real storage: disk, NFS, CSI")]
```

## 🎯 Learning objectives

- Explain how a pod reaches storage: directly through a pod volume, or indirectly through a PVC that binds to a PV.
- Use `emptyDir` and `hostPath` pod volumes and know when each fits.
- Write a PersistentVolume, a PersistentVolumeClaim and a pod that uses the claim.
- Predict whether a PVC binds, and fix it when it stays `Pending`.
- Choose a reclaim policy and recover a `Released` PV.
- Mount a ConfigMap and a Secret as files, and use them as environment variables.

## 📚 Notes

### 11.1 Understanding Kubernetes Storage Options

**Why storage needs its own objects.** Each container starts from its image plus a thin writable layer. That layer belongs to the container instance: when the container crashes and the kubelet starts a new one, or the pod is rescheduled to another node, the layer is gone. Kubernetes is built on the idea that pods are disposable, so any data that matters must live somewhere outside the container. That "somewhere" is a **volume**.

**What a volume is.** A volume is a directory that the kubelet prepares before the containers start and then mounts into one or more containers. Where the bytes really live depends on the volume type: node memory, the node's disk, a network share or a cloud disk.

A pod spec has two lists that matter here: `containers` and `volumes`. A container only sees a volume after a `volumeMounts` entry points at it by name. The volume is defined once at pod level; each container decides whether and where to mount it.

```mermaid
flowchart TB
  subgraph PodSpec["Pod spec"]
    V["volumes: name=data, type=..."]
    C1["container A<br/>volumeMounts: data at /var/www"]
    C2["container B<br/>volumeMounts: data at /input"]
  end
  C1 -->|name match| V
  C2 -->|name match| V
  V --> Src[("Backing storage")]
```

There are two ways to give a pod storage:

| Way | How | Portable? |
|---|---|---|
| **Pod volume** | the storage type (`hostPath`, `nfs`...) is written in the pod spec | no, the pod is tied to one storage backend |
| **PVC** | the pod names a claim; the claim asks for size and access mode only | yes, each cluster supplies its own backend |

The portable way exists because the person who writes the application should not have to know whether production uses a SAN, NFS or a cloud disk. The pod says "I need a claim called `data`", the claim says "I need 5Gi that one node can write", and each cluster answers that request with whatever storage it has. The same manifests then run in a cheap test cluster and in an expensive production cluster.

```mermaid
flowchart LR
  P[Pod] -->|"volumes.persistentVolumeClaim"| C[PVC<br/>a request]
  C -->|binds to| V[PV<br/>the storage]
  V --> B[("Backend: hostPath, NFS, CSI disk")]
  SC[StorageClass + provisioner] -.->|dynamic provisioning creates a PV for the PVC| V
```

| Object | Who creates it | Scope | What it is |
|---|---|---|---|
| Volume (in pod) | developer | part of the pod | `emptyDir`, `hostPath`, `configMap`, `secret`, `persistentVolumeClaim`... |
| **PersistentVolume** | admin, or a provisioner | cluster | a piece of storage |
| **PersistentVolumeClaim** | developer | namespace | a request for storage |
| **StorageClass** | admin | cluster | a template that creates PVs on demand (lesson 12) |

**Who owns what.** The split mirrors a real organisation. The cluster admin knows the storage hardware and creates PVs or StorageClasses. The developer knows the application and writes PVCs. RBAC normally lets developers create PVCs in their namespace but not PVs, which are cluster-wide.

**Static vs dynamic.** The ideal setup is dynamic: the PVC goes to a StorageClass, a provisioner creates a PV, the PV binds to the PVC. Without a provisioner, an admin creates PVs by hand (static provisioning). This lesson does it by hand; lesson 12 automates it.

**Volume lifetimes compared.** The single most useful mental model is "how long does the data live?"

| Volume type | Data lives as long as | Where the bytes are | Typical use |
|---|---|---|---|
| container writable layer | the container | node disk, overlay filesystem | nothing you want to keep |
| `emptyDir` | the pod (survives container restarts) | node disk, or RAM with `medium: Memory` | scratch space, sharing between containers |
| `configMap`, `secret`, `downwardAPI`, `projected` | the source object | generated by the kubelet from API data | config files, credentials, pod metadata |
| `hostPath` | the node's disk | a fixed path on one node | node agents, labs |
| `persistentVolumeClaim` | the PV, independent of any pod | whatever backs the PV | databases, uploads, any real state |

> 💡 If a question says "data must survive the pod being deleted", the answer is a PVC. If it says "share files between two containers in the same pod", the answer is `emptyDir`.

### 11.2 Accessing Storage Through Pod Volumes

**What it is.** A pod volume declares the storage directly in the pod manifest. It is the foundation of everything else: even a PVC is consumed as a pod volume of type `persistentVolumeClaim`, and ConfigMaps are just another pod volume type.

**Why use one.** It is simple and needs no other objects. The cost is portability: a pod that says `nfs: server: 10.0.0.5` only works where that server exists.

Pod volumes are the simplest option. Two you will use constantly:

| Type | Lives as long as | Typical use |
|---|---|---|
| `emptyDir` | the pod | scratch space, sharing files between containers in one pod |
| `hostPath` | the node's disk | lab storage, node-level agents reading `/var/log` |

**How `emptyDir` works.** The kubelet creates an empty directory on the node when the pod is assigned there. Every container that mounts it sees the same files. A container crash does not touch it; deleting the pod (or moving it to another node) deletes it. With `medium: Memory` the kubelet uses a tmpfs (RAM), which is fast but counts against the container's memory. `sizeLimit` caps it, and the kubelet evicts the pod if it grows past the limit.

**How `hostPath` works.** The kubelet bind-mounts a path that already exists on the node (or creates it, with `type: DirectoryOrCreate`). The data stays on that node after the pod is gone, but a pod scheduled on another node sees a different, probably empty, directory. `hostPath` also gives the pod access to the node's filesystem, which is a security risk outside labs.

```mermaid
flowchart LR
  subgraph N1["Node w1"]
    subgraph P["Pod volumes-demo"]
      W["writer container"]
      R["reader container"]
    end
    E[("emptyDir<br/>deleted with the pod")]
    H[("hostPath /storage<br/>stays on w1")]
  end
  W --> E
  R --> E
  P -.->|"if it used hostPath"| H
```

Example in [`manifests/02-pod-volumes.yaml`](manifests/02-pod-volumes.yaml): two containers share one `emptyDir`.

```bash
k apply -f manifests/02-pod-volumes.yaml
k describe pod volumes-demo                         # Volumes section shows type EmptyDir
k exec volumes-demo -c writer -- sh -c 'echo shared > /shared/note'
k exec volumes-demo -c reader -- cat /shared/note   # same file, other container
```

What this proves: one volume, two mount points, one set of files. With more than one container, `kubectl exec` needs `-c <container>`.

| | `emptyDir` | `hostPath` | PVC |
|---|---|---|---|
| Survives container restart | yes | yes | yes |
| Survives pod deletion | no | yes, on that node | yes |
| Follows the pod to another node | no | no | yes, if the backend is network storage |
| Needs an admin object | no | no | a PV or a StorageClass |
| Safe for production state | no | rarely | yes |

> 💡 The Volumes section of `k describe pod` lists each volume with its type. It is the fastest way to check what a pod really mounts.

### 11.3 Configuring PersistentVolume (PV) Storage

**What it is.** A PV is a separate, cluster-scoped API object that describes one piece of real storage: how big it is, how it may be mounted and which backend holds it.

**Why it exists.** It moves the storage details out of the pod. The pod refers to a claim, the claim binds to a PV, and only the PV knows that the data really lives on NFS server X or cloud disk Y. That decoupling is what makes the application manifests cloud-native.

**How it is created.** By hand (static provisioning, this lesson) or by a provisioner reacting to a claim (dynamic provisioning, lesson 12). There is no `kubectl create pv`: copy the example from the docs page *Configure a Pod to Use a PersistentVolume for Storage*.

The fields you set:

| Field | Purpose |
|---|---|
| `storageClassName` | a matching key for PVCs, even if no StorageClass object exists |
| `capacity.storage` | size, e.g. `1Gi` |
| `accessModes` | how it can be mounted (table below) |
| `persistentVolumeReclaimPolicy` | what happens after the claim is gone (11.6) |
| the backend | `hostPath`, `nfs`, `local`, `csi`... |

**Access modes.** An access mode is a promise about how many nodes or pods may mount the volume, and whether they may write. The backend decides which modes it can really offer: a block device attached to one VM cannot be written from two nodes at once, while an NFS share can.

| Access mode | Short | Meaning |
|---|---|---|
| ReadWriteOnce | RWO | read-write by one **node** (several pods on that node may share it) |
| ReadOnlyMany | ROX | read-only by many nodes |
| ReadWriteMany | RWX | read-write by many nodes (NFS yes, most block disks no) |
| ReadWriteOncePod | RWOP | read-write by exactly one **pod** |

A PV may list several modes, but a single PV is mounted with one mode at a time. The claim must ask for a mode the PV lists.

**PV lifecycle.** A PV moves through a small set of phases. `k get pv` shows the current one in the `STATUS` column.

```mermaid
stateDiagram-v2
  [*] --> Available: PV created
  Available --> Bound: a matching PVC claims it
  Bound --> Released: the PVC is deleted
  Released --> Available: admin clears claimRef (Retain)
  Released --> [*]: Delete policy removes PV and storage
  Released --> Failed: automatic reclaim failed
  Failed --> [*]: admin cleans up
```

| Phase | Meaning |
|---|---|
| `Available` | free, not yet bound to a claim |
| `Bound` | bound to exactly one claim |
| `Released` | the claim is gone, but the PV still holds the old data and the old `claimRef` |
| `Failed` | automatic reclamation did not work |

`hostPath` is fine for learning, but the data lives on whichever node the pod runs on. Move the pod or add replicas and the data does not follow. PVs are cluster-scoped: `k get pv` needs no `-n`.

> 💡 On the exam, search the docs for "persistent volume storage" and copy the PV, PVC and Pod from the task page. Change name, size, path and class; leave the rest.

### 11.4 Configuring PersistentVolumeClaim (PVC)

**What it is.** A PVC is the shopping list: size, access mode, class. It says nothing about the backend, which is why the same claim works in a cheap test cluster and an expensive production one.

**Why it exists.** It gives developers a namespaced, backend-neutral way to ask for storage, and it gives the cluster a single object to track "this storage belongs to that application".

**How binding works.** A control loop in the controller manager (the PV controller) watches for unbound claims. For each one it looks for a PV that satisfies the claim, then writes the link in both directions: `spec.volumeName` on the PVC and `spec.claimRef` on the PV. If nothing fits and there is no provisioner, the claim waits in `Pending` until a fitting PV appears.

Static binding happens when **all** of these hold:

- `storageClassName` is equal on PV and PVC.
- The PV offers the requested access mode.
- PV capacity is at least the request.
- A `selector` or `claimRef`, if set, fits.

Among the PVs that fit, the binder prefers the smallest one, to waste as little as possible.

```mermaid
flowchart TD
  A["New PVC"] --> B{"PV with same storageClassName?"}
  B -->|no| D{"Class has a provisioner?"}
  B -->|yes| C{"Access mode offered and capacity at least the request?"}
  C -->|no| D
  C -->|yes| E["Bind: PVC.volumeName and PV.claimRef set"]
  D -->|yes| F["Provisioner creates a PV (lesson 12)"]
  D -->|no| G["PVC stays Pending"]
  F --> E
```

Binding is one to one. A 500Mi claim bound to a 1Gi PV takes the whole 1Gi PV; nobody else can use the rest. The PVC's `CAPACITY` column then shows `1Gi`, the size of the PV, not the request.

**PVC lifecycle.**

```mermaid
stateDiagram-v2
  [*] --> Pending: PVC created
  Pending --> Bound: matching PV found or provisioned
  Bound --> Lost: the bound PV disappeared
  Bound --> [*]: PVC deleted
```

| Phase | Meaning | First check |
|---|---|---|
| `Pending` | no PV bound yet | `k describe pvc`: class, size, access mode, provisioner, `WaitForFirstConsumer` |
| `Bound` | linked to one PV | nothing to do |
| `Lost` | the PV it pointed to is gone; data may be lost | the PV and the backend |

**Protection.** A PVC that a pod still uses is not removed when you delete it: it shows `Terminating` until the last pod using it is gone (finalizer `kubernetes.io/pvc-protection`). A bound PV is protected the same way. This prevents yanking storage from under a running database.

```bash
k get pv,pvc                  # PV CLAIM column shows <namespace>/<pvc>
k describe pvc <name>         # Events explain a Pending claim
```

> 💡 A `Pending` PVC is almost always one of four things: different `storageClassName`, too large a request, an access mode no PV offers, or the PV was never applied.

### 11.5 Configuring Pod Storage with PVs and PVCs

**What happens.** The pod lists a volume of type `persistentVolumeClaim` and mounts it. Internally the volume has a pod-local name; only `claimName` refers to the real PVC. When the pod is scheduled, the kubelet on that node looks up the claim, finds the bound PV, attaches and mounts the backend, and bind-mounts it into the container.

```mermaid
sequenceDiagram
  participant U as kubectl
  participant API as API server
  participant S as Scheduler
  participant K as kubelet on node
  participant St as Storage backend
  U->>API: create Pod with claimName lab-pvc
  API->>S: unscheduled pod
  S->>API: bind pod to node w1
  API->>K: pod assigned to w1
  K->>API: read PVC lab-pvc and its PV
  K->>St: attach and mount the PV source
  K->>K: bind-mount into container at mountPath
  Note over K: container starts and sees the data
```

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

What this proves: the chain Pod → PVC → PV → node directory is real, and the data is on one node only. With network or CSI storage you usually cannot browse the files like this; that depends on the backend (object stores such as Ceph do not keep plain files you can `ls`).

| Name in the YAML | Refers to |
|---|---|
| `volumes[].name` | a pod-local label |
| `volumeMounts[].name` | that pod-local label |
| `persistentVolumeClaim.claimName` | the PVC object, in the pod's namespace |
| PVC `spec.volumeName` (set by the binder) | the PV object |

> 💡 A pod that references a PVC that is still `Pending` stays `Pending` itself, and `describe pod` mentions the unbound claim. Fix the PVC, not the pod.

### 11.6 Using Volume Reclaim Policies

**What it is.** The reclaim policy on a PV decides what happens once its PVC is deleted.

**Why it exists.** Deleting a claim can mean "the application is gone, free the space" or "oops". The policy lets the admin decide per PV whether data is kept for manual review or destroyed for security and cost.

| Policy | Result | Default for |
|---|---|---|
| `Retain` | PV goes to `Released`, data kept; an admin cleans up before reuse | manually created PVs |
| `Delete` | PV and backing storage removed (needs a provisioner or plugin that can delete) | most dynamically provisioned PVs |
| `Recycle` | deprecated; it wiped and reused the volume, so a new claim could see old data | do not use |

```mermaid
flowchart LR
  A["PVC deleted"] --> B{"PV reclaim policy"}
  B -->|Retain| C["PV Released<br/>data kept, claimRef kept"]
  C --> D["Admin: back up or wipe,<br/>then clear claimRef"]
  D --> E["PV Available again"]
  B -->|Delete| F["PV object and backend volume deleted"]
```

A `Released` PV still holds a `claimRef` to the old claim, so new claims will not bind to it. That is deliberate: the old data is still there, and Kubernetes does not want to hand it to someone else without an admin deciding. To reuse it:

```bash
k patch pv <pv> -p '{"spec":{"claimRef":null}}'    # Released -> Available
k patch pv <pv> -p '{"spec":{"persistentVolumeReclaimPolicy":"Retain"}}'   # change policy on an existing PV
```

| Want | Choose |
|---|---|
| Never lose data by accident | `Retain` |
| Data must not linger (security, cost) | `Delete` |
| Protect a dynamically created PV that defaults to `Delete` | patch that PV to `Retain` before deleting the claim |

> 💡 The policy is a property of the PV, not the PVC. For dynamic PVs it is copied from the StorageClass `reclaimPolicy` at creation time; changing the class later does not change existing PVs.

### 11.7 Using ConfigMaps and Secrets as Volumes

**What they are.** ConfigMaps hold site-specific configuration in the cluster instead of on a server's disk. Think of a ConfigMap as a configuration file that lives in etcd instead of in `/etc`. A Secret works the same way, but its values are base64-encoded (encoded, **not** encrypted) and handled a bit more carefully by the kubelet.

**Why they exist.** An image should be the same in test and production; what differs is configuration. Putting that configuration in an API object decouples it from both the image and the node, and lets you change it without rebuilding anything.

They feed a pod in three ways:

| Content | Consumed as |
|---|---|
| a config file | a volume: each key becomes a file in the mount path |
| variables | `env` / `envFrom`, or `k set env deploy/<d> --from=configmap/<cm>` |
| startup parameters | env vars referenced in `command`/`args` |

**How the volume form works.** The kubelet reads the ConfigMap from the API and writes each key as a file under the mount path; the key is the file name, the value is the content. The deployment only *references* the ConfigMap by name, its content is never copied into the pod spec. The kubelet keeps watching and rewrites the files when the ConfigMap changes (an atomic symlink swap, so readers never see half a file).

```mermaid
flowchart LR
  F["index.html on your laptop"] -->|"k create cm --from-file"| CM[("ConfigMap web-index<br/>in etcd")]
  CM -->|"kubelet projects keys as files"| Vol["volume cmvol"]
  Vol -->|"mountPath /usr/share/nginx/html"| C["nginx container"]
  CM -->|"env / envFrom, read once at start"| C
```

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

**Files vs environment variables.**

| | Mounted as a volume | Env vars (`env`, `envFrom`) |
|---|---|---|
| Good for | whole config files, certificates | single values, flags |
| Picks up changes | yes, after the kubelet sync (not with `subPath`) | no, only on container restart |
| Visible in | the container filesystem | `env` output, process environment, crash dumps |
| Hides existing files at the mount path | yes (use `subPath` or `items` to avoid) | no |

```mermaid
sequenceDiagram
  participant A as Admin
  participant API as API server
  participant K as kubelet
  participant C as Container
  A->>API: k edit cm web-index
  K->>API: watch notices the change
  K->>C: rewrites mounted files after a short delay
  Note over C: env vars keep the old value
  A->>API: k rollout restart deploy webserver
  Note over C: new pods read new env values
```

**Secrets: what "secret" really means.**

| Fact | Consequence |
|---|---|
| Values in `data` are base64, which anyone can decode | base64 is a transport format, not protection |
| Secrets are stored in etcd unencrypted unless encryption at rest is configured | protect etcd and its backups, or enable an `EncryptionConfiguration` |
| Secret volumes are written to a tmpfs (RAM) on the node | they are not left on the node's disk |
| The kubelet only sends a Secret to nodes running pods that use it | limits exposure |
| RBAC `get` on Secrets in a namespace reveals all of them | grant it sparingly |

`stringData` lets you write plain text in YAML; the API server encodes it into `data`. Both ConfigMaps and Secrets can be marked `immutable: true`, which blocks accidental edits and reduces watch load on the API server. Each object is limited to 1 MiB.

> 💡 Fast path on the exam: `k create cm`/`k create secret generic` imperatively, then `k edit deploy` or `--dry-run=client -o yaml` to add the volume. Decode with `base64 -d` to check a value.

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

## 📖 Key terms

| Term | Meaning |
|---|---|
| Volume | a directory the kubelet prepares and mounts into containers of a pod |
| `volumeMounts` | per-container list that mounts a pod volume at a path |
| `emptyDir` | empty scratch volume that lives as long as the pod |
| `hostPath` | volume that bind-mounts a path from the node's filesystem |
| PersistentVolume (PV) | cluster-scoped object describing one piece of real storage |
| PersistentVolumeClaim (PVC) | namespaced request for storage: size, access mode, class |
| Binding | the one-to-one link between a PVC and a PV (`volumeName` / `claimRef`) |
| Static provisioning | an admin creates PVs by hand before claims arrive |
| Dynamic provisioning | a provisioner creates a PV when a claim needs one (lesson 12) |
| `storageClassName` | matching key between PV and PVC, or the class that provisions the PV |
| Access mode | RWO, ROX, RWX, RWOP: how many nodes or pods may mount, and whether they may write |
| Reclaim policy | `Retain` or `Delete`: what happens to a PV after its claim is deleted |
| `Released` | PV phase: claim gone, data and `claimRef` still present |
| `claimRef` | field on a PV naming the claim it belongs to |
| PVC protection | finalizer that keeps an in-use PVC until no pod uses it |
| ConfigMap | API object with non-secret configuration as key/value pairs or files |
| Secret | like a ConfigMap, for sensitive data; base64-encoded, optionally encrypted at rest |
| `subPath` | mount a single key or subdirectory instead of the whole volume (no live updates) |
| `envFrom` | load every key of a ConfigMap or Secret as environment variables |
| Encryption at rest | API server setting that encrypts Secrets before storing them in etcd |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| `Recycle` named as a third reclaim policy | use `Retain` or `Delete` only | `Recycle` is deprecated; dynamic provisioning replaced it |
| Cloud disk types (Azure Disk and similar) listed as PV backends | use the vendor's **CSI** driver (`csi:` in the PV, or a StorageClass) | the in-tree cloud volume plugins were migrated to CSI and their in-tree code removed |
| `kubectl exec -it pod` followed by the command | `k exec -it <pod> -- <cmd>` | current kubectl rejects the form without `--` |
| Access modes listed as RWO, ROX, RWX | also **ReadWriteOncePod** (RWOP) | GA since 1.29; guarantees a single pod, not just a single node |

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

## ✅ Self-check

<details><summary>Q: A pod writes to /data inside its container (no volume). The container crashes and restarts. Is the data still there? What if /data were an emptyDir?</summary>

A: Without a volume the data is gone: the new container gets a fresh writable layer. With an `emptyDir` the data survives, because an `emptyDir` belongs to the pod, not the container. It disappears only when the pod is deleted or moved.
</details>

<details><summary>Q: Why does Kubernetes use two objects (PV and PVC) instead of letting the pod name the storage directly?</summary>

A: To decouple the application from the infrastructure. The developer's PVC only states needs (size, access mode, class); the admin's PV or StorageClass states the real backend. The same application manifests then work in any cluster, and the two roles can be separated with RBAC.
</details>

<details><summary>Q: A PV of 2Gi with class `manual` and RWO exists. A PVC asks for 1Gi, RWX, class `manual`. What happens and why?</summary>

A: The PVC stays `Pending`. Class and size fit, but the PV does not offer ReadWriteMany. All binding conditions must hold.
</details>

<details><summary>Q: That PVC is fixed to RWO and binds. What does `k get pvc` show as capacity, and can another claim use the spare 1Gi?</summary>

A: It shows `2Gi`, the size of the PV. Binding is one to one, so the remaining space is not available to any other claim.
</details>

<details><summary>Q: You delete a PVC whose PV has `Retain`. A new identical PVC is created. Does it bind to the old PV?</summary>

A: No. The PV is `Released` and still carries a `claimRef` to the deleted claim. An admin must decide what to do with the old data and then clear `claimRef` to make it `Available`.
</details>

<details><summary>Q: You run `k delete pvc data` while a pod still mounts it. What happens?</summary>

A: The PVC goes to `Terminating` but is not removed. The `kubernetes.io/pvc-protection` finalizer keeps it until no pod uses it, so a running workload never loses its storage mid-flight.
</details>

<details><summary>Q: You change a value in a ConfigMap that a deployment uses both as a mounted file and through `envFrom`. What does the application see?</summary>

A: The mounted file is updated after a short delay (unless it was mounted with `subPath`). The env var keeps its old value until the container is restarted, for example with `k rollout restart`.
</details>

<details><summary>Q: A colleague says "it is in a Secret, so it is encrypted". Is that right?</summary>

A: Not by default. Secret values are only base64-encoded; anyone with `get` on the Secret can decode them, and etcd stores them in plain form unless encryption at rest is configured. Secrets are handled more carefully (tmpfs on nodes, sent only where needed), but protection comes from RBAC and encryption at rest.
</details>

<details><summary>Q: A pod with a hostPath PV on /storage is deleted and recreated, and now `ls` shows an empty directory. What is the most likely reason?</summary>

A: The new pod was scheduled on a different node. hostPath data lives on the node where it was written. Pin the pod with a `nodeSelector`, or use network storage.
</details>

## 🔗 References

- [Volumes](https://kubernetes.io/docs/concepts/storage/volumes/): every volume type, including `emptyDir`, `hostPath`, `configMap`, `secret` and `csi`
- [Persistent Volumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/): PV and PVC lifecycle, binding, access modes, reclaim policies, protection
- [Configure a Pod to Use a PersistentVolume for Storage](https://kubernetes.io/docs/tutorials/configuration/configure-persistent-volume-storage/): the copy-paste PV, PVC and Pod for the exam
- [Configure a Pod to Use a Volume for Storage](https://kubernetes.io/docs/tasks/configure-pod-container/configure-volume-storage/): short `emptyDir` walkthrough
- [Ephemeral Volumes](https://kubernetes.io/docs/concepts/storage/ephemeral-volumes/): volumes that live and die with the pod
- [ConfigMaps](https://kubernetes.io/docs/concepts/configuration/configmap/): concepts, files vs env vars, update behaviour
- [Configure a Pod to Use a ConfigMap](https://kubernetes.io/docs/tasks/configure-pod-container/configure-pod-configmap/): YAML examples for every way to consume a ConfigMap
- [Secrets](https://kubernetes.io/docs/concepts/configuration/secret/): Secret types, consumption and security properties
- [Encrypting Confidential Data at Rest](https://kubernetes.io/docs/tasks/administer-cluster/encrypt-data/): how to make etcd store Secrets encrypted
- [Projected Volumes](https://kubernetes.io/docs/concepts/storage/projected-volumes/): combine ConfigMaps, Secrets and pod metadata in one mount
