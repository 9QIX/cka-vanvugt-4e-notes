# Lesson 8 · Managing Scheduling

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %) · **Course videos:** 7
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 7](../lesson-07-using-templating-tools/README.md) · [Next: Lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md)

Scheduling tasks are quick points on the exam (label a node, add a toleration, set a quota) and scheduling knowledge is half of every "why is this pod `Pending`?" troubleshooting task. Know which knob does what and where it lives: on the pod, on the node, or on the namespace.

## 🧭 Context: where this lesson fits

- **Problem it solves:** by default the scheduler puts a pod on any node with room. Real clusters need more: GPU pods on GPU nodes, replicas spread over zones, the control plane kept free, one team unable to eat the whole cluster, critical pods placed first.
- **Builds on:** kube-scheduler and the kubelet from [Lesson 1](../../unit-1-cluster-setup/lesson-01-understanding-kubernetes-architecture/README.md), cordon and drain from [Lesson 4](../../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md), and the controllers from [Lesson 6](../lesson-06-deploying-kubernetes-applications/README.md) (a DaemonSet on the control plane needs a toleration; an HPA needs CPU requests).
- **Leads to:** [Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md), where a `Pending` pod is diagnosed from its `FailedScheduling` events with exactly the concepts from this lesson.
- **On the exam:** "schedule this pod only on nodes labelled X", "make sure no two replicas share a node", "taint node Y so only pods with toleration Z run there", "set requests and limits", "limit namespace N to 3 pods and 1 CPU", "give every container a default memory limit", "create a PriorityClass and use it".

```mermaid
flowchart TB
  subgraph POD["Set on the pod"]
    P1["nodeSelector, nodeName"]
    P2["node affinity,<br/>pod affinity / anti-affinity"]
    P3[tolerations]
    P4["requests and limits"]
    P5[priorityClassName]
  end
  subgraph NODE["Set on the node"]
    N1[labels]
    N2[taints]
    N3["cordon (unschedulable)"]
  end
  subgraph NS["Set on the namespace"]
    Q1[ResourceQuota]
    Q2[LimitRange]
  end
  NS -->|"admission: accept, default or reject"| S["kube-scheduler:<br/>filter, score, bind"]
  POD --> S
  NODE --> S
```

## 🎯 Learning objectives

- Describe how kube-scheduler filters, scores and binds a pod, and what happens after binding.
- Steer pods to nodes with `nodeSelector`, `nodeName` and node affinity.
- Keep pods together or apart with pod affinity and anti-affinity.
- Taint nodes and add matching tolerations, then remove the taint.
- Set requests and limits, a namespace ResourceQuota and a LimitRange, and explain how they interact.
- Use PriorityClasses to order scheduling and control preemption.

## 📚 Notes

### 8.1 Exploring the Scheduling Process

**What it is.** kube-scheduler is a control plane component (a static pod on kubeadm clusters) with one job: choose a node for every new pod. It does not start containers; it only writes the decision.

kube-scheduler watches the API server for pods with no `spec.nodeName` and picks a node for each one:

1. **Filter**: drop nodes that cannot run the pod (not enough allocatable CPU/memory, `nodeSelector` or required affinity not met, untolerated taints, node cordoned, ports in use...). What remains are the *feasible* nodes.
2. **Score**: rank feasible nodes (preferred affinity, spreading, resource balance).
3. **Bind**: tell the API server "pod X goes to node Y". The scheduler's job ends here.

If no node passes the filter, the pod stays **`Pending`** and gets a `FailedScheduling` event that lists why each node was rejected.

**Filter vs score.** Filtering is yes/no: one failed check removes the node. Scoring only orders the survivors: each scoring plugin gives a node points, the weighted points are added up, and the highest total wins (ties are broken at random). Hard rules therefore belong in the filter phase and wishes in the score phase. That is exactly the split between `required...` and `preferred...` affinity later in this lesson.

```mermaid
flowchart LR
  Q["scheduling queue<br/>(ordered by priority)"] --> F{"filter:<br/>can this node run it?"}
  F -->|"no node fits"| PF["Pending + FailedScheduling<br/>(try preemption)"]
  F -->|"feasible nodes"| SC["score:<br/>how good is each node?"]
  SC --> PICK["highest score wins"]
  PICK --> B["bind: set spec.nodeName<br/>via API server"]
```

| Phase | Example checks (built-in plugins) | Driven by |
|---|---|---|
| Filter | enough allocatable CPU / memory for the **requests** | `resources.requests` |
| Filter | node labels match | `nodeSelector`, required node affinity |
| Filter | taints tolerated | `tolerations` |
| Filter | node schedulable, host ports free, volumes attachable | cordon, `hostPort`, PVC topology |
| Filter | required pod affinity / anti-affinity satisfied | `podAffinity`, `podAntiAffinity` |
| Score | preferred node affinity and pod affinity weights | `preferred...` rules |
| Score | spread replicas, balance resource use, image already present | topology spread, resource balance, image locality |
| Score | avoid `PreferNoSchedule` taints | taints |

**After binding.** The kubelet on the chosen node watches for pods assigned to it, asks the container runtime (through the CRI) to pull the image and start the containers, then reports status back to the API server.

```mermaid
sequenceDiagram
  participant U as kubectl
  participant A as API server
  participant E as etcd
  participant S as kube-scheduler
  participant K as kubelet (chosen node)
  participant C as container runtime (CRI)
  U->>A: create pod
  A->>E: store pod (no node yet)
  S->>A: watch: unscheduled pod
  S->>A: bind pod to node
  K->>A: watch: pod assigned to me
  K->>C: pull image, create and start containers
  K->>A: report pod status
```

Only the API server talks to etcd. The scheduler and kubelet both work through the API server.

> 💡 The scheduler places a pod **once**. It never moves running pods, even if a better node appears later. To re-place a pod you delete it and let its controller create a new one.

### 8.2 Setting Node Preferences

| Field | How it works | Use it when |
|---|---|---|
| `nodeSelector` | pod runs only on nodes that have **all** the listed labels | simple "must run on an SSD node" rules |
| `nodeName` | pod is placed on that node directly, **the scheduler is skipped** | almost never; if the node is gone the pod never runs |

**How `nodeSelector` works.** Labels are key/value pairs. You put a label on the node, the pod lists the same key/value in `nodeSelector`, and the filter phase drops every node that lacks it. Kubernetes already labels every node with well-known keys such as `kubernetes.io/hostname`, `kubernetes.io/os` and `kubernetes.io/arch`, so you can select on those without adding anything.

```mermaid
flowchart LR
  P["pod<br/>nodeSelector: disktype=ssd"] --> F{filter}
  F -->|"label matches"| W2["worker2<br/>disktype=ssd"]
  F -.->|"no label: dropped"| W1[worker1]
  F -.->|"untolerated taint: dropped"| CP[control plane]
```

```bash
k label nodes w2 disktype=ssd
k get nodes --show-labels          # or: k get nodes -L disktype
k label nodes w2 disktype-         # remove the label
```

```yaml
spec:
  nodeSelector:
    disktype: ssd
```

A `nodeSelector` that matches no schedulable node leaves the pod `Pending`. A cordoned node (`k cordon`) counts as unschedulable, so the pod waits until `k uncordon`, then the scheduler places it within seconds.

What this proves (course demo): with the only `disktype=ssd` node cordoned, `k describe pod` lists one reason per node (one did not match the selector, one had an untolerated control-plane taint, one was unschedulable). After `k uncordon` the pod runs almost at once, because the scheduler retries pending pods when the cluster changes.

### 8.3 Managing Affinity and Anti-Affinity Rules

Affinity is the expressive version of `nodeSelector`.

| Type | Matches labels on | Example use |
|---|---|---|
| **Node affinity** | nodes | run only in zone A or B |
| **Pod affinity** | pods already on a node (within a topology) | run the web pod next to its cache |
| **Pod anti-affinity** | pods already on a node (within a topology) | never two replicas on one node |

There is no separate "node anti-affinity" field: express it with the `NotIn` or `DoesNotExist` operators in node affinity.

Two strengths, both with very long names:

| Field | Strength |
|---|---|
| `requiredDuringSchedulingIgnoredDuringExecution` | hard: no match, no scheduling |
| `preferredDuringSchedulingIgnoredDuringExecution` | soft: a `weight` (1-100) adds to the node's score |

"IgnoredDuringExecution" means the rule is checked only at scheduling time. Changing a node label later does not move running pods.

`matchExpressions` operators: `In`, `NotIn`, `Exists`, `DoesNotExist` (plus `Gt`, `Lt` for node affinity).

**Why affinity beats `nodeSelector`.** `nodeSelector` can only say "label equals value, all of them". Affinity adds OR (`In: [blue, green]`), negation (`NotIn`, `DoesNotExist`), "label exists with any value" (`Exists`), soft preferences with weights, and, with pod affinity, rules about *other pods* instead of nodes. Inside `nodeSelectorTerms`, separate terms are ORed and the expressions within one term are ANDed.

```yaml
affinity:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
      - matchExpressions:
        - key: topology.kubernetes.io/zone
          operator: In
          values: ["zone-a", "zone-b"]
  podAntiAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
    - labelSelector:
        matchLabels:
          app: cache
      topologyKey: kubernetes.io/hostname     # "one per node"
```

Pod (anti-)affinity needs a `topologyKey`: the node label that defines "the same place". `kubernetes.io/hostname` means the same node, `topology.kubernetes.io/zone` means the same zone.

**How `topologyKey` works.** The scheduler groups nodes by the value of the topology label. All nodes with the same value form one *domain*. Pod affinity says "only put me in a domain that already has a matching pod"; anti-affinity says "only put me in a domain that has none". Change the key and the same rule changes meaning: with `hostname` each node is its own domain, with `zone` a whole zone is one domain.

```mermaid
flowchart TB
  subgraph ZA["zone=a (one domain for topologyKey zone)"]
    N1["node1<br/>cache pod"]
    N2["node2<br/>empty"]
  end
  subgraph ZB["zone=b"]
    N3["node3<br/>empty"]
  end
  NEW["new cache pod<br/>anti-affinity to app=cache"] -->|"topologyKey hostname:<br/>node2 or node3 allowed"| N2
  NEW -->|"topologyKey zone:<br/>only zone b allowed"| N3
```

Classic pattern: a cache Deployment with required anti-affinity against itself (one per node), and a web Deployment with anti-affinity against itself **plus** affinity to the cache, so each node gets one cache and one web pod. With 2 workers and 3 replicas, the third replica stays `Pending`. That is the rule working, not a bug.

| Mechanism | Hard or soft | Looks at | Typical task |
|---|---|---|---|
| `nodeName` | hard, skips scheduler | node name | (avoid) |
| `nodeSelector` | hard | node labels, exact match | "only on `disktype=ssd`" |
| Node affinity | hard or soft | node labels with operators | "zone a or b", "prefer SSD", "not on GPU nodes" |
| Pod affinity | hard or soft | labels of pods in the same topology domain | "next to the cache" |
| Pod anti-affinity | hard or soft | labels of pods in the same topology domain | "one replica per node" |
| Taints / tolerations | hard (`NoSchedule`) or soft (`PreferNoSchedule`) | node taints vs pod tolerations | "keep everyone off this node except X" |

> `topologySpreadConstraints` is the newer, more flexible way to spread replicas evenly across nodes or zones. Worth one read of the docs page.

With `maxSkew: 1`, `topologyKey: topology.kubernetes.io/zone` and `whenUnsatisfiable: DoNotSchedule`, the replica counts per zone may never differ by more than one. Unlike required anti-affinity, it allows more replicas than domains.

### 8.4 Taints and Tolerations

Not a separate video in the course (it is listed in the objectives and drilled in the lesson lab), but a frequent exam task.

A **taint** on a node repels pods. A **toleration** on a pod lets it ignore a matching taint. A toleration only *permits* placement on the tainted node, it does not attract the pod there: combine it with a `nodeSelector` or affinity if the pod must land there.

**Why the logic is reversed.** Affinity is the pod choosing nodes. Taints are the node refusing pods. Use taints when a node is special and most pods must stay away (control plane, GPU nodes, a node reserved for one team), so you do not have to add an anti-affinity rule to every other pod in the cluster.

A taint has three parts: `key=value:effect`. A toleration matches when the key and effect match and either the value is equal (`operator: Equal`) or the toleration uses `operator: Exists` (any value). A toleration with no `effect` matches all effects for that key.

```mermaid
flowchart TB
  T{"node has taints?"} -->|no| OK[node stays feasible]
  T -->|yes| M{"pod tolerates<br/>every taint?"}
  M -->|yes| OK
  M -->|"no, effect NoSchedule"| X[node filtered out]
  M -->|"no, effect PreferNoSchedule"| L[allowed, lower score]
  M -->|"no, effect NoExecute"| E["filtered out, and running<br/>pods are evicted"]
```

```bash
k taint nodes w2 storage=hdd:NoSchedule        # add
k describe node w2 | grep -i taints
k taint nodes w2 storage=hdd:NoSchedule-       # remove (trailing minus)
```

```yaml
tolerations:
- key: storage
  operator: Equal        # "Equal", not "Equals". Or "Exists" with no value
  value: hdd
  effect: NoSchedule
```

| Effect | New pods without toleration | Pods already running |
|---|---|---|
| `NoSchedule` | not scheduled | stay |
| `PreferNoSchedule` | avoided if possible | stay |
| `NoExecute` | not scheduled | **evicted** (unless tolerated, optionally for `tolerationSeconds`) |

Taints you will meet: `node-role.kubernetes.io/control-plane:NoSchedule` (why workloads and DaemonSets skip the control plane), and `node.kubernetes.io/not-ready` / `unreachable` / `unschedulable`, added automatically by the node lifecycle controller and by `k cordon`.

When a node goes `NotReady`, the control plane adds a `NoExecute` taint. Pods get a default toleration for it of 300 seconds, which is why pods on a dead node are replaced after about five minutes, not instantly.

> 💡 The course lab: taint a worker `storage=hdd:NoSchedule`, run a pod with the matching toleration, check with `k get pods -o wide`, then **remove the taint**. The pod *may* land on the tainted node, but nothing forces it to. Leftover taints break later tasks.

### 8.5 Configuring Resource Limits and Requests

| Setting | Used by | Effect |
|---|---|---|
| `requests` | scheduler | node must have this much *unreserved* allocatable capacity; otherwise `Insufficient cpu/memory` and `Pending` |
| `limits` | kubelet / kernel | CPU over the limit is **throttled**; memory over the limit is **OOMKilled** |

Units: CPU in cores or millicores (`250m` = a quarter core), memory in bytes with binary suffixes (`128Mi`, `1Gi`).

**How the two differ in practice.** The scheduler never looks at real usage. It adds up the *requests* of pods already on a node and compares that with the node's allocatable capacity (capacity minus what is reserved for the OS and Kubernetes). A node can look idle in `k top` and still be "full" for the scheduler. Limits are enforced later, on the node, by the kernel's cgroups. CPU is compressible, so the container is slowed down. Memory is not, so the process is killed. Limits may add up to more than the node has (overcommit); requests may not. If you set only a limit, the request defaults to the same value.

```bash
k set resources deployment web --requests=cpu=100m,memory=64Mi --limits=cpu=200m,memory=128Mi
```

**QoS classes.** From requests and limits Kubernetes derives a Quality of Service class for each pod (`k get pod P -o jsonpath='{.status.qosClass}'`). When a node runs short of memory, the kubelet evicts pods using roughly this order, and the kernel's OOM killer prefers the same victims.

| QoS class | Rule | Under node memory pressure |
|---|---|---|
| **Guaranteed** | every container has CPU and memory requests **equal to** limits | evicted last |
| **Burstable** | at least one request or limit set, but not Guaranteed | evicted when using more than its requests |
| **BestEffort** | no requests or limits at all | evicted first |

```mermaid
flowchart TB
  A{"any container has<br/>requests or limits?"} -->|no| BE[BestEffort]
  A -->|yes| B{"every container: CPU and memory<br/>requests equal limits?"}
  B -->|yes| G[Guaranteed]
  B -->|no| BU[Burstable]
```

Two namespace-level objects control resources, and the exam likes to test the difference:

| Object | Scope | Answers the question |
|---|---|---|
| **ResourceQuota** | total for the whole namespace | "all apps in this namespace together may use at most 1 GiB" |
| **LimitRange** | per container (or pod) in the namespace | "each container gets 128Mi unless it says otherwise, and never more than 256Mi" |

**Where they act.** Both are enforced by admission plugins in the API server, *before* the pod is stored and long before the scheduler sees it. LimitRange runs first and fills in missing values; ResourceQuota then checks the totals.

```mermaid
flowchart LR
  C["create pod<br/>(or ReplicaSet creates it)"] --> LR["LimitRange admission:<br/>add defaults, check min / max"]
  LR -->|"outside min / max"| R1[rejected]
  LR --> RQ["ResourceQuota admission:<br/>requests set? total within hard?"]
  RQ -->|"missing or exceeded"| R2["rejected:<br/>forbidden, exceeded quota"]
  RQ --> S["stored, then scheduled"]
```

### 8.6 Setting Namespace Quota

**What it is.** A ResourceQuota caps what all objects in one namespace may consume *together*: compute (`requests.cpu`, `limits.memory`...), storage (`requests.storage`), and object counts (`pods`, `services`, `count/deployments.apps`...). It exists so one team or app cannot starve the others on a shared cluster.

```bash
k create namespace limited
k create quota qtest --hard=pods=3,requests.cpu=100m,requests.memory=500Mi -n limited
k describe namespace limited      # shows quota and LimitRanges with used / hard
k describe quota qtest -n limited
```

Behaviour to know:

- Once a quota covers CPU or memory, **every new pod must declare those requests/limits** (or get them from a LimitRange). Otherwise pod creation is refused.
- The refusal happens at admission, so a Deployment looks fine but has **no pods**. The error is on the ReplicaSet: `k describe rs -n limited` → `forbidden: failed quota: qtest: must specify ...` or `exceeded quota`.
- Raising the quota (`k edit quota qtest -n limited`) does not immediately recreate pods. The ReplicaSet controller retries with a back-off; scaling or a rollout makes it try again at once.
- `k create quota -h` has good examples; use them.
- In `--hard`, plain `cpu` and `memory` mean the same as `requests.cpu` and `requests.memory`. Add `limits.cpu` / `limits.memory` to cap limits too.
- Walk-through of the classic failure: `k create deploy nginx --image=nginx --replicas=3 -n limited` → no pods → `k describe rs -n limited` shows the quota error → `k set resources deploy nginx -n limited --requests=cpu=100m,memory=5Mi --limits=cpu=200m,memory=20Mi` → only one pod runs because one 100m request already uses the whole CPU quota (`k describe ns limited`) → `k edit quota qtest -n limited` to raise CPU → pods stop at 3 because of `pods=3`.

```mermaid
sequenceDiagram
  participant RS as ReplicaSet controller
  participant A as API server (quota admission)
  RS->>A: create pod 1 (100m CPU)
  A-->>RS: accepted, used 100m of 100m
  RS->>A: create pod 2 (100m CPU)
  A-->>RS: forbidden, exceeded quota
  Note over RS: retries with back-off
  Note over A: admin raises quota to 500m
  RS->>A: create pod 2 and 3
  A-->>RS: accepted, pods 3 of 3
  RS->>A: create pod 4 (after scale to 4)
  A-->>RS: forbidden, pods limit 3
```

> 💡 Quota counts **requests and limits as declared**, not real usage. A namespace can hit its CPU quota while every pod is idle.

### 8.7 Configuring LimitRange

**What it is.** A LimitRange sets per-object rules inside one namespace: default requests and limits for containers that declare none, and minimum / maximum values that a single container (or pod, or PVC) may ask for. It is the natural partner of a quota: the quota demands that requests exist, the LimitRange supplies them.

There is no `kubectl create limitrange`. Copy the docs example ("Configure Default Memory Requests and Limits for a Namespace") or start from `k explain limitrange.spec.limits`.

```yaml
apiVersion: v1
kind: LimitRange
metadata:
  name: mem-defaults
  namespace: limitrange
spec:
  limits:
  - type: Container
    defaultRequest:      # becomes the request if the container sets none
      memory: 256Mi
    default:             # becomes the limit if the container sets none
      memory: 512Mi
    max:                 # rejects containers that ask for more
      memory: 1Gi
```

Defaults are injected when the pod is **created**: `k run test --image=nginx -n limitrange`, then `k describe pod test -n limitrange` shows the requests and limits the LimitRange added. Existing pods are not changed.

| Field | Effect | When applied |
|---|---|---|
| `defaultRequest` | request for containers that set none | pod creation |
| `default` | limit for containers that set none | pod creation |
| `min` / `max` | reject containers asking for less / more | pod creation |
| `maxLimitRequestRatio` | reject if limit is too many times the request | pod creation |
| `type` | `Container`, `Pod` or `PersistentVolumeClaim` | n/a |

| | ResourceQuota | LimitRange |
|---|---|---|
| Limits | the namespace **total** | each **single** container / pod / PVC |
| Adds defaults | no | yes |
| Can count objects (pods, services) | yes | no |
| Typical wording in a task | "the namespace may use at most..." | "each container gets / may use at most..." |

### 8.8 Configuring Pod Priorities

By default all pods are equal. A **PriorityClass** gives pods a number: higher means scheduled first and, when the cluster is full, allowed to **preempt** (evict) lower-priority pods.

**Why it exists.** In a full cluster something has to wait. Without priorities, the pods that happened to arrive first keep their places and an important new pod stays `Pending`. Priority lets you say which work matters more, both for the order in the scheduling queue and for who has to make room.

```bash
k create priorityclass high-priority --value=1000 --description="high priority" --preemption-policy=Never
k create priorityclass mid-priority  --value=125  --description="mid priority" --global-default=true
k get priorityclass
```

| Field | Meaning |
|---|---|
| `value` | the priority; higher wins |
| `globalDefault: true` | used for pods that name no class (only one class may be the default) |
| `preemptionPolicy` | `PreemptLowerPriority` (default) or `Never`: a `Never` pod waits in the queue ahead of lower pods but does not evict anyone |

Pods opt in with `spec.priorityClassName` (inside `spec.template.spec` for a Deployment). There is no imperative flag, so use `k edit` or `$do` plus an edit. Verify with `k get pod <p> -o yaml | grep -i -B2 priority`.

Built-in classes `system-cluster-critical` and `system-node-critical` protect core components; do not use them for apps.

**How preemption works.** PriorityClass is a cluster-wide (non-namespaced) object. At admission the pod's `priorityClassName` is turned into a number in `spec.priority`. The scheduling queue is sorted by that number. If a high-priority pod fails the filter on every node, the scheduler looks for a node where evicting some lower-priority pods would make it fit, picks the least damaging set, and marks the pending pod with `status.nominatedNodeName`. The victims get their normal graceful termination, and the pod is scheduled once room is free. PodDisruptionBudgets are respected where possible but are not a guarantee.

```mermaid
sequenceDiagram
  participant S as kube-scheduler
  participant A as API server
  participant V as low-priority pods
  S->>S: high-priority pod fails filter on all nodes
  S->>S: find node where removing lower-priority pods makes room
  S->>A: set nominatedNodeName on pending pod
  S->>A: delete victim pods
  A->>V: graceful termination
  S->>A: next cycle: bind pending pod to that node
```

> 💡 Priority also matters on the node: when the kubelet must evict pods under memory pressure, lower-priority pods that exceed their requests go first. Setting `preemptionPolicy: Never` keeps a pod from evicting others; it does not protect the pod itself from being preempted.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k label nodes NODE key=value` / `k label nodes NODE key-` | add / remove a node label |
| `k get nodes --show-labels` (or `-L key`) | see node labels |
| `k cordon NODE` / `k uncordon NODE` | mark a node unschedulable / schedulable again |
| `k get nodes` | `SchedulingDisabled` shows cordoned nodes |
| `k describe pod POD` | `FailedScheduling` events explain `Pending` |
| `k get pods -o wide` | which node each pod landed on |
| `k apply -f affinity.yaml` | apply affinity / anti-affinity examples |
| `k taint nodes NODE key=value:EFFECT` | add a taint |
| `k taint nodes NODE key=value:EFFECT-` | remove a taint |
| `k describe node NODE \| grep -i taints` / `k edit node NODE` | inspect taints (`spec.taints`) |
| `k describe node NODE` (Allocated resources) | requests already reserved on the node vs allocatable |
| `k run POD --image=nginx $do > pod.yaml` | pod skeleton to add tolerations, priorityClassName... |
| `k create namespace NS` | namespace for quota / LimitRange demos |
| `k create quota NAME --hard=pods=3,cpu=100m,memory=500Mi -n NS` | create a ResourceQuota (`-h` for examples) |
| `k describe namespace NS` | quotas and LimitRanges with used vs hard |
| `k get quota -n NS` / `k describe quota NAME -n NS` / `k edit quota NAME -n NS` | inspect and change a quota |
| `k describe rs -n NS` | quota rejections show up on the ReplicaSet |
| `k set resources deploy NAME --requests=cpu=..,memory=.. --limits=cpu=..,memory=..` | set requests/limits (`-h` for examples) |
| `k get pod POD -o jsonpath='{.status.qosClass}'` | show the pod's QoS class |
| `k scale deploy NAME --replicas=N -n NS` | make the ReplicaSet retry after a quota change |
| `k explain limitrange.spec.limits` | LimitRange fields |
| `k apply -f limitrange.yaml` + `k run POD --image=nginx -n NS` + `k describe pod POD -n NS` | see LimitRange defaults injected |
| `k create priorityclass NAME --value=N --description=".." [--preemption-policy=Never] [--global-default=true]` | create a PriorityClass |
| `k get priorityclass` | list classes, including the built-in system ones |
| `k edit deploy NAME` | add `priorityClassName` under `spec.template.spec` |
| `k get pod POD -o yaml \| grep -i -B2 priority` | check the priority a pod got |

## 📖 Key terms

| Term | Meaning |
|---|---|
| kube-scheduler | control plane component that assigns pods to nodes |
| Filter phase | removes nodes that cannot run the pod; survivors are *feasible* |
| Score phase | ranks feasible nodes; highest total score wins |
| Binding | writing the chosen node into the pod (`spec.nodeName`) through the API server |
| `FailedScheduling` | pod event listing why each node was rejected |
| nodeSelector | hard rule: node must carry all listed labels |
| nodeName | places the pod directly on a node, bypassing the scheduler |
| Node affinity | node label rules with operators, required or preferred |
| Pod affinity / anti-affinity | rules based on labels of pods already in a topology domain |
| topologyKey | node label whose value defines "same place" (node, zone, region) |
| IgnoredDuringExecution | rule checked only at scheduling time; running pods are not moved |
| Topology spread constraints | keep replica counts per domain within `maxSkew` |
| Taint | node property `key=value:effect` that repels pods |
| Toleration | pod property that allows (not forces) placement on a tainted node |
| NoExecute | taint effect that also evicts running pods without a toleration |
| Requests | reserved resources the scheduler uses for placement |
| Limits | maximum a container may use; CPU throttled, memory OOMKilled |
| Allocatable | node capacity minus resources reserved for the system |
| QoS class | Guaranteed, Burstable or BestEffort, derived from requests and limits |
| ResourceQuota | namespace-wide totals for compute, storage and object counts |
| LimitRange | per-container / pod / PVC defaults and min-max in a namespace |
| PriorityClass | cluster-wide object mapping a name to a priority value |
| Preemption | evicting lower-priority pods so a higher-priority pod can be scheduled |
| nominatedNodeName | node a preempting pod is waiting for |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Node affinity example keyed on an old `e2e-az-name` style zone label | Use the well-known labels `topology.kubernetes.io/zone` and `topology.kubernetes.io/region` | The old `failure-domain.beta.kubernetes.io/*` and test labels are deprecated; current docs and cloud providers set the `topology.kubernetes.io/*` labels |
| Changing a pod's requests/limits means recreating the pod | On current versions you can resize CPU and memory of a running pod in place (`k patch pod ... --subresource resize`). Controllers still roll out new pods when you edit the template | In-place pod resize graduated to GA (1.35). Read the "Resize CPU and Memory Resources" docs page once |
| "Anti-affinity can only be applied between pods" | Node anti-affinity is expressed with `NotIn` / `DoesNotExist` in node affinity (the course's own demo does this) | There is still no `nodeAntiAffinity` field, but the effect is fully supported |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 8 lab: Configuring taints (plus selectors and affinity)](lesson-8-lab-configuring-taints.md) | course lab | 7 min |
| [Requests, limits, quota, LimitRange and priority](extra-lab-resources-quota-and-priority.md) | extra practice | 7 min |

## ⚠️ Common mistakes

- Leaving a taint or a cordon behind: later pods go `Pending` in unrelated tasks. Clean up.
- `operator: Equals` in a toleration (it is `Equal`).
- Thinking a toleration pulls a pod onto the tainted node. It only allows it.
- A compute quota with no pod requests/limits and no LimitRange: every pod is rejected, and the error is on the ReplicaSet, not the Deployment.
- Confusing quota (namespace total) with LimitRange (per container defaults and bounds).
- Using `nodeName` to "schedule" a pod: it bypasses the scheduler, `NoSchedule` taints are ignored, and nothing reschedules the pod if the node fails.
- Forgetting `topologyKey` in pod (anti-)affinity: the API rejects it.

## ✅ Self-check

<details><summary>Q: A pod is <code>Pending</code>. Which phase of scheduling failed, and where do you find out why?</summary>

A: The filter phase: no node was feasible. `k describe pod` shows a `FailedScheduling` event with a reason per node (insufficient CPU, untolerated taint, selector mismatch, unschedulable).
</details>

<details><summary>Q: What is the difference between a required and a preferred node affinity rule in terms of filter and score?</summary>

A: Required rules are filters: nodes that do not match are removed. Preferred rules only add their weight to the score of matching nodes, so the pod still runs elsewhere if no node matches.
</details>

<details><summary>Q: A Deployment has 3 replicas with required pod anti-affinity against itself and <code>topologyKey: kubernetes.io/hostname</code>. The cluster has 2 schedulable workers. What happens? What changes with <code>topology.kubernetes.io/zone</code> if both workers are in one zone?</summary>

A: Two pods run, one per node, and the third stays `Pending`. With the zone key both nodes are one domain, so only one pod can run and two stay `Pending`.
</details>

<details><summary>Q: You tainted a node and gave a pod a matching toleration, but the pod landed on another node. Is something wrong?</summary>

A: No. A toleration only removes the barrier; it does not attract the pod. Add a `nodeSelector` or node affinity if the pod must run on that node.
</details>

<details><summary>Q: What happens to pods already running on a node when you add a <code>NoSchedule</code> taint? And a <code>NoExecute</code> taint?</summary>

A: `NoSchedule`: they keep running; only new pods are kept away. `NoExecute`: pods without a matching toleration are evicted (after `tolerationSeconds` if their toleration sets it).
</details>

<details><summary>Q: <code>k top node</code> shows a node at 10 % CPU, yet new pods report <code>Insufficient cpu</code>. How?</summary>

A: The scheduler compares the sum of **requests** with allocatable capacity, not real usage. Pods on that node have reserved most of the CPU even though they are idle. `k describe node` shows the allocated requests.
</details>

<details><summary>Q: A container uses more memory than its limit. Another uses more CPU than its limit. What happens to each?</summary>

A: The memory one is OOMKilled (and restarted per the restart policy). The CPU one is throttled: it keeps running, just slower.
</details>

<details><summary>Q: A pod has one container with <code>limits: {cpu: 500m, memory: 256Mi}</code> and no requests. What QoS class does it get?</summary>

A: Guaranteed. Requests default to the limits when only limits are set, so requests equal limits for both CPU and memory.
</details>

<details><summary>Q: A task says "no container in namespace dev may use more than 512Mi, and containers that do not say otherwise get 256Mi". Quota or LimitRange?</summary>

A: LimitRange: `max.memory: 512Mi` plus `default` (and usually `defaultRequest`) of 256Mi. A quota limits the namespace total, not a single container.
</details>

<details><summary>Q: A pod uses a PriorityClass with <code>preemptionPolicy: Never</code>. What does that give it, and what does it not give it?</summary>

A: It is placed ahead of lower-priority pods in the scheduling queue, but it will never evict other pods to make room. It does not protect the pod itself from being preempted by a higher-priority pod.
</details>

## 🔗 References

- [Kubernetes Scheduler](https://kubernetes.io/docs/concepts/scheduling-eviction/kube-scheduler/): filtering, scoring and binding explained
- [Scheduling Framework](https://kubernetes.io/docs/concepts/scheduling-eviction/scheduling-framework/): the extension points and plugins behind filter and score
- [Assigning Pods to Nodes](https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/): nodeSelector, nodeName, node affinity, pod affinity and anti-affinity
- [Assign Pods to Nodes using Node Affinity](https://kubernetes.io/docs/tasks/configure-pod-container/assign-pods-nodes-using-node-affinity/): copy-ready node affinity YAML
- [Pod Topology Spread Constraints](https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/): `maxSkew`, `topologyKey`, `whenUnsatisfiable`
- [Taints and Tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/): effects, operators, built-in taints, `tolerationSeconds`
- [Resource Management for Pods and Containers](https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/): requests, limits and units
- [Pod Quality of Service Classes](https://kubernetes.io/docs/concepts/workloads/pods/pod-qos/): Guaranteed, Burstable, BestEffort rules
- [Resource Quotas](https://kubernetes.io/docs/concepts/policy/resource-quotas/): quota types, scopes and object counts
- [Limit Ranges](https://kubernetes.io/docs/concepts/policy/limit-range/): defaults, min / max and the admission behaviour
- [Configure Default Memory Requests and Limits for a Namespace](https://kubernetes.io/docs/tasks/administer-cluster/manage-resources/memory-default-namespace/): the LimitRange example to copy on the exam
- [Pod Priority and Preemption](https://kubernetes.io/docs/concepts/scheduling-eviction/pod-priority-preemption/): PriorityClass, `preemptionPolicy`, how victims are chosen
