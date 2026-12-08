# Lesson 6 · Deploying Kubernetes Applications

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %) · **Course videos:** 8
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 5](../../unit-1-cluster-setup/lesson-05-managing-security-settings/README.md) · [Next: Lesson 7](../lesson-07-using-templating-tools/README.md)

Every workload task on the exam starts here: pick the right controller, generate its YAML fast, and change only what the task asks for. The course assumes CKAD-level knowledge, so this lesson is a fast refresher plus the pieces CKA tasks like to test (DaemonSets, init containers, sidecars, autoscaling).

## 🎯 Learning objectives

- Choose between a Deployment, DaemonSet, StatefulSet and a bare Pod for a given requirement.
- Create, scale, update and roll back a Deployment with imperative commands.
- Turn a generated Deployment manifest into a DaemonSet.
- Add init containers and a native sidecar container to a pod spec.
- Configure a HorizontalPodAutoscaler and tune its scale-down behaviour.

## 📚 Notes

### 6.1 Using Deployments

A Deployment is the default way to run a stateless app. It owns a **ReplicaSet**, which keeps the requested number of pods alive. Changing the pod template (image, env, resources) creates a **new** ReplicaSet and moves pods over one batch at a time: a rolling update with no downtime. The old ReplicaSet is kept at 0 replicas so you can roll back.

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

| Strategy field | Meaning |
|---|---|
| `RollingUpdate` (default) | replace pods gradually, tuned by `maxSurge` / `maxUnavailable` (both default 25 %) |
| `Recreate` | kill all old pods, then start new ones (short outage) |

Other generators worth knowing for the same domain:

```bash
k create job once --image=busybox -- echo hi
k create cronjob tick --image=busybox --schedule="*/5 * * * *" -- date
```

### 6.2 Running Agents with DaemonSets

A DaemonSet runs **one pod per eligible node**. New nodes get a pod automatically. Typical users are node agents: `kube-proxy`, CNI pods, log shippers, monitoring exporters.

There is no `kubectl create daemonset`. The exam trick:

1. `k create deployment ds-name --image=nginx $do > ds.yaml`
2. Change `kind: Deployment` to `kind: DaemonSet`.
3. Delete `replicas`, the Deployment `strategy` block and `status`.
4. `k apply -f ds.yaml` and check with `k get pods -o wide`.

Control plane nodes carry the `node-role.kubernetes.io/control-plane:NoSchedule` taint, so a DaemonSet skips them unless the pod template has a matching toleration (taints are covered in [lesson 8](../lesson-08-managing-scheduling/README.md)).

```yaml
tolerations:
- key: node-role.kubernetes.io/control-plane
  operator: Exists
  effect: NoSchedule
```

> A DaemonSet does have its own update setting, `spec.updateStrategy` (`RollingUpdate` or `OnDelete`). It is the Deployment-style `strategy` field that is invalid.

### 6.3 Using StatefulSets

Stateless apps (web front ends) treat every request alike, so any replica can answer. Stateful apps (databases, queues) keep data and identity, so it matters **which** replica you talk to. A StatefulSet gives each pod:

| Guarantee | What you see |
|---|---|
| Stable, predictable name | `db-0`, `db-1`, `db-2` (keeps the name after rescheduling) |
| Stable DNS | `db-0.<headless-svc>.<ns>.svc.cluster.local` |
| Own storage | one PVC per pod from `volumeClaimTemplates`, re-attached to the same ordinal |
| Order | created 0 → N, scaled down and deleted N → 0, one at a time |

If you need none of these, use a Deployment: it is simpler.

Things to remember:

- A **headless Service** (`clusterIP: None`) is required and is named in `spec.serviceName`.
- `volumeClaimTemplates` need a StorageClass with a dynamic provisioner. Without one the pods stay `Pending` with "unbound immediate PersistentVolumeClaims". Provisioning is covered in [unit 4](../../unit-4-storage/README.md).
- Deleting a StatefulSet does **not** delete its PVCs, and it does not promise an ordered shutdown. Scale to 0 first, then delete.
- The docs example is a good starting point, but check the image and the `storageClassName` against your cluster (`k get storageclass`) before applying it.
- Debug loop when it does not start: `k get all` → `k describe pod web-0` (image pull error? unbound PVC?) → `k delete -f sts.yaml`, fix, apply again → `k get pvc,pv` to see one bound claim per pod.

### 6.4 The Case for Running Individual Pods

A bare pod has no controller behind it:

- if it dies or its node fails, nothing recreates it;
- there is only one instance, so no load balancing;
- no rolling update, so no zero-downtime change.

Use bare pods for testing, troubleshooting and one-off checks (`k run tmp --rm -it --image=busybox -- sh`). Use a controller for anything that has to stay up. Static pods (lesson 3) are the special case that the kubelet itself keeps alive.

### 6.5 Managing Pod Initialization

Init containers run **before** the app containers, **one at a time, in order**, and each must exit successfully. If one fails, the kubelet retries it (subject to the pod's `restartPolicy`). Use them for setup work: wait for a dependency, fetch config, prepare a shared volume, fix permissions.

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

### 6.6 Scaling Applications

Manual scaling works on Deployments, ReplicaSets and StatefulSets:

```bash
k scale deployment web --replicas=3
k scale statefulset db --replicas=0
```

`k autoscale` creates a HorizontalPodAutoscaler (HPA) for an existing workload. The HPA then owns the replica count: it writes `spec.replicas` on the Deployment, so a manual `k scale` is overridden on the next HPA cycle.

```bash
k autoscale deployment web --min=2 --max=6 --cpu-percent=60
k get hpa
```

If no CPU target is given, the HPA controller falls back to 80 % average CPU utilisation. Proof that the HPA drives the Deployment: `k get deploy web -o yaml | grep replicas` shows the value the HPA set (at least `--min`).

### 6.7 Configuring Autoscaling

The HPA is its own API resource (`autoscaling/v2`). It reads usage from the **metrics API**, so **metrics-server must be installed** (repo script: [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh)). On a kubeadm lab cluster metrics-server needs `--kubelet-insecure-tls` because kubelet serving certs are self-signed; that is a lab-only shortcut. Check it works with `k top nodes` and `k top pods -A`.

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

### 6.8 Using Sidecar Containers for Application Logging

Most pods run one container. A second container is justified when it helps the main one with a well-known pattern:

| Pattern | Job |
|---|---|
| **Sidecar** | adds a feature (log shipping, serving files, syncing config) |
| **Ambassador** | proxies the app's outbound connections |
| **Adapter** | reshapes the app's output into a standard format |

Containers in a pod share the network namespace and can share **volumes**. The usual wiring is an `emptyDir` volume: the app writes into it, the helper reads from it.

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

Tip: to get the `command` / `args` structure right, let kubectl write it: `k run t --image=busybox $do -- sh -c "echo hi > /data/f"`.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k create deployment NAME --image=IMG --replicas=N` | create a Deployment (labels everything `app=NAME`) |
| `k create deployment NAME --image=IMG $do > f.yaml` | write Deployment YAML to edit (start of a DaemonSet) |
| `k get all --selector app=NAME` | everything a Deployment created |
| `k scale deployment NAME --replicas=N` | manual scaling (also `statefulset`, `replicaset`) |
| `k set image deployment/NAME CONTAINER=IMG:TAG` | rolling update to a new image |
| `k rollout status / history / undo deployment/NAME` | watch, list and revert rollouts |
| `k apply -f f.yaml` / `k delete -f f.yaml` | create / remove what a file defines |
| `k get ds` | list DaemonSets |
| `k get pods -o wide` | show which node runs each pod |
| `k get storageclass` | which StorageClasses exist (needed for `volumeClaimTemplates`) |
| `k describe pod web-0` | events: image pull errors, unbound PVCs |
| `k get pvc,pv` | claims and volumes created for a StatefulSet |
| `k get pods` (watch `Init:0/2`) | follow init container progress |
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

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Native sidecars (init container + `restartPolicy: Always`) introduced as new in 1.29 | Use them as a normal, stable feature | Native sidecars graduated to GA in Kubernetes 1.33 |
| Cluster-wide HPA scale-down set with a `--horizontal-pod-autoscaler-downscale-delay` option | `--horizontal-pod-autoscaler-downscale-stabilization=<duration>` on kube-controller-manager (default `5m0s`), or `spec.behavior` per HPA | The `downscale-delay` flag was removed years ago; the stabilisation flag replaced it |
| `k autoscale ... --cpu-percent=80` | Still works. Newer kubectl adds `--cpu` (e.g. `--cpu=80%`) and `--memory` and marks `--cpu-percent` deprecated: check `k autoscale -h` on your version | kubectl gained memory and absolute-value targets |
| Metrics-server fixed by hand-editing its Deployment | Same fix, or run the repo's [`install-metrics-server.sh`](../../lab-setup/scripts/install-metrics-server.sh), which applies the latest release and patches the flag | Repeatable; still lab-only (use proper kubelet serving certs in production) |
| `busybox:1.28` from old docs examples | Any current `busybox` tag (repo uses `busybox:1.36`) | The 1.28 pin was a workaround for an old DNS bug |
| Docs StatefulSet example failed with an image pull error | Swap in a known image (e.g. `nginx`) and set `storageClassName` to one that exists | Docs examples can lag; always check image and StorageClass |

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
