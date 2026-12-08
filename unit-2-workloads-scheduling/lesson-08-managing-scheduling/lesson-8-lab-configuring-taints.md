# Lesson 8 lab · Configuring taints

> [⬅️ Lesson 8 notes](README.md)

Run from this lesson's folder (`unit-2-workloads-scheduling/lesson-08-managing-scheduling/` in the repo). Part 1 is the course lab. Parts 2 and 3 drill selectors, affinity and `Pending` pods.

## Part 1 · Task: taint `w2` so that only pods tolerating "HDD storage" can be scheduled there, verify it works, then remove the taint

Try it first with only the docs (search "taints and tolerations"). Then follow the steps.

### Step-by-step solution

```bash
# 1. Start clean: no leftover taints on w2 (or look under spec.taints in: kubectl edit node w2)
kubectl describe node w2 | grep -i taints          # expect <none>

# 2. Taint the node
kubectl taint nodes w2 storage=hdd:NoSchedule
kubectl describe node w2 | grep -i taints          # storage=hdd:NoSchedule

# 3. Generate a pod and add the toleration
kubectl run lab8pod --image=nginx --dry-run=client -o yaml > lab8pod.yaml
vim lab8pod.yaml
```

Add under `spec:` (same level as `containers:`):

```yaml
  tolerations:
  - key: storage
    operator: Equal          # "Equal", not "Equals"
    value: hdd
    effect: NoSchedule
```

```bash
# 4. Run it and check placement
kubectl apply -f lab8pod.yaml
kubectl get pod lab8pod -o wide                    # may land on w2 or w1: a toleration permits, it does not attract
```

### Verify the taint really works

Prove both sides with the repo's pod pair and a filler Deployment:

```bash
kubectl apply -f manifests/08-taints-tolerations.yaml
kubectl get pods -o wide
#  plain    -> w1   (no toleration: it can never land on w2)
#  tolerant -> w2   (toleration permits it, nodeSelector pins it)

kubectl create deployment filler --image=nginx --replicas=6
kubectl get pods -l app=filler -o wide            # all on w1, none on w2
```

### Remove the taint and clean up

```bash
kubectl taint nodes w2 storage=hdd:NoSchedule-     # trailing minus. Leaving it behind poisons later labs
kubectl describe node w2 | grep -i taints          # <none> again
kubectl delete -f lab8pod.yaml -f manifests/08-taints-tolerations.yaml
kubectl delete deployment filler
```

### The three taint effects

| Effect | New pods without toleration | Pods already running |
|---|---|---|
| `NoSchedule` | not scheduled | stay |
| `PreferNoSchedule` | avoided if possible | stay |
| `NoExecute` | not scheduled | **evicted** |

## Part 2 · nodeSelector and node affinity

```bash
kubectl label node w1 disk=ssd
kubectl apply -f manifests/07-node-selector-affinity.yaml
kubectl get pods -o wide
#  on-ssd, affinity-demo -> w1
#  spread (2 replicas)   -> one on w1, one on w2 (anti-affinity)

kubectl scale deployment spread --replicas=3
kubectl get pods -l app=spread -o wide            # third replica Pending: only 2 nodes can satisfy "required"
kubectl describe pod -l app=spread | grep -A3 Events

kubectl delete -f manifests/07-node-selector-affinity.yaml
kubectl label node w1 disk-
```

## Part 3 · Why is my pod Pending?

```bash
kubectl describe pod <name>        # read "Events": 0/3 nodes are available: ...
```

Typical reasons: untolerated taint, `nodeSelector` with no matching label, insufficient CPU/memory, unbound PVC.

Make one on purpose: a `nodeSelector` that only a cordoned node satisfies.

```bash
kubectl label node w2 disktype=ssd
kubectl cordon w2
cat <<'EOF' | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: selector-pod
spec:
  nodeSelector:
    disktype: ssd
  containers:
  - name: nginx
    image: nginx
EOF
kubectl get pod selector-pod                       # Pending
kubectl describe pod selector-pod | grep -A5 Events
#  untolerated taint (cp1), unschedulable (w2), didn't match node affinity/selector (w1)
kubectl uncordon w2
kubectl get pod selector-pod -o wide               # Running on w2 within seconds
kubectl delete pod selector-pod; kubectl label node w2 disktype-
```

## Done when

- [ ] Taint added, tolerating pod written from scratch, tested, taint **removed**, in under 5 minutes.
- [ ] You can read a `FailedScheduling` event and name the cause.
