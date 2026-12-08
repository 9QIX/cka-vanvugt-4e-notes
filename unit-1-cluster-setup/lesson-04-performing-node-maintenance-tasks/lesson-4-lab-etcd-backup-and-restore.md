# Lesson 4 lab · etcd backup and restore

> [⬅️ Lesson 4 notes](README.md)

**Task (course lab):** back up etcd, delete some resources (pods, deployments, anything), restore the backup, and prove the resources are back.

> Run everything on the control plane (`cp1`). First time only: `sudo bash lab-setup/scripts/install-etcd-tools.sh` from the repo root (the exam has the tools installed already).

## 1 · Create something to lose

```bash
kubectl create namespace etcd-lab
kubectl -n etcd-lab create deployment keepme --image=nginx --replicas=2
kubectl run lonely --image=nginx              # a bare pod in default
kubectl -n etcd-lab get deploy,pods && kubectl get pod lonely
```

## 2 · Back up

Read the endpoint and certificate paths from the manifest first:

```bash
sudo grep -E 'listen-client|cert-file|key-file|trusted-ca' /etc/kubernetes/manifests/etcd.yaml
```

```bash
sudo etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save /opt/etcd-backup.db

sudo etcdutl snapshot status /opt/etcd-backup.db --write-out=table   # sanity check
sudo cp /opt/etcd-backup.db /opt/etcd-backup.db.copy                 # a backup of the backup
```

## 3 · Destroy

```bash
kubectl delete namespace etcd-lab
kubectl delete pod lonely
kubectl get ns | grep etcd-lab || echo "gone"
```

## 4 · Restore into a new directory

```bash
sudo etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore
sudo ls /var/lib/etcd-restore                 # "member" directory
```

## 5 · Point etcd at the restored data

```bash
sudo cp /etc/kubernetes/manifests/etcd.yaml /root/etcd.yaml.bak     # always keep a copy
sudo vi /etc/kubernetes/manifests/etcd.yaml
#   volumes:
#   - hostPath:
#       path: /var/lib/etcd-restore      # <- was /var/lib/etcd
#       type: DirectoryOrCreate
#     name: etcd-data
```

The kubelet notices the change and recreates etcd. Wait 1-2 minutes; `kubectl` will fail briefly.

```bash
sudo crictl ps | grep etcd           # container restarted
kubectl get nodes                    # API is back
```

## 6 · Prove it

```bash
kubectl -n etcd-lab get deploy,pods  # the namespace and deployment are back
kubectl get pod lonely               # the bare pod is back
```

Clean up: `kubectl delete ns etcd-lab && kubectl delete pod lonely`.

## Variant: the course's method (stop the control plane, swap the directory)

Do it a second time this way, so you know both:

```bash
cd /etc/kubernetes/manifests
sudo mv *.yaml ..                    # all static pods stop
sudo crictl ps                       # repeat until etcd and kube-apiserver are gone
# move the data dir etcd.yaml currently uses out of the way (after part 5 that is /var/lib/etcd-restore;
# on a fresh cluster it would be /var/lib/etcd, then restore to /var/lib/etcd)
sudo mv /var/lib/etcd-restore /var/lib/etcd-restore.old
sudo etcdutl snapshot restore /opt/etcd-backup.db --data-dir /var/lib/etcd-restore
sudo mv ../*.yaml .                  # control plane starts on the restored data
sudo crictl ps && kubectl get all -A
```

## If it goes wrong

| Symptom | Likely cause |
|---|---|
| `connection refused` on 6443 for > 3 min | typo in `etcd.yaml`; `sudo crictl ps -a`, `sudo journalctl -u kubelet -n 50`; restore `/root/etcd.yaml.bak` |
| Resources not back | the volume still points to the old `/var/lib/etcd` |
| `snapshot save` TLS errors | wrong cert paths; read them from `/etc/kubernetes/manifests/etcd.yaml` |
| `restore` says the data dir exists | pick a new directory or move the old one away |
| API works but objects look stale or controllers act oddly | restart the other control-plane pods: move their manifests out and back |

## Verify

```bash
kubectl get nodes                          # all Ready
kubectl -n kube-system get pods            # etcd and kube-apiserver Running
```

## Done when

- [ ] Whole backup + destroy + restore + verify cycle in under 7 minutes, docs allowed.
- [ ] You can find cert paths from the etcd manifest without help.
- [ ] You have done both restore methods once.
