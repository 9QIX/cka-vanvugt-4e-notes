# Lesson 12 lab · Using a hostPath storage provisioner

> [⬅️ Lesson 12 notes](README.md)

**Task (from the course):** install a hostPath-based storage provisioner, then create a PVC and prove that the PV it binds to was created by that provisioner, not by you.

The course installs a hostPath provisioner chart from Artifact Hub that has no ARM image. This lab uses the **Rancher local-path-provisioner** instead: maintained, multi-arch, and it does the same job. It creates each volume as a directory on the node where the pod runs (under `/opt/local-path-provisioner`), which makes the result easy to see.

> Lab only. On the exam a provisioner is already installed; you only write PVCs and pods.

## 1 · Install the provisioner

On `cp1`. The URL is pinned to a release tag, so the lab gives the same result every time:

```bash
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.38/deploy/local-path-storage.yaml
kubectl -n local-path-storage rollout status deployment/local-path-provisioner --timeout=120s
```

`v0.0.38` was the latest release in December 2026. To find the current one, open the project's GitHub Releases page (`rancher/local-path-provisioner`) or run:

```bash
curl -fsSL https://api.github.com/repos/rancher/local-path-provisioner/releases/latest | grep '"tag_name"'
```

and put that tag in the URL. The project also ships a Helm chart in its repository if you prefer Helm.

## 2 · Inspect what it installed

```bash
kubectl -n local-path-storage get deploy,pods,sa
kubectl get clusterrole,clusterrolebinding | grep local-path        # RBAC so the pod can create PVs
kubectl get storageclass local-path
kubectl get storageclass local-path -o yaml | grep -E 'provisioner|reclaimPolicy|volumeBindingMode'
#   provisioner: rancher.io/local-path
#   reclaimPolicy: Delete
#   volumeBindingMode: WaitForFirstConsumer
kubectl -n local-path-storage get configmap local-path-config -o jsonpath='{.data.config\.json}'; echo
```

Write down what each of the three StorageClass fields will do before you go on.

## 3 · Create the claim (and see why it waits)

```bash
cd unit-4-storage/lesson-12-auto-provisioning-storage/manifests
kubectl get pv                                     # note what exists now
cat 06-local-path-pvc-pod.yaml                    # read it: a PVC and a pod that mounts it
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: local-claim
spec:
  storageClassName: local-path
  accessModes: ["ReadWriteOnce"]
  resources:
    requests:
      storage: 100Mi
EOF
kubectl get pvc local-claim                        # Pending
kubectl describe pvc local-claim | tail -3         # waiting for first consumer to be created before binding
```

`Pending` is correct here: with `WaitForFirstConsumer` nothing is created until a pod that uses the claim is scheduled, because the directory must be made on that pod's node.

## 4 · Add the consumer

```bash
kubectl apply -f 06-local-path-pvc-pod.yaml        # the PVC is unchanged, the pod is new
kubectl wait --for=condition=Ready pod/local-pod --timeout=120s
kubectl get pvc local-claim                        # Bound to pvc-<uuid>
```

## 5 · Verify the provisioner made the PV

```bash
PV=$(kubectl get pvc local-claim -o jsonpath='{.spec.volumeName}'); echo "$PV"
kubectl get pv "$PV" -o jsonpath='{.metadata.annotations.pv\.kubernetes\.io/provisioned-by}{"\n"}'   # rancher.io/local-path
kubectl describe pv "$PV"                         # StorageClass, Reclaim Policy, Node Affinity, Source: HostPath
kubectl exec local-pod -- cat /data/hello.txt      # hello lab 12
NODE=$(kubectl get pod local-pod -o jsonpath='{.spec.nodeName}'); echo "$NODE"
ssh "$NODE" ls /opt/local-path-provisioner/       # pvc-<uuid>_default_local-claim
```

The PV has a node affinity for that node: any later pod using this claim is scheduled there too.

## 6 · Make it the default class

```bash
kubectl get storageclass                           # if another class shows (default), remove that first:
# kubectl patch storageclass <other> -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}'
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: no-class-claim
spec:
  accessModes: ["ReadWriteOnce"]
  resources:
    requests:
      storage: 50Mi
EOF
kubectl get pvc no-class-claim -o jsonpath='{.spec.storageClassName}{"\n"}'   # local-path, filled in for you
```

## 7 · Reclaim policy Delete

```bash
kubectl delete pod local-pod
kubectl delete pvc local-claim
kubectl get pv "$PV"                               # NotFound after a few seconds
ssh "$NODE" ls /opt/local-path-provisioner/       # the directory is gone too
```

## Verify

```bash
kubectl get storageclass                           # local-path (default)
kubectl -n local-path-storage get pods             # 1/1 Running
kubectl get pvc no-class-claim                     # Pending until a pod uses it, and that is fine
```

## Troubleshooting

| Symptom | Check |
|---|---|
| PVC `Pending` and a pod already uses it | `kubectl describe pvc`; then `kubectl -n local-path-storage logs deploy/local-path-provisioner` |
| Provisioner pod `CrashLoopBackOff` | `kubectl -n local-path-storage describe pod` and `logs`. `exec format error` = image built for another CPU architecture (the problem the course hit on ARM) |
| PVC events mention a helper pod | the provisioner runs a short-lived busybox helper pod on the node to create or remove the directory; check that it can pull its image |
| Pod `Pending` with a volume node affinity conflict | the PV is tied to one node, and that node is unavailable or tainted |

## Clean up

```bash
kubectl delete pvc no-class-claim --ignore-not-found
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}'   # keep one default at most
kubectl delete -f 06-local-path-pvc-pod.yaml --ignore-not-found
# keep the provisioner for later practice, or remove it:
# kubectl delete -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.38/deploy/local-path-storage.yaml
```

## Done when

- [ ] A PVC against `local-path` was bound to a PV you never wrote, and the PV says `provisioned-by: rancher.io/local-path`.
- [ ] You can explain why the PVC was `Pending` before the pod existed.
- [ ] You found the volume's directory on the right node, and saw it removed after deleting the PVC.
- [ ] A PVC with no `storageClassName` got the default class.
