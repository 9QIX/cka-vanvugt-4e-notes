# Lesson 7 lab · Managing applications with Helm

> [⬅️ Lesson 7 notes](README.md)

**Prerequisite:** `helm` on the control plane ([install guide](https://helm.sh/docs/intro/install/), or `sudo snap install helm --classic` on Ubuntu). Check with `helm version`. On the exam it is already installed.

## Part 1 · Task: install the HashiCorp Vault application with Helm

Try it first with only Artifact Hub and `helm -h`. Then follow the steps.

### Step-by-step solution

```bash
# 1. Find the chart: search "vault" on https://artifacthub.io and pick the official HashiCorp "vault" chart.
#    Its install section gives the repo URL. From the CLI:
helm search hub vault | head

# 2. Add the repo and refresh the index
helm repo add hashicorp https://helm.releases.hashicorp.com
helm repo update
helm search repo hashicorp/vault

# 3. Install it (release name "my-vault", chart "hashicorp/vault")
helm install my-vault hashicorp/vault

# 4. Check what Helm and Kubernetes report
helm list
helm status my-vault
kubectl get ns                       # no new namespace: it went into the current one
kubectl get pods                     # my-vault-agent-injector-... Running, my-vault-0 Pending
kubectl get statefulset              # the server is a StatefulSet
kubectl describe pod my-vault-0      # Events: pod has unbound immediate PersistentVolumeClaims
```

### Why `my-vault-0` is Pending

The default Vault server is a StatefulSet that asks for a PVC. A fresh kubeadm cluster has no StorageClass with a provisioner, so the claim never binds. This is expected for this lesson: installing the app is the task. Two ways to see it run:

```bash
# a) dev mode: in-memory storage, no PVC (good enough for this lab)
helm uninstall my-vault
helm install my-vault hashicorp/vault -n vault --create-namespace --set server.dev.enabled=true
kubectl -n vault get pods            # my-vault-0 becomes 1/1 Running

# b) come back after unit 4 (dynamic provisioning) and install with the defaults again
```

### Verify

- [ ] `helm list -A` shows the `my-vault` release as `deployed`.
- [ ] You can explain from `kubectl describe` why the default install stays `Pending`.

Clean up:

```bash
helm uninstall my-vault -n vault; kubectl delete namespace vault
helm uninstall my-vault 2>/dev/null; kubectl delete pvc data-my-vault-0 --ignore-not-found   # the claim the StatefulSet left behind
```

## Part 2 · Full release lifecycle: install, inspect, upgrade, roll back, uninstall

```bash
helm repo add podinfo https://stefanprodan.github.io/podinfo
helm repo update
helm search repo podinfo
helm show values podinfo/podinfo | head -40

# Render without installing: what would Helm create?
helm template demo podinfo/podinfo --set replicaCount=2 | less

helm install demo podinfo/podinfo -n helm-lab --create-namespace --set replicaCount=2
helm list -n helm-lab
kubectl -n helm-lab get deploy,pods

helm upgrade demo podinfo/podinfo -n helm-lab --set replicaCount=3
helm history demo -n helm-lab
helm rollback demo 1 -n helm-lab
kubectl -n helm-lab get pods                    # back to 2 replicas

helm get values demo -n helm-lab
helm uninstall demo -n helm-lab
kubectl delete namespace helm-lab
```

## Part 3 · Values from a file, and rendering to plain YAML

```bash
cat > /tmp/podinfo-values.yaml <<'EOF'
replicaCount: 2
ui:
  message: "hello from values.yaml"
EOF
helm install demo2 podinfo/podinfo -n helm-lab --create-namespace -f /tmp/podinfo-values.yaml
helm get values demo2 -n helm-lab               # only what you supplied
helm get values demo2 -n helm-lab --all | grep -i replica
helm uninstall demo2 -n helm-lab

# Same chart, deployed as plain YAML instead of a release
helm template demo3 podinfo/podinfo -n helm-lab -f /tmp/podinfo-values.yaml > /tmp/podinfo.yaml
kubectl apply -n helm-lab -f /tmp/podinfo.yaml
helm list -n helm-lab                           # empty: this is not a Helm release
kubectl delete -n helm-lab -f /tmp/podinfo.yaml; kubectl delete namespace helm-lab
```

## Done when

- [ ] You installed Vault from a repo you found yourself and diagnosed the `Pending` pod.
- [ ] You can find a chart, install it with an override, upgrade it, and roll back, with no notes.
- [ ] You know `helm template` and `helm show values` exist for when the task says "what would this chart deploy".
