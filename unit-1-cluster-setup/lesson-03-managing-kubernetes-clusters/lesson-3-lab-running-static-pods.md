# Lesson 3 lab · Static pod on a worker

> [⬅️ Lesson 3 notes](README.md)

**Task (course lab):** on node `w1`, run a static pod named `mypod` using the `nginx` image and no further configuration. Use the appropriate tools to verify that it started.

## Steps

1. Generate the YAML where `kubectl` works (`cp1`), so you do not have to type it:

```bash
kubectl run mypod --image=nginx --dry-run=client -o yaml
```

2. Put it in the static pod directory **on `w1`**:

```bash
ssh w1                                         # or: vagrant ssh w1
grep staticPodPath /var/lib/kubelet/config.yaml   # /etc/kubernetes/manifests on kubeadm nodes
sudo tee /etc/kubernetes/manifests/mypod.yaml >/dev/null <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: mypod
spec:
  containers:
  - name: nginx
    image: nginx
EOF
```

(The same manifest is in [`manifests/static-pod-mypod.yaml`](manifests/static-pod-mypod.yaml). Pasting the `--dry-run` output with `sudo vi` works too; the extra empty fields do no harm.)

## Verify

```bash
# on w1: the runtime sees it, even if the API server were down
sudo crictl pods --name mypod
sudo crictl ps | grep nginx

# on cp1: a read-only "mirror pod" appears, suffixed with the node name
kubectl get pod -o wide        # mypod-w1   Running   ...   w1
```

## Understand it

- The kubelet watches `staticPodPath` and starts whatever manifests it finds there.
- You **cannot** delete a static pod with `kubectl delete`; the kubelet recreates the mirror pod. Delete the file instead.

```bash
kubectl delete pod mypod-w1 && kubectl get pod   # comes straight back
sudo rm /etc/kubernetes/manifests/mypod.yaml     # on w1: now it really goes
```

## Done when

- [ ] `mypod-w1` shows `Running` on `w1` in `kubectl get pod -o wide`, and `crictl` on `w1` shows the container.
- [ ] You can do it in under 3 minutes from a blank terminal.
- [ ] You can say where the control-plane static pod manifests are and why editing them restarts the component.
