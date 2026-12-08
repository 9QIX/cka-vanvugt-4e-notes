# Extra lab · Node maintenance and `crictl`

> [⬅️ Lesson 3 notes](README.md)

Practice for everything in Lesson 3 besides static pods: node state, the runtime view and a dead kubelet.

## 1 · Cordon, drain, uncordon

```bash
kubectl create deployment spread --image=nginx --replicas=6
kubectl get pods -o wide                      # pods on both workers

kubectl cordon w1                              # node shows SchedulingDisabled
kubectl describe node w1 | grep -i taint       # node.kubernetes.io/unschedulable:NoSchedule
kubectl scale deployment spread --replicas=8   # new pods avoid w1
kubectl get pods -o wide

kubectl drain w1 --ignore-daemonsets --delete-emptydir-data   # pods leave w1
kubectl get pods -o wide                       # everything on w2

kubectl uncordon w1                            # schedulable again (pods do NOT move back by themselves)
kubectl get pods -o wide
kubectl delete deployment spread
```

Questions to answer for yourself:

1. Why did `drain` complain until you added `--ignore-daemonsets`?
2. Why did the evicted pods come back on another node, but a bare `kubectl run` pod would not?

## 2 · `crictl` (talk to the runtime when the API server is down)

On any node:

```bash
cat /etc/crictl.yaml            # runtime-endpoint: unix:///run/containerd/containerd.sock
sudo crictl ps                  # running containers
sudo crictl ps -a               # including exited
sudo crictl pods                # pod sandboxes
sudo crictl images
sudo crictl pull busybox:1.36   # pre-pull an image
sudo crictl logs <container-id>
sudo crictl inspect <container-id> | less
crictl --help
```

## 3 · Break and fix the kubelet

```bash
# on w1
sudo systemctl stop kubelet
# on cp1: wait ~1 minute
kubectl get nodes                              # w1 NotReady
kubectl describe node w1 | grep -A8 Conditions # Unknown: kubelet stopped posting node status
kubectl describe node w1 | grep -i taint       # node.kubernetes.io/unreachable
# on w1: diagnose
ps aux | grep -e '[k]ubelet' -e '[c]ontainerd' # containerd yes, kubelet no
systemctl status kubelet                       # inactive (dead); check "enabled" too
sudo journalctl -u kubelet -n 20 --no-pager
sudo systemctl enable --now kubelet
# on cp1
kubectl get nodes                              # w1 Ready again
```

Harder variant: `sudo systemctl disable --now kubelet`, reboot `w1`, and fix it so it survives the next reboot.

## 4 · Analyse node state

```bash
kubectl get nodes -o wide
kubectl describe node w1 | less               # Conditions, Capacity, Allocated resources, Events
kubectl top nodes                              # needs metrics-server (lab-setup/scripts/install-metrics-server.sh)
sudo ls -lrt /var/log                          # on the node: newest logs last
```

## Verify

```bash
kubectl get nodes                              # all Ready, none SchedulingDisabled
systemctl is-enabled kubelet                   # on each node: enabled
```

## Done when

- [ ] You can drain and uncordon a node without looking up flags.
- [ ] You can list the containers on a node while `kubectl` is unavailable.
- [ ] You fixed a stopped kubelet from the `NotReady` symptom in under 3 minutes.
