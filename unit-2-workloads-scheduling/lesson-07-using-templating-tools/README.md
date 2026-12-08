# Lesson 7 · Using Templating Tools

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %), and Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 5
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 6](../lesson-06-deploying-kubernetes-applications/README.md) · [Next: Lesson 8](../lesson-08-managing-scheduling/README.md)

The curriculum lists "use Helm and Kustomize to install cluster components" under **Cluster Architecture (25 %)** and templating tools under Workloads & Scheduling, so this short lesson pays off in two domains. Exam tasks are about installing and inspecting an application with Helm or Kustomize, not about configuring the application itself.

## 🎯 Learning objectives

- Explain why plain multi-document YAML stops scaling and what templating adds.
- Find a chart, add its repository, and install, upgrade, roll back and uninstall a Helm release.
- Override chart values with a values file or `--set`, and read back what a release uses.
- Render a chart to plain YAML with `helm template` and apply it with `kubectl`.
- Build a Kustomize base and overlay and apply it with `kubectl apply -k`.

## 📚 Notes

### 7.1 Running Applications from YAML Files

An application is usually several resources (Deployment, Service, ConfigMap, PVC...). You can put them all in one file separated by `---` and `k apply -f app.yaml`. That works, but every environment-specific value (replica count, image tag, hostnames) is hard-coded, so you end up copying and editing whole files. Helm and Kustomize both solve this by separating **generic app config** from **site-specific values**.

| Tool | Approach | Ships with |
|---|---|---|
| Plain YAML | copy and edit | kubectl |
| **Helm** | templates + values, packaged as charts, with releases and history | separate `helm` binary |
| **Kustomize** | plain YAML base + patches per environment, no templating language | built into kubectl (`-k`) |

### 7.2 The Helm Package Manager

Helm has two parts: the **`helm` client** (install it wherever you run `kubectl`; it uses your kubeconfig) and **charts**. A chart is a package: `Chart.yaml` (metadata), `values.yaml` (defaults) and `templates/` (manifests with placeholders). Charts live in local directories, HTTP chart repositories, or OCI registries.

Install the client per the [official guide](https://helm.sh/docs/intro/install/): release tarball from GitHub, the install script, or a package manager (`sudo snap install helm --classic` on Ubuntu). Pick the right CPU architecture: `uname -m` prints `x86_64` (use amd64) or `aarch64` (use arm64). On the exam `helm` is already installed.

Manual install from a release tarball (replace `VERSION` with the current release from the Helm releases page or the install guide):

```bash
uname -m                                         # x86_64 -> amd64, aarch64 -> arm64
curl -LO https://get.helm.sh/helm-VERSION-linux-amd64.tar.gz
tar xvf helm-VERSION-linux-amd64.tar.gz
sudo mv linux-amd64/helm /usr/local/bin/
helm version
```

Download it on the machine that runs `kubectl` (often the control plane in a lab). If you downloaded it on another machine, copy it over with `scp` first.

Helm has **no default repository**. Find charts on [Artifact Hub](https://artifacthub.io) and copy the repo URL from the chart page.

```bash
helm repo add podinfo https://stefanprodan.github.io/podinfo
helm repo update                      # refresh the local index (do it after adding repos)
helm repo list
helm search repo podinfo              # matches names and descriptions in added repos
helm search repo nginx --versions     # every available version of matching charts
helm search hub nginx                 # searches Artifact Hub

helm install demo podinfo/podinfo -n web --create-namespace   # RELEASE-NAME  REPO/CHART
helm install podinfo/podinfo --generate-name                  # let Helm pick the release name
helm install demo oci://ghcr.io/stefanprodan/charts/podinfo   # straight from an OCI registry

helm list -A                          # releases in all namespaces
helm status demo -n web               # the post-install notes again
helm get all demo -n web              # notes, values, manifests and hooks of the release
helm show chart podinfo/podinfo       # metadata; `helm show all` adds values and README
helm uninstall demo -n web
```

The repo name, chart name and release name are often identical (`helm install vault hashicorp/vault`): the first word is your release, the part before the slash is the repo alias you chose, the part after it is the chart.

Vocabulary: a **chart** is the package, a **release** is one installed instance of it with its own name. The same chart can be installed many times under different release names, just like many pods can run the same image.

When a release does not come up, debug it with `kubectl` as usual. A common case: a chart that creates a StatefulSet with PVCs stays `Pending` on a cluster without a default StorageClass (fixed in [unit 4](../../unit-4-storage/README.md)).

### 7.3 Creating a Template from a Helm Chart

`helm template` renders a chart to plain manifests **without touching the cluster**. Use it to:

- see what a chart would create before you install it;
- keep plain YAML in Git and deploy with `kubectl apply`, while still using the chart's parameters.

```bash
helm template my-app podinfo/podinfo --version 6.7.0 > app.yaml   # pin a chart version if asked
helm show values podinfo/podinfo > values.yaml                    # all defaults, often hundreds of lines
vim values.yaml                                                   # e.g. service.type: NodePort
helm template my-app podinfo/podinfo -f values.yaml > app.yaml
k apply -f app.yaml
```

The course does this with the Argo CD chart (`helm repo add argo https://argoproj.github.io/argo-helm`, then `helm search repo argo-cd`, `helm template my-argocd argo/argo-cd --version X`). Big charts like that are the point: you install them without having to understand or configure the app.

Resources applied this way are **not** a Helm release: `helm list` will not show them and `helm rollback` cannot touch them.

> Search the values file with `/` in vim or `grep -n` instead of scrolling. Large charts have thousands of lines.

### 7.4 Managing Applications with Helm

Every chart has a default `values.yaml`. Your overrides are merged on top. Check the chart's docs (Artifact Hub page or `helm show readme`) for the keys.

| Override | Example | Notes |
|---|---|---|
| Values file | `-f my-values.yaml` (or `--values`) | preferred: readable, repeatable, can go in Git |
| Inline | `--set replicaCount=3,service.type=NodePort` | quick, but easy to lose track of |

```bash
helm install web podinfo/podinfo -f my-values.yaml
helm get values web                   # only the user-supplied values
helm get values web --all             # merged result
helm get manifest web                 # what was actually applied
k get deploy --show-labels            # check the values took effect (labels, replicas)

helm upgrade web podinfo/podinfo -f my-values.yaml --set ui.message=hi   # change values
helm repo update && helm upgrade web podinfo/podinfo -f my-values.yaml   # move to a newer chart
helm history web
helm rollback web 1                   # back to revision 1
helm upgrade --install web podinfo/podinfo   # install if missing, upgrade if present
```

Pattern from the course: install with a feature off (`--set ingress.enabled=false`), later `helm upgrade` the same release with `--set ingress.enabled=true`. Same release, new revision.

On `helm upgrade`, pass your values again (or use `--reuse-values`). Otherwise the release falls back to chart defaults for anything you do not repeat.

```mermaid
flowchart LR
  C[Chart templates] --> R((render))
  V1[chart values.yaml] --> R
  V2["-f my-values.yaml / --set"] --> R
  R --> M[Manifests] --> K[API server]
  R --> H[(Release revision N<br/>stored as a Secret in the namespace)]
```

### 7.5 Using Kustomize

Kustomize customises plain YAML without templates. A directory holds a `kustomization.yaml` that lists `resources` and the changes to apply. It is built into kubectl:

```bash
k kustomize ./dir          # render to stdout (nothing is applied)
k apply -k ./dir           # apply
k delete -k ./dir          # delete everything it created
```

A minimal `kustomization.yaml`:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
- deployment.yaml
- service.yaml
namePrefix: test-
namespace: testing
labels:
- pairs:
    environment: testing
```

**Base and overlays.** Put the shared YAML in `base/`, then one overlay per environment that points at the base and adds only its differences:

```text
kustomize/
├── base/                 deployment.yaml, service.yaml, kustomization.yaml
└── overlays/
    ├── dev/              kustomization.yaml  (resources: [../../base], namePrefix: dev-)
    └── prod/             kustomization.yaml  (namespace, replicas, image tag)
```

This repo's working example: [`manifests/kustomize/`](manifests/kustomize/) (`overlays/prod` renames, re-namespaces, scales and retags the base without editing it).

Common fields: `resources`, `namespace`, `namePrefix` / `nameSuffix`, `labels`, `images` (change tag or name), `replicas`, `patches` (strategic-merge or JSON 6902), `configMapGenerator` / `secretGenerator`.

Check the result with `k get deploy --show-labels`: names carry the prefix and the label is applied.

> Kustomize does not create the namespace named in `namespace:`. Create it first, or add a Namespace manifest to `resources`.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `uname -m` | CPU architecture, to pick the right Helm download |
| `tar xvf helm-*.tar.gz` + `sudo mv linux-ARCH/helm /usr/local/bin/` | install the Helm binary from a release tarball |
| `sudo snap install helm --classic` | install Helm on Ubuntu with snap |
| `helm version` | check the client works |
| `helm repo add NAME URL` / `helm repo list` / `helm repo update` | manage chart repositories |
| `helm search repo TEXT [--versions]` | find charts (and versions) in added repos |
| `helm search hub TEXT` | search Artifact Hub |
| `helm install REL REPO/CHART [-n NS --create-namespace]` | install a release |
| `helm install REPO/CHART --generate-name` | install with a generated release name |
| `helm install ... --values f.yaml` / `-f f.yaml` / `--set k=v` | override chart values |
| `helm list [-A]` | installed releases |
| `helm status REL` / `helm get all REL` | release status and everything stored for it |
| `helm show chart / values / all REPO/CHART` | chart metadata, default values, everything |
| `helm show values REPO/CHART \| grep -i KEY` | find one value quickly |
| `helm template REL REPO/CHART [--version V] [-f f.yaml] > out.yaml` | render to YAML without installing |
| `helm get values REL [--all]` | user-supplied (or all) values of a release |
| `helm upgrade REL REPO/CHART --set k=v` | change values or move to a newer chart |
| `helm history REL` / `helm rollback REL N` | revisions and rollback |
| `helm uninstall REL` | remove a release (`helm delete` is an alias) |
| `k apply -f out.yaml` | apply a rendered chart with kubectl |
| `k get deploy --show-labels` | verify labels set by values or Kustomize |
| `k apply -k DIR` / `k delete -k DIR` | apply / delete a kustomization |
| `k kustomize DIR` | render a kustomization without applying |
| `k get ns` / `k get pods` / `k describe pod POD` / `k get statefulset` | check what a chart created and why a pod is `Pending` |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Helm 3.16 | Current Helm is the **4.x** line (Helm 4 shipped in November 2025). `repo`, `install`, `upgrade`, `rollback`, `template`, `list`, `uninstall` work the same way | Helm 4 changed internals (server-side apply for new installs, new plugin system, some renamed flags). Use the version the exam environment has and check `helm <cmd> -h` if a flag is rejected |
| Bitnami charts (`charts.bitnami.com/bitnami`) for practice | Practise with charts that are actively published, e.g. `podinfo`, or the HashiCorp Vault chart from the course lab | Bitnami cut back its free catalog in 2025; many images moved to a legacy repository without updates, so older charts may not pull or run |
| `commonLabels:` in `kustomization.yaml` (the course demo prints a warning) | `labels:` with `pairs:` (add `includeSelectors: true` only if you really want selectors changed) | `commonLabels` is deprecated in Kustomize v5 |
| Upgrading a release described as "helm update" | `helm upgrade REL REPO/CHART ...` | There is no `helm update` command; `helm repo update` refreshes repo indexes, `helm upgrade` changes a release |
| Helm binary downloaded from GitHub, or via snap | Either still works; the [install guide](https://helm.sh/docs/intro/install/) lists `get.helm.sh` tarballs, the install script and package managers | Pick the method from the current guide |
| `helm delete` | `helm uninstall` | `delete` is only an alias of `uninstall` |
| Charts only from HTTP repositories | Also `helm install NAME oci://registry/path/chart` and `helm pull oci://...` | OCI registry support is standard and many projects publish only there |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 7 lab: Managing applications with Helm](lesson-7-lab-managing-applications-with-helm.md) | course lab | 7 min |
| [Kustomize base and overlay](extra-lab-kustomize.md) | extra practice | 5 min |

## ⚠️ Common mistakes

- `helm install` without `-n` installs into the current namespace, then `helm list` in another namespace shows nothing. Use `helm list -A`.
- Forgetting `helm repo update` and getting an old chart version.
- Upgrading without passing the same values file, silently resetting settings.
- Installing with `helm template | kubectl apply` and then expecting `helm rollback` to work.
- Mixing up `k kustomize` (render only) and `k apply -k` (apply).
- Overlay `resources` path wrong: from `overlays/prod/` the base is `../../base`.
