# Lesson 6 lab · Running a DaemonSet

> [⬅️ Lesson 6 notes](README.md)

Run from this lesson's folder (`unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/` in the repo). Part A is the course lab. Parts B-E drill the rest of the lesson. Clean up with `kubectl delete -f <file>` after each part.

## A · Task: DaemonSet `nginx-daemon` on every worker node

Build it yourself first. There is no `kubectl create daemonset`, so generate a Deployment and convert it:

```bash
kubectl create deployment nginx-daemon --image=nginx --dry-run=client -o yaml > lab6.yaml
vim lab6.yaml
#   kind: Deployment  ->  kind: DaemonSet
#   delete: replicas, the strategy block, status
kubectl apply -f lab6.yaml
```

### Verify

```bash
kubectl get ds nginx-daemon                       # DESIRED = CURRENT = READY = number of workers
kubectl get pods -l app=nginx-daemon -o wide      # exactly one per worker, none on cp1
```

The reference answer is [`manifests/02-daemonset.yaml`](manifests/02-daemonset.yaml). Clean up: `kubectl delete ds nginx-daemon`.

**Stretch:** make it also run on the control plane by adding a toleration for `node-role.kubernetes.io/control-plane:NoSchedule` to the pod template. Check that you now get one pod per node, including `cp1`.

## B · Deployment, rollout, rollback

```bash
kubectl apply -f manifests/01-deployment.yaml
kubectl rollout status deploy/web
kubectl set image deploy/web nginx=nginx:1.27
kubectl rollout history deploy/web
kubectl rollout undo deploy/web
kubectl get rs                        # two ReplicaSets: the old one is scaled to 0, not deleted
kubectl delete -f manifests/01-deployment.yaml
```

## C · StatefulSet

```bash
kubectl apply -f manifests/03-statefulset.yaml
kubectl get pods -l app=sts-web -w                # web-sts-0 first, then web-sts-1 (Ctrl+C to stop)
kubectl exec web-sts-0 -- hostname
kubectl run dns --rm -it --image=busybox:1.36 --restart=Never -- nslookup web-sts-0.sts-headless
kubectl scale sts web-sts --replicas=0            # scale down before deleting
kubectl delete -f manifests/03-statefulset.yaml
```

## D · Init container

```bash
kubectl apply -f manifests/04-init-container.yaml
kubectl get pod init-demo -w                      # Init:0/1 -> PodInitializing -> Running
kubectl exec init-demo -- cat /usr/share/nginx/html/index.html
kubectl delete -f manifests/04-init-container.yaml
```

## E · Native sidecar

```bash
kubectl apply -f manifests/05-sidecar-native.yaml
kubectl get pod sidecar-demo                      # READY 2/2: app + sidecar
kubectl logs sidecar-demo -c log-shipper --tail=5
kubectl delete -f manifests/05-sidecar-native.yaml
```

## Done when

- [ ] You can turn a generated Deployment into a DaemonSet in under 60 seconds.
- [ ] `nginx-daemon` ran exactly one pod on each worker, and you know why `cp1` was skipped.
- [ ] You rolled back a bad image without looking up the command.
- [ ] You can explain why `web-sts-0` keeps its name and a Deployment pod does not.
