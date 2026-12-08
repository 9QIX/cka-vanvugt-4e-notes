# Lesson 8 · Managing Scheduling

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %) · **Course videos:** 7
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 7](../lesson-07-using-templating-tools/README.md) · [Next: Lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md)

Scheduling tasks are quick points on the exam (label a node, add a toleration, set a quota) and scheduling knowledge is half of every "why is this pod `Pending`?" troubleshooting task. Know which knob does what and where it lives: on the pod, on the node, or on the namespace.

## 🎯 Learning objectives

- Describe how kube-scheduler filters, scores and binds a pod, and what happens after binding.
- Steer pods to nodes with `nodeSelector`, `nodeName` and node affinity.
- Keep pods together or apart with pod affinity and anti-affinity.
- Taint nodes and add matching tolerations, then remove the taint.
- Set requests and limits, a namespace ResourceQuota and a LimitRange, and explain how they interact.
- Use PriorityClasses to order scheduling and control preemption.

## 📚 Notes

### 8.1 Exploring the Scheduling Process

kube-scheduler watches the API server for pods with no `spec.nodeName` and picks a node for each one:

1. **Filter**: drop nodes that cannot run the pod (not enough allocatable CPU/memory, `nodeSelector` or required affinity not met, untolerated taints, node cordoned, ports in use...). What remains are the *feasible* nodes.
2. **Score**: rank feasible nodes (preferred affinity, spreading, resource balance).
3. **Bind**: tell the API server "pod X goes to node Y". The scheduler's job ends here.

If no node passes the filter, the pod stays **`Pending`** and gets a `FailedScheduling` event that lists why each node was rejected.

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

### 8.2 Setting Node Preferences

| Field | How it works | Use it when |
|---|---|---|
| `nodeSelector` | pod runs only on nodes that have **all** the listed labels | simple "must run on an SSD node" rules |
| `nodeName` | pod is placed on that node directly, **the scheduler is skipped** | almost never; if the node is gone the pod never runs |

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

Classic pattern: a cache Deployment with required anti-affinity against itself (one per node), and a web Deployment with anti-affinity against itself **plus** affinity to the cache, so each node gets one cache and one web pod. With 2 workers and 3 replicas, the third replica stays `Pending`. That is the rule working, not a bug.

> `topologySpreadConstraints` is the newer, more flexible way to spread replicas evenly across nodes or zones. Worth one read of the docs page.

### 8.4 Taints and Tolerations

Not a separate video in the course (it is listed in the objectives and drilled in the lesson lab), but a frequent exam task.

A **taint** on a node repels pods. A **toleration** on a pod lets it ignore a matching taint. A toleration only *permits* placement on the tainted node, it does not attract the pod there: combine it with a `nodeSelector` or affinity if the pod must land there.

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

### 8.5 Configuring Resource Limits and Requests

| Setting | Used by | Effect |
|---|---|---|
| `requests` | scheduler | node must have this much *unreserved* allocatable capacity; otherwise `Insufficient cpu/memory` and `Pending` |
| `limits` | kubelet / kernel | CPU over the limit is **throttled**; memory over the limit is **OOMKilled** |

Units: CPU in cores or millicores (`250m` = a quarter core), memory in bytes with binary suffixes (`128Mi`, `1Gi`).

```bash
k set resources deployment web --requests=cpu=100m,memory=64Mi --limits=cpu=200m,memory=128Mi
```

Two namespace-level objects control resources, and the exam likes to test the difference:

| Object | Scope | Answers the question |
|---|---|---|
| **ResourceQuota** | total for the whole namespace | "all apps in this namespace together may use at most 1 GiB" |
| **LimitRange** | per container (or pod) in the namespace | "each container gets 128Mi unless it says otherwise, and never more than 256Mi" |

### 8.6 Setting Namespace Quota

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

### 8.7 Configuring LimitRange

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

### 8.8 Configuring Pod Priorities

By default all pods are equal. A **PriorityClass** gives pods a number: higher means scheduled first and, when the cluster is full, allowed to **preempt** (evict) lower-priority pods.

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
| `k run POD --image=nginx $do > pod.yaml` | pod skeleton to add tolerations, priorityClassName... |
| `k create namespace NS` | namespace for quota / LimitRange demos |
| `k create quota NAME --hard=pods=3,cpu=100m,memory=500Mi -n NS` | create a ResourceQuota (`-h` for examples) |
| `k describe namespace NS` | quotas and LimitRanges with used vs hard |
| `k get quota -n NS` / `k describe quota NAME -n NS` / `k edit quota NAME -n NS` | inspect and change a quota |
| `k describe rs -n NS` | quota rejections show up on the ReplicaSet |
| `k set resources deploy NAME --requests=cpu=..,memory=.. --limits=cpu=..,memory=..` | set requests/limits (`-h` for examples) |
| `k scale deploy NAME --replicas=N -n NS` | make the ReplicaSet retry after a quota change |
| `k explain limitrange.spec.limits` | LimitRange fields |
| `k apply -f limitrange.yaml` + `k run POD --image=nginx -n NS` + `k describe pod POD -n NS` | see LimitRange defaults injected |
| `k create priorityclass NAME --value=N --description=".." [--preemption-policy=Never] [--global-default=true]` | create a PriorityClass |
| `k get priorityclass` | list classes, including the built-in system ones |
| `k edit deploy NAME` | add `priorityClassName` under `spec.template.spec` |
| `k get pod POD -o yaml \| grep -i -B2 priority` | check the priority a pod got |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Node affinity example keyed on an old `e2e-az-name` style zone label | Use the well-known labels `topology.kubernetes.io/zone` and `topology.kubernetes.io/region` | The old `failure-domain.beta.kubernetes.io/*` and test labels are deprecated; current docs and cloud providers set the `topology.kubernetes.io/*` labels |
| Changing a pod's requests/limits means recreating the pod | On current versions you can resize CPU and memory of a running pod in place (`k patch pod ... --subresource resize`). Controllers still roll out new pods when you edit the template | In-place pod resize graduated to GA (1.35). Read the "Resize CPU and Memory Resources" docs page once |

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
