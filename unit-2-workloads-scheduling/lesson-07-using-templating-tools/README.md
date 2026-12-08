# Lesson 7 · Using Templating Tools

> **Unit 2** · **Exam domain:** Workloads & Scheduling (15 %), and Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 5
> [⬅️ Unit 2](../README.md) · [Previous: Lesson 6](../lesson-06-deploying-kubernetes-applications/README.md) · [Next: Lesson 8](../lesson-08-managing-scheduling/README.md)

The curriculum lists "use Helm and Kustomize to install cluster components" under **Cluster Architecture (25 %)** and templating tools under Workloads & Scheduling, so this short lesson pays off in two domains. Exam tasks are about installing and inspecting an application with Helm or Kustomize, not about configuring the application itself.

## 🧭 Context: where this lesson fits

- **Problem it solves:** a real application is ten or a hundred objects, and every environment (dev, test, prod, your cluster, my cluster) needs slightly different values. Copying and hand-editing YAML does not scale. Helm and Kustomize separate the generic part from the site-specific part.
- **Builds on:** the workload objects from [Lesson 6](../lesson-06-deploying-kubernetes-applications/README.md). Both tools only produce ordinary Kubernetes manifests; what lands in the cluster is the same Deployments, Services and StatefulSets you already know.
- **Leads to:** many cluster add-ons in later lessons are installed this way (an ingress or Gateway controller in [Lesson 9](../../unit-3-networking/lesson-09-managing-application-access/README.md), a storage provisioner in [Lesson 12](../../unit-4-storage/lesson-12-auto-provisioning-storage/README.md)). When a chart's pods misbehave you debug them with the normal tools from [Lesson 13](../../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md).
- **On the exam:** "add this repo and install chart X as release Y in namespace Z", "install with value A set to B", "upgrade the release" or "roll back", "render the chart to a file", "apply the overlay in directory D". You never need to understand what the installed app does.

```mermaid
flowchart LR
  subgraph IN["What you maintain"]
    Y["plain YAML files"]
    HC["Helm chart<br/>templates + values"]
    KB["Kustomize base<br/>+ overlay"]
  end
  Y -->|"k apply -f"| API[API server]
  HC -->|"helm install / upgrade<br/>(render + apply + record release)"| API
  HC -->|"helm template<br/>(render only)"| OUT["plain manifests"]
  KB -->|"k apply -k"| API
  KB -->|"k kustomize<br/>(render only)"| OUT
  OUT -->|"k apply -f"| API
```

## 🎯 Learning objectives

- Explain why plain multi-document YAML stops scaling and what templating adds.
- Find a chart, add its repository, and install, upgrade, roll back and uninstall a Helm release.
- Override chart values with a values file or `--set`, and read back what a release uses.
- Render a chart to plain YAML with `helm template` and apply it with `kubectl`.
- Build a Kustomize base and overlay and apply it with `kubectl apply -k`.

## 📚 Notes

### 7.1 Running Applications from YAML Files

An application is usually several resources (Deployment, Service, ConfigMap, PVC...). You can put them all in one file separated by `---` and `k apply -f app.yaml`. That works, but every environment-specific value (replica count, image tag, hostnames) is hard-coded, so you end up copying and editing whole files. Helm and Kustomize both solve this by separating **generic app config** from **site-specific values**.

**Why copy-and-edit hurts.** Each copy drifts. When the upstream app releases a new version, you must re-apply your edits to every copy by hand. Nobody can easily see which lines in `prod.yaml` differ from `dev.yaml` on purpose and which differ by accident. Both tools fix this by keeping **one** generic definition and recording **only the differences** per site.

```mermaid
flowchart TB
  G["generic app definition<br/>(written once)"] --> T{"combine"}
  D1["dev differences:<br/>1 replica, tag latest"] --> T
  D2["prod differences:<br/>3 replicas, tag 1.27"] --> T
  T --> M1["dev manifests"]
  T --> M2["prod manifests"]
```

| Tool | Approach | Ships with |
|---|---|---|
| Plain YAML | copy and edit | kubectl |
| **Helm** | templates + values, packaged as charts, with releases and history | separate `helm` binary |
| **Kustomize** | plain YAML base + patches per environment, no templating language | built into kubectl (`-k`) |

| Question | Helm | Kustomize |
|---|---|---|
| How are differences expressed? | values fill placeholders in templates | patches and transformers change real YAML |
| Who usually writes it? | the software vendor publishes a chart | you, on top of YAML you control or pull from Git |
| Does the cluster remember the install? | yes: a **release** with revisions | no: objects are just applied |
| Rollback | `helm rollback` | re-apply an older commit from Git |
| Extra binary | yes | no, `kubectl -k` |

### 7.2 The Helm Package Manager

**What it is.** Helm is a package manager for Kubernetes, comparable to `apt` or `dnf` for Linux. It is an ecosystem project rather than part of Kubernetes itself, but it became the standard way to distribute apps, which is why the CKA includes it.

Helm has two parts: the **`helm` client** (install it wherever you run `kubectl`; it uses your kubeconfig) and **charts**. A chart is a package: `Chart.yaml` (metadata), `values.yaml` (defaults) and `templates/` (manifests with placeholders). Charts live in local directories, HTTP chart repositories, or OCI registries.

**The five Helm concepts:**

| Concept | What it is | Analogy |
|---|---|---|
| **Chart** | a package: templates, default values, metadata | a `.deb` / `.rpm` file |
| **Repository** | a place that serves charts (an HTTP index, or an OCI registry) | an apt repo |
| **Values** | the settings that fill the templates (`values.yaml` + your overrides) | configuration answers |
| **Release** | one installed instance of a chart, with a name you choose, in one namespace | an installed program |
| **Revision** | a numbered version of a release; every install, upgrade or rollback adds one | package history |

```mermaid
flowchart LR
  R["repository<br/>(HTTP index or OCI)"] -->|"helm repo add<br/>helm search repo"| C["chart<br/>Chart.yaml, values.yaml,<br/>templates/"]
  C -->|"helm install demo"| R1["release demo<br/>revision 1"]
  C -->|"helm install demo2"| R2["release demo2<br/>revision 1"]
  R1 -->|"helm upgrade"| R1b["release demo<br/>revision 2"]
```

**How it works.** Helm has no server component in the cluster (Helm 2 used one called Tiller; it was dropped in Helm 3). The `helm` client renders the templates on your machine, sends the resulting objects to the API server with *your* kubeconfig credentials (so your RBAC rights apply), and records the release as a Secret in the release's namespace. That Secret is how `helm list`, `helm history` and `helm rollback` know what was installed.

```mermaid
sequenceDiagram
  participant U as helm client
  participant R as chart repository
  participant A as API server
  U->>R: download chart (cached locally)
  U->>U: merge values, render templates
  U->>A: create objects (your kubeconfig and RBAC)
  U->>A: store release record as a Secret
  A-->>U: release deployed, show NOTES
```

**A chart on disk** (create one with `helm create mychart` to look around):

```text
mychart/
├── Chart.yaml        name, chart version, appVersion
├── values.yaml       default values
├── charts/           dependency charts
└── templates/        deployment.yaml, service.yaml, NOTES.txt ...
```

A template line looks like `replicas: {{ .Values.replicaCount }}` or `name: {{ .Release.Name }}-web`. You will not write templates on the exam, but recognising that `.Values.x.y` maps to the `x: y:` path in `values.yaml` tells you which key to override.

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

> 💡 `helm status` and the install output print the chart's NOTES: often the exact commands to reach or log in to the app. Read them before you start guessing.

### 7.3 Creating a Template from a Helm Chart

`helm template` renders a chart to plain manifests **without touching the cluster**. Use it to:

- see what a chart would create before you install it;
- keep plain YAML in Git and deploy with `kubectl apply`, while still using the chart's parameters.

```mermaid
flowchart LR
  CH[chart] --> RN["render with values"]
  VA["values file"] --> RN
  RN -->|"helm template"| F["app.yaml on disk"] -->|"k apply -f"| API1[API server]
  RN -->|"helm install"| API2[API server]
  API2 --> REL["release Secret:<br/>history, rollback"]
```

```bash
helm template my-app podinfo/podinfo --version 6.7.0 > app.yaml   # pin a chart version if asked
helm show values podinfo/podinfo > values.yaml                    # all defaults, often hundreds of lines
vim values.yaml                                                   # e.g. service.type: NodePort
helm template my-app podinfo/podinfo -f values.yaml > app.yaml
k apply -f app.yaml
```

What this proves: `app.yaml` contains ordinary Deployments and Services with your values filled in. Nothing reached the cluster until the `k apply`.

The course does this with the Argo CD chart (`helm repo add argo https://argoproj.github.io/argo-helm`, then `helm search repo argo-cd`, `helm template my-argocd argo/argo-cd --version X`). Big charts like that are the point: you install them without having to understand or configure the app.

Resources applied this way are **not** a Helm release: `helm list` will not show them and `helm rollback` cannot touch them.

| | `helm install` | `helm template` + `k apply` |
|---|---|---|
| Touches the cluster | yes | only when you apply |
| Release record, history, rollback | yes | no |
| Output reviewable and storable in Git | via `helm get manifest` | yes, it is a file |
| Chart hooks (pre-install jobs etc.) | run at the right moment | rendered as ordinary objects that kubectl applies at once (or left out with `--no-hooks`) |

> Search the values file with `/` in vim or `grep -n` instead of scrolling. Large charts have thousands of lines.

### 7.4 Managing Applications with Helm

Every chart has a default `values.yaml`. Your overrides are merged on top. Check the chart's docs (Artifact Hub page or `helm show readme`) for the keys.

| Override | Example | Notes |
|---|---|---|
| Values file | `-f my-values.yaml` (or `--values`) | preferred: readable, repeatable, can go in Git |
| Inline | `--set replicaCount=3,service.type=NodePort` | quick, but easy to lose track of |

**Precedence (lowest to highest):** the chart's `values.yaml`, then each `-f` file in the order given (later files win), then `--set` values. Only the keys you mention change; everything else keeps the chart default. Nested keys use dots: `--set service.type=NodePort` matches

```yaml
service:
  type: NodePort
```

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

**What you can upgrade.** A release is "this chart version + these values". `helm upgrade` can change either: new values with the same chart, a newer chart version (after `helm repo update`), or both.

```mermaid
flowchart LR
  C[Chart templates] --> R((render))
  V1[chart values.yaml] --> R
  V2["-f my-values.yaml / --set"] --> R
  R --> M[Manifests] --> K[API server]
  R --> H[(Release revision N<br/>stored as a Secret in the namespace)]
```

**Revision history.** Every install, upgrade and rollback writes a new revision (one Secret per revision, named like `sh.helm.release.v1.web.v3`). A rollback does not rewind the counter: it copies an old revision forward as a new one. Helm keeps a limited number of revisions per release (`--history-max`, default 10 on upgrade).

```mermaid
stateDiagram-v2
  [*] --> Rev1: helm install web
  Rev1 --> Rev2: helm upgrade (new values)
  Rev2 --> Rev3: helm upgrade (new chart version)
  Rev3 --> Rev4: helm rollback web 1 (copy of Rev1)
  Rev4 --> [*]: helm uninstall web
```

```bash
k get secrets -n web -l owner=helm      # the stored release revisions
```

> 💡 `helm list` is namespaced, like `kubectl get`. If a task says the release is in namespace `x`, every `helm` command for it needs `-n x`.

### 7.5 Using Kustomize

**What it is.** Kustomize customises plain YAML without templates. A directory holds a `kustomization.yaml` that lists `resources` and the changes to apply. It is built into kubectl:

```bash
k kustomize ./dir          # render to stdout (nothing is applied)
k apply -k ./dir           # apply
k delete -k ./dir          # delete everything it created
```

**Why it exists.** Often you do not own the YAML: it comes from a vendor or from another team's Git repository and changes with every release. Editing it means repeating your edits every time it changes. Kustomize leaves the source files untouched and describes your changes *on top* of them, so you can pull new upstream YAML and your customisation still applies. Every file stays valid Kubernetes YAML; there is no template language to learn.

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

What this proves: after `k apply -k .`, `k get deploy,svc -n testing --show-labels` shows `test-` names and the `environment=testing` label, though neither source file mentions them.

**Base and overlays.** Put the shared YAML in `base/`, then one overlay per environment that points at the base and adds only its differences:

```text
kustomize/
├── base/                 deployment.yaml, service.yaml, kustomization.yaml
└── overlays/
    ├── dev/              kustomization.yaml  (resources: [../../base], namePrefix: dev-)
    └── prod/             kustomization.yaml  (namespace, replicas, image tag)
```

```mermaid
flowchart TB
  B["base/<br/>deployment.yaml, service.yaml"] --> DEV["overlays/dev<br/>namePrefix dev-, 1 replica"]
  B --> STG["overlays/staging<br/>namespace staging"]
  B --> PRD["overlays/prod<br/>namespace, 3 replicas, tag 1.27"]
  DEV -->|"k apply -k overlays/dev"| C1[dev cluster or namespace]
  PRD -->|"k apply -k overlays/prod"| C2[prod cluster or namespace]
```

This repo's working example: [`manifests/kustomize/`](manifests/kustomize/) (`overlays/prod` renames, re-namespaces, scales and retags the base without editing it).

**How a build works.** `k kustomize` reads the `resources` (files or other kustomization directories, recursively), runs generators, applies transformers (prefix, namespace, labels, images, replicas) and patches, and prints the result. `apply -k` does the same and sends it to the API server.

```mermaid
flowchart LR
  RS["resources<br/>(files, base dirs)"] --> GEN["generators<br/>configMapGenerator,<br/>secretGenerator"]
  GEN --> TR["transformers<br/>namespace, namePrefix,<br/>labels, images, replicas"]
  TR --> PA["patches<br/>strategic merge or JSON 6902"]
  PA --> OUT["final YAML"]
```

| Kustomize concept | What it does | Example |
|---|---|---|
| **Base** | the shared, environment-neutral YAML plus its kustomization | `base/` |
| **Overlay** | a kustomization that lists a base in `resources` and adds changes | `overlays/prod/` |
| **Transformer fields** | simple, common changes | `namespace`, `namePrefix`, `labels`, `images`, `replicas` |
| **Patch** | change any field of a chosen object | strategic merge (partial YAML) or JSON 6902 (operation list) |
| **Generator** | build ConfigMaps or Secrets from files or literals | `configMapGenerator` |

A patch in an overlay, targeting one Deployment:

```yaml
patches:
- target:
    kind: Deployment
    name: web
  patch: |-
    - op: replace
      path: /spec/replicas
      value: 5
```

A generator, and why it is clever: the generated ConfigMap gets a hash suffix in its name (`app-config-5k8tf2`), and Kustomize rewrites every reference to it. Change the data, the name changes, the pod template changes, and the Deployment rolls out new pods automatically.

```yaml
configMapGenerator:
- name: app-config
  literals:
  - MODE=prod
```

Common fields: `resources`, `namespace`, `namePrefix` / `nameSuffix`, `labels`, `images` (change tag or name), `replicas`, `patches` (strategic-merge or JSON 6902), `configMapGenerator` / `secretGenerator`.

Check the result with `k get deploy --show-labels`: names carry the prefix and the label is applied.

> Kustomize does not create the namespace named in `namespace:`. Create it first, or add a Namespace manifest to `resources`.

> 💡 Always run `k kustomize DIR` first on the exam. It shows exactly what will be applied, catches path errors (`../../base`) and costs nothing.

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
| `helm get manifest REL` | the rendered objects of the current revision |
| `helm upgrade REL REPO/CHART --set k=v` | change values or move to a newer chart |
| `helm history REL` / `helm rollback REL N` | revisions and rollback |
| `helm uninstall REL` | remove a release (`helm delete` is an alias) |
| `helm create NAME` | scaffold a chart to see the file layout |
| `k get secrets -n NS -l owner=helm` | the Secrets that store release revisions |
| `k apply -f out.yaml` | apply a rendered chart with kubectl |
| `k get deploy --show-labels` | verify labels set by values or Kustomize |
| `k apply -k DIR` / `k delete -k DIR` | apply / delete a kustomization |
| `k kustomize DIR` | render a kustomization without applying |
| `k get ns` / `k get pods` / `k describe pod POD` / `k get statefulset` | check what a chart created and why a pod is `Pending` |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Helm | package manager for Kubernetes; a client-only binary using your kubeconfig |
| Chart | Helm package: `Chart.yaml`, `values.yaml`, `templates/` |
| Chart repository | HTTP server with an `index.yaml`, or an OCI registry, that serves charts |
| Artifact Hub | public search site for charts from many repositories |
| Values | settings merged into templates; chart defaults plus `-f` files and `--set` |
| Template | manifest with Go template placeholders such as `{{ .Values.replicaCount }}` |
| Release | one named installation of a chart in a namespace |
| Revision | numbered state of a release; added on install, upgrade and rollback |
| Release Secret | `sh.helm.release.v1.<release>.v<N>`: where Helm stores each revision |
| `helm template` | render a chart locally without installing it |
| `helm upgrade --install` | upgrade a release, or install it if it does not exist |
| NOTES | post-install text from the chart, shown again by `helm status` |
| OCI registry | container registry that can also store charts (`oci://...`) |
| Kustomize | template-free customisation of YAML, built into kubectl (`-k`) |
| kustomization.yaml | file that lists resources and the changes to apply |
| Base | shared YAML that overlays build on |
| Overlay | per-environment kustomization that references a base and adds differences |
| Patch | targeted change to a field (strategic merge or JSON 6902) |
| Generator | creates ConfigMaps or Secrets with a content-hash name suffix |
| Transformer | built-in change such as `namespace`, `namePrefix`, `labels`, `images` |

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
| Older Kustomize examples use `bases:`, `patchesStrategicMerge:` and `patchesJson6902:` | List bases under `resources:` and put every patch under `patches:` | Those fields are deprecated in Kustomize v5 (`kustomize edit fix` converts them) |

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

## ✅ Self-check

<details><summary>Q: What is the difference between a chart, a release and a revision?</summary>

A: The chart is the package (templates and defaults). A release is one named installation of that chart in a namespace. A revision is one numbered state of that release; install, every upgrade and every rollback each add one.
</details>

<details><summary>Q: In <code>helm install vault hashicorp/vault</code>, which word is the release, the repo and the chart?</summary>

A: `vault` (first) is the release name you choose, `hashicorp` is the local alias of the repository you added, and `vault` after the slash is the chart name in that repo.
</details>

<details><summary>Q: You installed with <code>-f prod.yaml</code>. Later you run <code>helm upgrade web repo/chart --set image.tag=2.0</code> without the file. What happens to the settings in prod.yaml?</summary>

A: They are dropped: the new revision uses chart defaults plus only `image.tag=2.0`. Pass `-f prod.yaml` again, or use `--reuse-values`.
</details>

<details><summary>Q: The same key is set in the chart's values.yaml, in <code>-f a.yaml</code>, in <code>-f b.yaml</code> and with <code>--set</code>. Which value wins?</summary>

A: `--set` wins. Without it, `b.yaml` wins over `a.yaml` because later files override earlier ones, and both override the chart defaults.
</details>

<details><summary>Q: Where does Helm keep its release history, and why does that matter for <code>helm template | k apply -f -</code>?</summary>

A: As Secrets in the release namespace, written by `helm install` / `upgrade`. `helm template` never writes them, so objects applied that way are not a release: no `helm list`, `history` or `rollback`.
</details>

<details><summary>Q: After <code>helm rollback web 1</code> on a release at revision 3, what does <code>helm history web</code> show as the newest revision?</summary>

A: Revision 4, described as a rollback to 1. Rollbacks add a revision instead of deleting later ones.
</details>

<details><summary>Q: Why would a team choose Kustomize over editing a vendor's YAML directly?</summary>

A: The vendor YAML stays untouched, so new upstream versions can be pulled in and the team's changes (in the overlay) still apply. Differences per environment are visible in one small file.
</details>

<details><summary>Q: In an overlay, what does <code>resources: [../../base]</code> do, and what happens if the path is wrong?</summary>

A: It pulls in everything the base kustomization produces, which the overlay then transforms and patches. With a wrong path the build fails; `k kustomize overlays/prod` shows the error without touching the cluster.
</details>

<details><summary>Q: Why does a ConfigMap built by <code>configMapGenerator</code> make Deployments roll out when its data changes?</summary>

A: The generated name includes a hash of the content, and Kustomize updates every reference to it. New data means a new name in the pod template, which is a template change, which triggers a rolling update.
</details>

## 🔗 References

- [Helm: Installing Helm](https://helm.sh/docs/intro/install/): every supported install method
- [Helm: Quickstart Guide](https://helm.sh/docs/intro/quickstart/): repo add, install, list, uninstall in five minutes
- [Helm: Using Helm](https://helm.sh/docs/intro/using_helm/): charts, repos, releases, values precedence, upgrade and rollback
- [Helm: Charts](https://helm.sh/docs/topics/charts/): chart layout, `Chart.yaml`, chart vs app version
- [Helm: helm install](https://helm.sh/docs/helm/helm_install/): flags such as `--set`, `-f`, `--create-namespace`, `--generate-name`
- [Helm: helm template](https://helm.sh/docs/helm/helm_template/): rendering without installing
- [Helm: helm upgrade](https://helm.sh/docs/helm/helm_upgrade/): `--install`, `--reuse-values`, `--history-max`
- [Helm: helm rollback](https://helm.sh/docs/helm/helm_rollback/): rolling a release back to a revision
- [Declarative Management of Kubernetes Objects Using Kustomize](https://kubernetes.io/docs/tasks/manage-kubernetes-objects/kustomization/): bases, overlays, generators, patches with copy-ready examples
- [Managing Workloads](https://kubernetes.io/docs/concepts/cluster-administration/manage-deployment/): multi-resource YAML files and organising manifests
