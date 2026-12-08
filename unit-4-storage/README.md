# Unit 4 · Storage

> **Exam domain:** Storage, **10 %**. The smallest domain, and the easiest points if you practised once. · **Course:** Unit 4, lessons 11-12.

Storage on the exam means PVs, PVCs, StorageClasses and mounting them in pods. Lesson 11 does everything by hand; lesson 12 lets a provisioner create the PVs for you.

## 🎯 You are done with this unit when

- [ ] You create a PV, a PVC and a Pod that mounts it, and prove data is shared (`kubectl exec … cat`).
- [ ] You explain why a PVC is `Pending` and fix it (class, size, access mode, no matching PV).
- [ ] You demonstrate **Retain** vs **Delete** and know what `Released` means.
- [ ] You mount a ConfigMap and a Secret as files and as env vars.
- [ ] You create a PVC against a StorageClass and see a PV appear automatically.

## 📖 Lessons

| Lesson | Topics | Course lab | Extra labs |
|---|---|---|---|
| [11 · Managing Storage](lesson-11-managing-storage/README.md) | storage options, pod volumes, **PV**, **PVC**, reclaim policy, ConfigMap/Secret volumes | [Setting up storage](lesson-11-managing-storage/lesson-11-lab-setting-up-storage.md) | [Reclaim policy and access modes](lesson-11-managing-storage/extra-lab-reclaim-policy-and-access-modes.md), [ConfigMaps and Secrets](lesson-11-managing-storage/extra-lab-configmaps-and-secrets.md) |
| [12 · Auto-Provisioning Storage](lesson-12-auto-provisioning-storage/README.md) | **StorageClass**, default class, provisioners, NFS provisioner | [Using the hostPath storage provisioner](lesson-12-auto-provisioning-storage/lesson-12-lab-using-the-hostpath-storage-provisioner.md) | [NFS dynamic provisioning](lesson-12-auto-provisioning-storage/extra-lab-nfs-storage-provisioner.md) |

### Quick commands

```bash
k get pv,pvc,sc
k describe pvc <name>                          # Events explain Pending
k patch pv <pv> -p '{"spec":{"claimRef":null}}' # make a Released PV Available again
k create configmap cm --from-literal=k=v --from-file=app.conf
k create secret generic s --from-literal=password=...
```

## ⚠️ Common mistakes (unit-wide)

- `storageClassName` differing between PV and PVC (`manual` vs empty) → PVC `Pending` forever.
- hostPath data exists on **one** node; the pod landed on another and sees an empty directory.
- Expecting a PV to be reused after a `Retain` delete without clearing `claimRef`.
- Editing a Secret and expecting env vars to update. Env vars are fixed at pod start; mounted files do update.
- Requesting more storage than any PV offers.
