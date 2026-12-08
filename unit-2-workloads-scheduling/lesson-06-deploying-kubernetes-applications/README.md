# Lesson 6 · Deploying Kubernetes Applications

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %) · **Course videos:** 8
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 5](../../unit-1-cluster-setup/lesson-05-managing-security-settings/README.md) · [Next: Lesson 7](../lesson-07-using-templating-tools/README.md)

Every workload task on the exam starts here: pick the right controller, generate its YAML fast, and change only what the task asks for. The course assumes CKAD-level knowledge, so this lesson is a fast refresher plus the pieces CKA tasks like to test (DaemonSets, init containers, sidecars, autoscaling). These notes go one level deeper than the commands: they explain *why* each controller behaves the way it does, so you can predict what happens when you change something.

## 🧭 Context: where this lesson fits

- **Problem it solves:** a pod on its own is mortal. Nothing restarts it on another node, nothing scales it, nothing updates it safely. Workload controllers add those guarantees, each tuned for a different kind of application.
- **Builds on:** the control plane from [Lesson 1](../../unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md) (kube-controller-manager runs every controller described here) and static pods from [Lesson 3](../../unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/README.md) (the one kind of pod the kubelet keeps alive without a controller).
- **Leads to:** [Lesson 7](../lesson-07-using-templating-tools/README.md) packages these resources with Helm and Kustomize, [Lesson 8](../lesson-08-managing-scheduling/README.md) controls *where* their pods land, [Lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md) puts Services in front of them, and [Lesson 12](../../unit-4-storage/lesson-12-auto-provisioning-storage/README.md) provides the dynamic storage StatefulSets need.
- **On the exam (Workloads & Scheduling):** "create a DaemonSet that runs on every node, including the control plane", "update the image and roll back", "scale to N", "add an init container that waits for X", "add a sidecar that streams the log file", "create an HPA with min/max and a CPU target".

```mermaid
flowchart TB
  Q{"What does the app need?"}
  Q -->|"N identical, interchangeable copies"| D["Deployment<br/>(ReplicaSet underneath)"]
  Q -->|"one copy on every node"| DS[DaemonSet]
  Q -->|"stable name, own disk, ordered start"| SS["StatefulSet<br/>+ headless Service"]
  Q -->|"quick test or debugging only"| P[bare Pod]
  D --> HPA["HPA can scale it"]
  SS --> HPA
  D --> IC["pod template:<br/>init containers + sidecars"]
  DS --> IC
  SS --> IC
```

## 🎯 Learning objectives

- Choose between a Deployment, DaemonSet, StatefulSet and a bare Pod for a given requirement.
- Create, scale, update and roll back a Deployment with imperative commands.
- Turn a generated Deployment manifest into a DaemonSet.
- Add init containers and a native sidecar container to a pod spec.
- Configure a HorizontalPodAutoscaler and tune its scale-down behaviour.

## 📚 Notes

### 6.1 Using Deployments

**First, the idea behind every controller: reconciliation.** All workload resources in this lesson are handled the same way, so it pays to understand the pattern once.

- **What it is:** a controller is a loop inside kube-controller-manager that watches one resource type. Your YAML is the **desired state** (`spec`). The cluster reports the **actual state** (`status`). The controller keeps acting until the two match.
- **Why it exists:** nodes fail, pods crash, people edit things. Instead of running a script once, Kubernetes keeps comparing and correcting forever. That is what "self-healing" means.
- **How it works:** controllers never talk to nodes directly. They read and write objects through the API server. The Deployment controller creates ReplicaSet objects, the ReplicaSet controller creates Pod objects, the scheduler assigns those pods to nodes, and the kubelet on each node runs the containers.

```mermaid
flowchart LR
  W["watch objects<br/>via API server"] --> C{"desired = actual?"}
  C -->|yes| W
  C -->|no| A["act: create, delete<br/>or update objects"]
  A --> W
```

> 💡 Because everything is a loop, deleting a pod owned by a controller is not a fix: the controller notices the gap and creates a new one. To really remove pods, change or delete the owner.

**What a Deployment is.** A Deployment is the default way to run a stateless app. It owns a **ReplicaSet**, which keeps the requested number of pods alive. Changing the pod template (image, env, resources) creates a **new** ReplicaSet and moves pods over one batch at a time: a rolling update with no downtime. The old ReplicaSet is kept at 0 replicas so you can roll back.

**Why two layers?** A ReplicaSet does exactly one thing: keep N pods matching a label selector running. It knows nothing about versions. The Deployment adds versioning on top: it creates one ReplicaSet per version of the pod template and shifts replicas between them. You almost never create a ReplicaSet yourself.

**Ownership chain.** Every child object carries an `ownerReferences` entry pointing at its parent. This is how `k delete deployment` cascades down, and how the garbage collector cleans up orphans. The ReplicaSet name is the Deployment name plus a hash of the pod template (`pod-template-hash` label), so each template version gets its own ReplicaSet.

```mermaid
flowchart TB
  D["Deployment web<br/>spec.replicas: 3<br/>spec.template"] -->|owns| RS2["ReplicaSet web-7d9c<br/>(current template) replicas 3"]
  D -->|owns| RS1["ReplicaSet web-5f8b<br/>(old template) replicas 0"]
  RS2 -->|owns| P1[pod web-7d9c-a]
  RS2 -->|owns| P2[pod web-7d9c-b]
  RS2 -->|owns| P3[pod web-7d9c-c]
```

```bash
k create deployment web --image=nginx:1.26 --replicas=3 $do > web.yaml   # or drop $do to create directly
k get all --selector app=web          # create deployment sets app=<name> on everything
k scale deployment web --replicas=4
k set image deployment/web nginx=nginx:1.27     # container name = image name when generated
k rollout status deployment/web
k rollout history deployment/web
k rollout undo deployment/web [--to-revision=N]
```

(`k` and `$do` are defined in the [cheat sheet](../../docs/exam-cheatsheet.md).)

What this proves: `k get all --selector app=web` shows one Deployment, one ReplicaSet and three pods, all sharing the `app=web` label. After `k set image` you see a second ReplicaSet appear.

| Strategy field | Meaning |
|---|---|
| `RollingUpdate` (default) | replace pods gradually, tuned by `maxSurge` / `maxUnavailable` (both default 25 %) |
| `Recreate` | kill all old pods, then start new ones (short outage) |

**How a rolling update works.** Only a change to `spec.template` triggers a rollout. Scaling does not, because the template hash stays the same. During a rollout the Deployment controller scales the new ReplicaSet up and the old one down in steps, staying inside two limits:

| Knob | Meaning | Rounding | Example: 4 replicas, defaults |
|---|---|---|---|
| `maxSurge` | how many pods **above** `replicas` may exist during the update | rounds **up** | 25 % of 4 = 1, so at most 5 pods |
| `maxUnavailable` | how many pods **below** `replicas` may be not-ready | rounds **down** | 25 % of 4 = 1, so at least 3 ready |

With 3 replicas the defaults give `maxSurge` 1 (0.75 rounded up) and `maxUnavailable` 0 (0.75 rounded down): Kubernetes always starts a new pod and waits for it to be **Ready** before removing an old one. Readiness probes matter here: a pod that reports Ready too early makes a broken version look healthy.

```mermaid
sequenceDiagram
  participant DC as Deployment controller
  participant N as new ReplicaSet
  participant O as old ReplicaSet
  DC->>N: scale 0 to 1 (surge)
  N-->>DC: new pod Ready
  DC->>O: scale 3 to 2
  DC->>N: scale 1 to 2
  N-->>DC: new pod Ready
  DC->>O: scale 2 to 1
  DC->>N: scale 2 to 3
  N-->>DC: new pod Ready
  DC->>O: scale 1 to 0 (kept for rollback)
```

**Revision history and rollback.**

- Every template change gets a revision number (annotation `deployment.kubernetes.io/revision` on the ReplicaSet). `k rollout history` lists them.
- `spec.revisionHistoryLimit` (default 10) is how many old ReplicaSets are kept. Older ones are garbage-collected, and you cannot roll back to them.
- `k rollout undo` scales an old ReplicaSet back up and the current one down, using the same rolling rules. The restored template becomes the **newest** revision number, so history numbers move.
- Fill the `CHANGE-CAUSE` column with an annotation: `k annotate deployment/web kubernetes.io/change-cause="nginx 1.27"`.
- `k rollout pause` / `resume` lets you make several template edits that roll out as one. `k rollout restart` triggers a new rollout with no spec change (useful after a ConfigMap change).
- If new pods never become Ready, the rollout stalls. After `progressDeadlineSeconds` (default 600) the Deployment reports `Progressing=False`. It does **not** roll back on its own: you run `k rollout undo`.

```mermaid
stateDiagram-v2
  [*] --> Rev1: k create deployment
  Rev1 --> Rev2: k set image (template change)
  Rev2 --> Rev2: k scale (no new revision)
  Rev2 --> Rev3: k rollout undo (Rev1 template comes back as Rev3)
```

> 💡 The selector (`spec.selector.matchLabels`) is immutable and must match the template labels. If an exam task asks you to "change the label" of a Deployment, check whether it means the selector: that requires deleting and recreating.

Other generators worth knowing for the same domain:

```bash
k create job once --image=busybox -- echo hi
k create cronjob tick --image=busybox --schedule="*/5 * * * *" -- date
```

Jobs follow the same controller pattern, but the desired state is "N successful completions" instead of "N running pods". A CronJob is a controller that creates a Job on a schedule.

### 6.2 Running Agents with DaemonSets

**What it is.** A DaemonSet runs **one pod per eligible node**. New nodes get a pod automatically. Typical users are node agents: `kube-proxy`, CNI pods, log shippers, monitoring exporters.

**Why it exists.** Some software is tied to the node, not to the app: it reads the node's log files, programs the node's network, or reports the node's metrics. You do not want "3 replicas somewhere", you want "exactly one on each node, always". A replica count cannot express that, because the right number changes every time a node joins or leaves.

**How it works.** The DaemonSet controller compares the list of nodes with the list of its pods. For each eligible node without a pod it creates one, pinned to that node with a node affinity term, and the default scheduler binds it. When a node is removed, its pod is garbage-collected. "Eligible" means the node matches the template's `nodeSelector` / affinity and every taint on it is tolerated.

```mermaid
flowchart LR
  DSC["DaemonSet controller"] -->|"one pod per node"| W1["worker1: agent pod"]
  DSC --> W2["worker2: agent pod"]
  DSC -.->|"new node joins: pod added"| W3["worker3: agent pod"]
  DSC -.->|"skipped: control-plane taint<br/>not tolerated"| CP[control plane]
```

There is no `kubectl create daemonset`. The exam trick:

1. `k create deployment ds-name --image=nginx $do > ds.yaml`
2. Change `kind: Deployment` to `kind: DaemonSet`.
3. Delete `replicas`, the Deployment `strategy` block and `status`.
4. `k apply -f ds.yaml` and check with `k get pods -o wide`.

What this proves: `k get pods -o wide` shows one pod per worker, each on a different node. The NODE column is the only proof that matters.

Control plane nodes carry the `node-role.kubernetes.io/control-plane:NoSchedule` taint, so a DaemonSet skips them unless the pod template has a matching toleration (taints are covered in [lesson 8](../lesson-08-managing-scheduling/README.md)).

```yaml
tolerations:
- key: node-role.kubernetes.io/control-plane
  operator: Exists
  effect: NoSchedule
```

> A DaemonSet does have its own update setting, `spec.updateStrategy` (`RollingUpdate` or `OnDelete`). It is the Deployment-style `strategy` field that is invalid.

With `RollingUpdate` (the default) the controller replaces pods node by node, by default one node at a time (`maxUnavailable: 1`). With `OnDelete` a new template is used only when you delete a pod yourself. The DaemonSet controller also adds some tolerations automatically (for example for `not-ready` and `unreachable` nodes) so agents keep running on sick nodes, but it does **not** add the control-plane toleration: that is your job.

### 6.3 Using StatefulSets

**Stateless vs stateful.** Stateless apps (web front ends) treat every request alike, so any replica can answer and traffic can go to a different pod each time. Stateful apps (databases, queues) keep data and identity, so it matters **which** replica you talk to. A database replica is not interchangeable with its neighbour: it owns specific data and may play a specific role (primary or replica).

A Deployment cannot give that: its pods get random names, are created and deleted in any order, and share whatever volume the template names. A StatefulSet gives each pod:

| Guarantee | What you see |
|---|---|
| Stable, predictable name | `db-0`, `db-1`, `db-2` (keeps the name after rescheduling) |
| Stable DNS | `db-0.<headless-svc>.<ns>.svc.cluster.local` |
| Own storage | one PVC per pod from `volumeClaimTemplates`, re-attached to the same ordinal |
| Order | created 0 → N, scaled down and deleted N → 0, one at a time |

Use a StatefulSet when the app needs one or more of: stable unique network identity, stable persistent storage, ordered and graceful deployment and scaling, ordered automated rolling updates. If you need none of these, use a Deployment: it is simpler.

**How identity is built.** The ordinal (`-0`, `-1`) is the anchor. The PVC is named `<template>-<statefulset>-<ordinal>` (for example `www-web-0`), so when pod `web-0` is recreated on another node, the controller gives it the same claim and the same data. The headless Service (`clusterIP: None`) gives no virtual IP; instead DNS returns a record per pod, so clients can address `web-0` directly.

```mermaid
flowchart TB
  HS["headless Service nginx<br/>clusterIP: None"] -.->|"DNS: web-0.nginx"| P0
  HS -.->|"DNS: web-1.nginx"| P1
  SS["StatefulSet web<br/>serviceName: nginx"] --> P0["pod web-0"]
  SS --> P1["pod web-1"]
  P0 --> C0["PVC www-web-0"] --> V0[(PV)]
  P1 --> C1["PVC www-web-1"] --> V1[(PV)]
  SC["StorageClass<br/>dynamic provisioner"] -.->|creates| V0
  SC -.->|creates| V1
```

**Ordering.** With the default `podManagementPolicy: OrderedReady`, pod N+1 is not created until pod N is Running and Ready, and scale-down removes the highest ordinal first. `Parallel` drops the ordering for apps that do not need it. Rolling updates also go from the highest ordinal down, one pod at a time; `updateStrategy.rollingUpdate.partition` lets you update only ordinals at or above a number (a canary).

| | Deployment | StatefulSet | DaemonSet |
|---|---|---|---|
| Pod names | random suffix | ordinal `-0`, `-1` | random suffix, one per node |
| How many pods | `replicas` | `replicas` | one per eligible node |
| Start / stop order | any, in parallel | ordered by default | per node |
| Storage | shared volume from the template | one PVC per pod (`volumeClaimTemplates`) | usually hostPath or none |
| Network identity | via a normal Service | stable per-pod DNS via headless Service | usually node-level |
| Typical use | web apps, APIs | databases, queues, clustered apps | node agents |

Things to remember:

- A **headless Service** (`clusterIP: None`) is required and is named in `spec.serviceName`.
- `volumeClaimTemplates` need a StorageClass with a dynamic provisioner. Without one the pods stay `Pending` with "unbound immediate PersistentVolumeClaims". Provisioning is covered in [unit 4](../../unit-4-storage/README.md). Pre-creating volumes by hand is awkward because a new PV is needed every time you scale up.
- Deleting a StatefulSet does **not** delete its PVCs, and it does not promise an ordered shutdown. Scale to 0 first, then delete.
- The docs example is a good starting point, but check the image and the `storageClassName` against your cluster (`k get storageclass`) before applying it.
- Debug loop when it does not start: `k get all` → `k describe pod web-0` (image pull error? unbound PVC?) → `k delete -f sts.yaml`, fix, apply again → `k get pvc,pv` to see one bound claim per pod.

> 💡 It is fine to run a database from a Deployment in a lab (the course does it for demos). In production, and whenever a task mentions stable names or per-replica storage, use a StatefulSet.

### 6.4 The Case for Running Individual Pods

A bare pod has no controller behind it:

- if it dies or its node fails, nothing recreates it;
- there is only one instance, so no load balancing;
- no rolling update, so no zero-downtime change.

Use bare pods for testing, troubleshooting and one-off checks (`k run tmp --rm -it --image=busybox -- sh`). Use a controller for anything that has to stay up. Static pods (lesson 3) are the special case that the kubelet itself keeps alive.

| | Bare pod | Pod from a controller |
|---|---|---|
| Container crashes | kubelet restarts it on the same node (per `restartPolicy`) | same |
| Pod deleted or node lost | gone for good | controller creates a replacement elsewhere |
| Scaling | impossible | change `replicas` or use an HPA |
| Update | delete and recreate (downtime) | rolling update |
| Good for | `k run` debug shells, one-shot tests, quick exam checks | everything that must stay available |

> 💡 Note the difference between a *container* restart (the kubelet does that, even for bare pods) and a *pod* replacement (only a controller does that). Many pod spec fields are immutable, which is another reason pods are usually managed through templates.

### 6.5 Managing Pod Initialization

**What it is.** Init containers run **before** the app containers, **one at a time, in order**, and each must exit successfully. If one fails, the kubelet retries it (subject to the pod's `restartPolicy`). Use them for setup work: wait for a dependency, fetch config, prepare a shared volume, fix permissions.

**Why not just put it in the app's entrypoint?** Separation. The setup tool can use a different image (with `git`, `nslookup` or a DB client) that you do not want in the app image, it can run with different permissions, and the app container is guaranteed not to start until the setup is done. Many operators and Helm charts use init containers for this reason.

**Pod startup sequence.** All init containers share the pod's network and volumes, so whatever they write into a shared volume is there when the app starts.

```mermaid
flowchart LR
  S["pod scheduled<br/>to node"] --> V["volumes set up,<br/>images pulled"]
  V --> I1["init 1<br/>runs to completion"]
  I1 -->|"exit 0"| I2["init 2<br/>runs to completion"]
  I2 -->|"exit 0"| A["app containers<br/>start together"]
  A --> R["probes pass:<br/>pod Ready"]
  I1 -->|"non-zero exit"| X["retry with back-off<br/>Init:CrashLoopBackOff"]
```

```yaml
spec:
  initContainers:
  - name: wait
    image: busybox:1.36
    command: ["sh", "-c", "sleep 10"]
  containers:
  - name: app
    image: nginx
```

`k get pods` shows the progress as `Init:0/2`, `Init:1/2`, `PodInitializing`, then `Running`. There is no imperative flag for init containers: generate a pod with `k run ... $do` and add the block, or copy the docs example. Keep the command simple; the exam rewards working YAML, not pretty YAML.

| Status | Meaning |
|---|---|
| `Init:1/2` | one of two init containers finished |
| `Init:Error` | an init container exited non-zero |
| `Init:CrashLoopBackOff` | it keeps failing; read `k logs POD -c INIT-NAME` |
| `PodInitializing` | init done, app containers starting |

A realistic use: wait until a Service name resolves before the app starts, for example `until nslookup mydb; do sleep 2; done`. For the scheduler, a pod's effective request is the larger of "the biggest init container" and "the sum of app containers", because init containers do not run at the same time as the app.

### 6.6 Scaling Applications

Manual scaling works on Deployments, ReplicaSets and StatefulSets:

```bash
k scale deployment web --replicas=3
k scale statefulset db --replicas=0
```

`k scale` simply writes `spec.replicas` through the `scale` subresource; the controllers do the rest. DaemonSets cannot be scaled: their size is the number of eligible nodes.

`k autoscale` creates a HorizontalPodAutoscaler (HPA) for an existing workload. The HPA then owns the replica count: it writes `spec.replicas` on the Deployment, so a manual `k scale` is overridden on the next HPA cycle.

```bash
k autoscale deployment web --min=2 --max=6 --cpu-percent=60
k get hpa
```

If no CPU target is given, the HPA controller falls back to 80 % average CPU utilisation. Proof that the HPA drives the Deployment: `k get deploy web -o yaml | grep replicas` shows the value the HPA set (at least `--min`).

| | Manual (`k scale`) | HPA |
|---|---|---|
| Who sets `replicas` | you | the HPA controller, every cycle |
| Reacts to load | no | yes, based on metrics |
| Needs metrics-server | no | yes (for CPU / memory) |
| Survives a later `k scale` | n/a | HPA overrides it, but stays within min and max |

> 💡 If you manage a Deployment with an HPA, leave `replicas` out of the YAML you keep re-applying. Otherwise every `k apply` resets the count until the HPA corrects it again.

### 6.7 Configuring Autoscaling

The HPA is its own API resource (`autoscaling/v2`). It reads usage from the **metrics API**, so **metrics-server must be installed** (repo script: [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh)). On a kubeadm lab cluster metrics-server needs `--kubelet-insecure-tls` because kubelet serving certs are self-signed; that is a lab-only shortcut. Check it works with `k top nodes` and `k top pods -A`.

**How metrics reach the HPA.** The kubelet on each node measures container CPU and memory. metrics-server scrapes every kubelet periodically, keeps only the latest values in memory (no history), and serves them as the `metrics.k8s.io` API through the API server's aggregation layer. Both `k top` and the HPA controller read that API. No metrics-server, no `k top`, no CPU-based autoscaling.

Installing it by hand (what the repo script automates):

```bash
k apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
k get all -n kube-system | grep metrics      # 0/1 READY on kubeadm: kubelet cert not trusted
k -n kube-system edit deployment metrics-server
#   under spec.template.spec.containers[0].args add:  - --kubelet-insecure-tls
k -n kube-system get pods -w                 # new pod becomes 1/1 after a minute
```

```mermaid
flowchart LR
  K[kubelets] --> M[metrics-server]
  M --> H[HPA controller]
  H -->|sets spec.replicas| D[Deployment]
  D --> R[ReplicaSet] --> P[Pods]
```

**The HPA control loop.** The HPA controller runs inside kube-controller-manager and checks every HPA on a short cycle (15 seconds by default). Each cycle:

1. Read the current metric for every pod of the target (for CPU: usage as a percentage of the pod's request).
2. Compute `desired = ceil(currentReplicas × currentValue / targetValue)`. Example: 2 pods at 120 % with a target of 60 % gives `ceil(2 × 120 / 60) = 4`.
3. Ignore small differences (a tolerance of about 10 %) to avoid constant tiny changes.
4. Clamp the result between `minReplicas` and `maxReplicas`, apply the `behavior` rules (stabilisation window, rate limits), then write `spec.replicas` on the target's scale subresource.

```mermaid
sequenceDiagram
  participant H as HPA controller
  participant MA as metrics API (metrics-server)
  participant D as Deployment
  loop every sync period
    H->>MA: get CPU usage of target pods
    MA-->>H: average 120 percent of request
    H->>H: desired = ceil(2 x 120 / 60) = 4, clamp to min and max
    H->>D: set spec.replicas = 4
  end
```

Rules:

- Utilisation targets are a **percentage of the pod's `requests`**. A pod with no CPU request gives `TARGETS <unknown>`.
- Scale-up is fast. Scale-down waits for a **stabilisation window of 5 minutes** by default, so replicas do not flap.

Tune scale-down in two places. The more specific one wins:

| Scope | Where | Setting |
|---|---|---|
| One HPA | HPA `spec.behavior` | `scaleDown.stabilizationWindowSeconds: 30` |
| Cluster default | kube-controller-manager static pod (`/etc/kubernetes/manifests/kube-controller-manager.yaml`) | `--horizontal-pod-autoscaler-downscale-stabilization=45s` |

```yaml
spec:
  behavior:
    scaleDown:
      stabilizationWindowSeconds: 30
```

The stabilisation window works by remembering the recommendations of the last N seconds and, for scale-down, using the **highest** of them. A short spike of low load therefore cannot shrink the app. The full HPA manifest with a `metrics` block is in [`manifests/06-hpa.yaml`](manifests/06-hpa.yaml).

> 💡 The HPA scales *horizontally* (more pods). Giving each pod more CPU or memory is *vertical* scaling, which the core project does not automate (the Vertical Pod Autoscaler is a separate add-on). Adding nodes is the Cluster Autoscaler, also an add-on.

### 6.8 Using Sidecar Containers for Application Logging

Most pods run one container, because a pod should do one job. A second container is justified when it helps the main one with a well-known pattern:

| Pattern | Job |
|---|---|
| **Sidecar** | adds a feature (log shipping, serving files, syncing config) |
| **Ambassador** | proxies the app's outbound connections |
| **Adapter** | reshapes the app's output into a standard format |

```mermaid
flowchart LR
  subgraph SC["Sidecar"]
    A1[app] -->|"writes files"| S1["helper: ships or serves them"]
  end
  subgraph AM["Ambassador"]
    A2[app] -->|"localhost"| S2["proxy"] -->|"real connection"| EXT[(external service)]
  end
  subgraph AD["Adapter"]
    A3[app] -->|"own format"| S3["adapter"] -->|"standard format"| MON[monitoring]
  end
```

**Why it works.** Containers in a pod share the network namespace (they reach each other on `localhost`) and can share **volumes**. The usual wiring is an `emptyDir` volume: the app writes into it, the helper reads from it. An `emptyDir` lives as long as the pod, which is exactly what log or cache handoff needs. A pod volume can also point at a PVC when the data must outlive the pod.

```yaml
spec:
  volumes:
  - name: shared
    emptyDir: {}
  containers:
  - name: app
    image: busybox
    command: ["sh", "-c", "while true; do date >> /data/index.html; sleep 5; done"]
    volumeMounts:
    - {name: shared, mountPath: /data}
  - name: web
    image: nginx
    volumeMounts:
    - {name: shared, mountPath: /usr/share/nginx/html}
```

Check it: `k exec <pod> -c web -- cat /usr/share/nginx/html/index.html` (`/usr/share/nginx/html` is the document root of the official `nginx` image). Always use `-c` with multi-container pods, and name containers so you can find them.

Optionally make the served file reachable from outside the cluster: `k expose pod <pod> --port=80 --type=NodePort`, then `k get svc` for the node port and `curl http://<node-ip>:<nodePort>/index.html`. (Services get full coverage in [Lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md).)

**Native sidecars.** The word "sidecar" now also means an **init container with `restartPolicy: Always`**. Kubernetes starts it before the app containers, keeps it running alongside them, restarts it if it dies, and stops it after the app. That ordering is what plain two-container pods could not guarantee. See [`manifests/05-sidecar-native.yaml`](manifests/05-sidecar-native.yaml).

```yaml
initContainers:
- name: log-shipper
  image: busybox:1.36
  restartPolicy: Always
  command: ["sh", "-c", "tail -F /var/log/app/app.log"]
```

**Native sidecar lifecycle.** A normal init container must exit before the next one starts. A native sidecar only has to *start* (or pass its startup probe); then the kubelet moves on to the next init container while the sidecar keeps running. At shutdown the order reverses: app containers stop first, then sidecars in reverse order, so a log shipper can flush the app's last lines. In a Job, a native sidecar does not keep the pod alive after the main container finishes.

```mermaid
sequenceDiagram
  participant K as kubelet
  participant SC as native sidecar
  participant APP as app container
  K->>SC: start
  SC-->>K: started (startup probe ok)
  K->>APP: start
  Note over SC,APP: both run, sidecar restarted if it dies
  K->>APP: stop (SIGTERM)
  APP-->>K: exited
  K->>SC: stop after the app
```

| | Classic sidecar (second entry in `containers`) | Native sidecar (`initContainers` + `restartPolicy: Always`) |
|---|---|---|
| Starts before the app | not guaranteed | yes |
| Stops after the app | not guaranteed | yes |
| Blocks Job completion | yes, keeps the pod running | no |
| Restarted on failure | per pod `restartPolicy` | always |

Tip: to get the `command` / `args` structure right, let kubectl write it: `k run t --image=busybox $do -- sh -c "echo hi > /data/f"`.

> 💡 When someone says "sidecar" you now have to ask which kind they mean. On the exam, read the task: if it says "init container that keeps running" or "native sidecar", use `initContainers` with `restartPolicy: Always`. If it just says "add a container that ...", a second entry in `containers` is fine.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k create deployment NAME --image=IMG --replicas=N` | create a Deployment (labels everything `app=NAME`) |
| `k create deployment NAME --image=IMG $do > f.yaml` | write Deployment YAML to edit (start of a DaemonSet) |
| `k get all --selector app=NAME` | everything a Deployment created |
| `k scale deployment NAME --replicas=N` | manual scaling (also `statefulset`, `replicaset`) |
| `k set image deployment/NAME CONTAINER=IMG:TAG` | rolling update to a new image |
| `k rollout status / history / undo deployment/NAME` | watch, list and revert rollouts |
| `k rollout pause / resume / restart deployment/NAME` | batch template edits, or force a fresh rollout |
| `k annotate deployment/NAME kubernetes.io/change-cause="TEXT"` | fill the CHANGE-CAUSE column of `rollout history` |
| `k apply -f f.yaml` / `k delete -f f.yaml` | create / remove what a file defines |
| `k get ds` | list DaemonSets |
| `k get pods -o wide` | show which node runs each pod |
| `k get storageclass` | which StorageClasses exist (needed for `volumeClaimTemplates`) |
| `k describe pod web-0` | events: image pull errors, unbound PVCs |
| `k get pvc,pv` | claims and volumes created for a StatefulSet |
| `k get pods` (watch `Init:0/2`) | follow init container progress |
| `k logs POD -c INIT-NAME` | logs of a failing init container |
| `k autoscale deployment NAME --min=A --max=B --cpu-percent=P` | create an HPA (`-h` for examples) |
| `k get hpa` | targets, min/max, current replicas |
| `k edit hpa NAME` | add `spec.behavior.scaleDown.stabilizationWindowSeconds` |
| `k get deploy NAME -o yaml \| less` | see the replica count the HPA wrote |
| `k apply -f .../metrics-server/.../components.yaml` | install metrics-server |
| `k -n kube-system edit deploy metrics-server` | add `--kubelet-insecure-tls` (lab only) |
| `k top nodes` / `k top pods -A` | live CPU and memory usage |
| `sudo vim /etc/kubernetes/manifests/kube-controller-manager.yaml` | add `--horizontal-pod-autoscaler-downscale-stabilization=45s` (kubelet restarts the static pod) |
| `k run t --image=busybox $do -- sh -c "CMD"` | let kubectl write the `command`/`args` structure |
| `k exec -it POD -c CONTAINER -- cat FILE` | read a file in one container of a multi-container pod |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Controller | control loop that drives actual state toward the desired state in `spec` |
| Desired / actual state | what `spec` asks for vs what `status` reports |
| ReplicaSet | keeps N pods matching a selector running; created and versioned by a Deployment |
| ownerReferences | metadata linking a child (Pod, ReplicaSet) to its owner; drives cascading delete |
| pod-template-hash | label that ties pods to the ReplicaSet of one template version |
| Rolling update | gradual replacement of old pods by new ones within `maxSurge` / `maxUnavailable` |
| maxSurge | pods allowed above `replicas` during a rollout (rounds up) |
| maxUnavailable | pods allowed below `replicas` during a rollout (rounds down) |
| Revision | numbered version of a Deployment's pod template; kept up to `revisionHistoryLimit` |
| Rollback | `k rollout undo`: scale a previous ReplicaSet back up |
| DaemonSet | one pod per eligible node, follows nodes as they join and leave |
| StatefulSet | pods with stable ordinal names, per-pod PVCs and ordered operations |
| Headless Service | Service with `clusterIP: None`; DNS returns per-pod records |
| volumeClaimTemplates | StatefulSet field that creates one PVC per pod ordinal |
| Bare pod | pod with no controller; not replaced if deleted or if its node fails |
| Init container | runs to completion before app containers start, in order |
| Native sidecar | init container with `restartPolicy: Always`: starts first, runs alongside, stops last |
| Ambassador | helper container proxying the app's outbound connections |
| Adapter | helper container converting the app's output to a standard format |
| emptyDir | pod-lifetime scratch volume, the usual way containers in a pod share files |
| HPA | HorizontalPodAutoscaler: control loop that sets `replicas` from metrics |
| metrics-server | add-on that scrapes kubelets and serves the `metrics.k8s.io` API |
| Stabilisation window | period whose highest recommendation is used for scale-down (default 5 min) |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Native sidecars (init container + `restartPolicy: Always`) introduced as new in 1.29 | Use them as a normal, stable feature | Native sidecars graduated to GA in Kubernetes 1.33 |
| Cluster-wide HPA scale-down set with a `--horizontal-pod-autoscaler-downscale-delay` option | `--horizontal-pod-autoscaler-downscale-stabilization=<duration>` on kube-controller-manager (default `5m0s`), or `spec.behavior` per HPA | The `downscale-delay` flag was removed years ago; the stabilisation flag replaced it |
| `k autoscale ... --cpu-percent=80` | Still works. Newer kubectl adds `--cpu` (e.g. `--cpu=80%`) and `--memory` and marks `--cpu-percent` deprecated: check `k autoscale -h` on your version | kubectl gained memory and absolute-value targets |
| Metrics-server fixed by hand-editing its Deployment | Same fix, or run the repo's [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh), which applies the latest release and patches the flag | Repeatable; still lab-only (use proper kubelet serving certs in production) |
| `busybox:1.28` from old docs examples | Any current `busybox` tag (repo uses `busybox:1.36`) | The 1.28 pin was a workaround for an old DNS bug |
| Docs StatefulSet example failed with an image pull error | Swap in a known image (e.g. `nginx`) and set `storageClassName` to one that exists | Docs examples can lag; always check image and StorageClass |
| Deleting a StatefulSet always leaves its PVCs behind | Still the default, but `spec.persistentVolumeClaimRetentionPolicy` (`whenDeleted` / `whenScaled`: `Retain` or `Delete`) can remove them automatically | PVC auto-deletion for StatefulSets graduated to GA in 1.32 |
| Older tutorials use `k set image ... --record` to fill rollout history | Set the `kubernetes.io/change-cause` annotation with `k annotate` | `--record` is deprecated |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 6 lab: Running a DaemonSet (plus Deployment, StatefulSet, init and sidecar drills)](lesson-6-lab-running-a-daemonset.md) | course lab | 10 min |
| [Scaling and the Horizontal Pod Autoscaler](extra-lab-scaling-and-autoscaling.md) | extra practice | 10 min |

## ⚠️ Common mistakes

- Leaving `replicas` or `strategy` in a DaemonSet converted from a Deployment: the API rejects it.
- Expecting a DaemonSet pod on the control plane without a toleration for the control-plane taint.
- Deployment `selector.matchLabels` must match the pod template labels, and the selector cannot be changed after creation.
- HPA shows `<unknown>`: no metrics-server, or the pods have no CPU `requests`.
- Running `k scale` on an HPA-managed Deployment and wondering why it snaps back.
- `k exec` or `k logs` on a multi-container pod without `-c <container>`.
- Deleting a StatefulSet and expecting its PVCs (and data) to go too: they stay.
- Deleting a controller-owned pod to "stop" it: the controller recreates it at once.

## ✅ Self-check

<details><summary>Q: You run <code>k scale deployment web --replicas=5</code>. Does that create a new rollout revision? Why or why not?</summary>

A: No. Only a change to `spec.template` creates a new ReplicaSet and a new revision. Scaling changes `spec.replicas` only, so the current ReplicaSet is resized and the history stays the same.
</details>

<details><summary>Q: A Deployment has 4 replicas and default rolling-update settings. What is the most pods that can exist, and the fewest that must be available, during an update?</summary>

A: `maxSurge` 25 % of 4 = 1, so at most 5 pods. `maxUnavailable` 25 % of 4 = 1, so at least 3 must be available.
</details>

<details><summary>Q: A rollout is stuck because the new image crashes. Will Kubernetes roll back automatically?</summary>

A: No. The old ReplicaSet keeps serving with the pods that were not yet replaced, and after `progressDeadlineSeconds` the Deployment reports that it is not progressing. You must run `k rollout undo` (or fix the image).
</details>

<details><summary>Q: Why does a DaemonSet have no <code>replicas</code> field, and what decides how many pods it runs?</summary>

A: Its size follows the cluster: one pod per eligible node. Eligibility depends on the template's node selector or affinity and on which node taints the pods tolerate. Adding a node adds a pod.
</details>

<details><summary>Q: Pod <code>db-1</code> of a StatefulSet is deleted and recreated on another node. Which name and which data does it get?</summary>

A: The same name `db-1` and the same PVC (`<template>-db-1`), so the same data, as long as the volume can be attached on the new node. Identity is tied to the ordinal, not to the node.
</details>

<details><summary>Q: When does a bare pod make sense, and what is lost compared with a Deployment?</summary>

A: For short tests, debugging and one-off commands. You lose replacement after deletion or node failure, scaling, load balancing across replicas, and rolling updates. The kubelet still restarts crashed containers inside it.
</details>

<details><summary>Q: A pod shows <code>Init:CrashLoopBackOff</code>. Where do you look, and do the app containers run meanwhile?</summary>

A: `k logs POD -c <init-container-name>` and `k describe pod POD`. The app containers do not start until every init container has exited successfully.
</details>

<details><summary>Q: What is the practical difference between a classic sidecar and a native sidecar for a log shipper in a Job?</summary>

A: A classic sidecar in `containers` keeps running after the main container finishes, so the Job never completes. A native sidecar (init container with `restartPolicy: Always`) starts first, is stopped after the main container exits, and does not block completion.
</details>

<details><summary>Q: An HPA targets 50 % CPU. Three pods run at 100 % of their request. What replica count does the HPA aim for?</summary>

A: `ceil(3 × 100 / 50) = 6`, then clamped to `maxReplicas`. If the pods had no CPU request the HPA could not compute a percentage and would show `<unknown>`.
</details>

<details><summary>Q: You set a stabilisation window of 30 s on one HPA and 45 s cluster-wide on kube-controller-manager. Which applies to that HPA?</summary>

A: 30 s. The per-HPA `spec.behavior` setting overrides the controller-manager default.
</details>

## 🔗 References

- [Controllers](https://kubernetes.io/docs/concepts/architecture/controller/): the control loop idea behind every workload resource
- [Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/): rolling updates, `maxSurge` / `maxUnavailable`, rollback, pausing
- [ReplicaSet](https://kubernetes.io/docs/concepts/workloads/controllers/replicaset/): what the Deployment manages underneath
- [DaemonSet](https://kubernetes.io/docs/concepts/workloads/controllers/daemonset/): one pod per node, update strategy, automatic tolerations
- [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/): the docs example, ordering, `volumeClaimTemplates`, PVC retention
- [Init Containers](https://kubernetes.io/docs/concepts/workloads/pods/init-containers/): copy-ready YAML and the startup rules
- [Sidecar Containers](https://kubernetes.io/docs/concepts/workloads/pods/sidecar-containers/): native sidecar lifecycle and Job behaviour
- [Pod Lifecycle](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/): phases, container states and restart policy
- [Horizontal Pod Autoscaling](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/): algorithm, `behavior`, stabilisation
- [HorizontalPodAutoscaler Walkthrough](https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale-walkthrough/): the php-apache demo used in the repo manifest
- [Logging Architecture](https://kubernetes.io/docs/concepts/cluster-administration/logging/): sidecar patterns for application logs
- [Volumes: emptyDir](https://kubernetes.io/docs/concepts/storage/volumes/#emptydir): the shared volume used between containers in a pod
