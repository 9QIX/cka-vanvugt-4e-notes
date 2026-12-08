# Lesson 5 · Managing Security Settings

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 7
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md) · [Next: Lesson 6](../../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md)

"Manage role-based access control" is an explicit curriculum item. Expect a task like "create a ServiceAccount, a Role and a RoleBinding so that X can do Y", checked with `kubectl auth can-i`. SecurityContext shows up inside pod-spec tasks.

## 🧭 Context: where this lesson fits

- **Problem it solves:** so far you have used one all-powerful identity (`admin.conf`). Real clusters have many people and many applications, each of which should be able to do only what it needs. Separately, containers should run with as few Linux privileges as possible.
- **Two different security layers:** the **API access chain** (who may do what through the API: authentication, authorization, admission) and the **SecurityContext** (what a container's processes may do on the node). This lesson covers both.
- **Builds on:** [Lesson 2](../lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) created the cluster CA and the kubeconfig with its users and contexts. [Lesson 1](../lesson-01-understanding-kubernetes-architecture/README.md) showed that every component goes through the API server, which is where these checks happen.
- **Leads to:** Lesson 6 onwards (Unit 2) puts `securityContext` and `serviceAccountName` into workload YAML. Unit 3 adds NetworkPolicy (network-level security). Unit 5 troubleshooting includes "Forbidden" errors.
- **Exam angle:** "create ServiceAccount `x` in namespace `y` that can list pods", "bind the `view` ClusterRole to user `z` in namespace `y`", "run this pod as UID 1000 with a read-only root filesystem", "check whether `system:serviceaccount:a:b` can delete deployments".

```mermaid
flowchart LR
  subgraph APIL["API layer: what may you ask for"]
    AU["Authentication<br/>certs, tokens"] --> AZ["Authorization<br/>RBAC"] --> AD["Admission<br/>e.g. Pod Security"]
  end
  subgraph NL["Node layer: what may the process do"]
    SC["securityContext<br/>UID, groups, capabilities,<br/>read-only FS, seccomp"]
  end
  AD -->|"pod stored, scheduled, started"| SC
```

## 🎯 Learning objectives

- Explain how certificates authenticate clients to the API server, and the difference between authentication and authorization.
- Set pod-level and container-level `securityContext` fields and verify them inside the container.
- Explain the difference between users and ServiceAccounts.
- Create Roles, ClusterRoles and their bindings imperatively, for users, groups and ServiceAccounts.
- Test permissions with `kubectl auth can-i` and with a ServiceAccount token.
- Create a certificate-based user and a kubeconfig context for it.

## 📚 Notes

### 5.1 Understanding API Access

**What it is.** Every request to the API server, from `kubectl`, from a pod, from a kubelet or from `curl`, goes through the same checks before anything is stored.

Every API request passes three gates:

```mermaid
flowchart LR
  C[kubectl / pod / curl] --> A[Authentication<br/>who are you?<br/>cert, token, OIDC]
  A --> Z[Authorization<br/>may you do this?<br/>RBAC]
  Z --> AD[Admission<br/>is the object allowed?<br/>e.g. Pod Security]
  AD --> E[(etcd)]
```

| Gate | Question | Failure looks like | Configured by (kubeadm) |
|---|---|---|---|
| Authentication | who is calling? | `401 Unauthorized`, or treated as `system:anonymous` | client CA, ServiceAccount token keys, optional OIDC |
| Authorization | may this identity do this verb on this resource? | `403 Forbidden: user "x" cannot list resource "pods"` | `--authorization-mode=Node,RBAC` on the API server |
| Admission | is this object acceptable, should it be changed? | `admission webhook denied`, `violates PodSecurity` | built-in admission plugins, policies and webhooks |

**Authentication: how the API server knows you.** Kubernetes has no login and no password database. It accepts several kinds of proof, and the first one that succeeds sets your identity (a username plus a list of groups):

| Method | Used by | Identity |
|---|---|---|
| X.509 client certificate signed by the cluster CA | admins, kubelets, controllers | user = certificate CN, groups = certificate O fields |
| ServiceAccount token (signed JWT) | pods | `system:serviceaccount:<ns>:<name>`, groups `system:serviceaccounts` and `system:serviceaccounts:<ns>` |
| Bootstrap token | joining nodes (Lesson 2) | group `system:bootstrappers` |
| OIDC / webhook | humans via an external identity provider | whatever the provider says |
| none of the above | anyone | `system:anonymous` |

- kubeadm creates a cluster **CA** (`/etc/kubernetes/pki/ca.crt` + `ca.key`). Anything it signs is trusted by the API server.
- Your kubeconfig user is just a client certificate + key signed by that CA (`k config view` shows it, redacted). `kubectl` presents it on every request.
- Without kubectl: `kubectl proxy` opens a local, already-authenticated HTTP port, so plain `curl` works:

```bash
kubectl proxy --port=8001 &
curl http://127.0.0.1:8001/api/v1/namespaces/default/pods
```

(`kubectl proxy` is a client-side helper, not the same thing as the `kube-proxy` DaemonSet.)

```mermaid
sequenceDiagram
  participant C as kubectl with anna.crt
  participant A as kube-apiserver
  participant R as RBAC authorizer
  participant M as admission
  C->>A: TLS with client cert, GET pods in staff
  A->>A: cert signed by cluster CA? user anna, group k8s
  A->>R: may anna list pods in staff?
  R-->>A: yes, RoleBinding staff-rolebinding
  A->>M: reads skip admission, writes go through it
  A-->>C: 200 pod list
```

- Two users with valid certificates differ only in what **RBAC** grants them.

**Authorization: Node and RBAC.** kubeadm enables two authorizers. The **Node** authorizer limits each kubelet to the objects of pods on its own node. **RBAC** handles everything else. If no authorizer says yes, the answer is no.

**Admission: the last check.** Admission controllers run only for requests that create, change or delete objects (not for reads). *Mutating* admission can change the object (for example inject the default ServiceAccount, or add default tolerations); *validating* admission can only accept or reject it (for example Pod Security, ResourceQuota). Only after admission is the object written to etcd.

> 💡 401 vs 403: 401 means the API server does not know who you are (bad or expired certificate or token). 403 means it knows exactly who you are, and RBAC says no. The 403 message names the identity, which is the fastest way to see which user or ServiceAccount a request really used.

### 5.2 Managing Security Context

**What it is.** `securityContext` sets privilege and access-control options for a pod or a container: which Linux user and groups the processes run as, which kernel capabilities they keep, and which security modules (SELinux, AppArmor, seccomp) apply.

**Why it exists.** A container is a process on the node. By default many images run as root (UID 0). If such a process escapes the container, it is root on the host. SecurityContext lets you take privileges away, so a compromise does less damage.

| Field | Level | Effect |
|---|---|---|
| `runAsUser`, `runAsGroup` | pod, container | UID / primary GID of the processes |
| `fsGroup` | pod only | group that owns mounted volumes, added as a supplementary group |
| `runAsNonRoot: true` | pod, container | refuse to start if the image would run as UID 0 |
| `allowPrivilegeEscalation: false` | container only | no setuid-style gaining of privileges |
| `privileged` | container only | full host access (avoid) |
| `readOnlyRootFilesystem: true` | container only | container cannot write to its image filesystem |
| `capabilities: {add, drop}` | container only | Linux capabilities, e.g. `drop: ["ALL"]` |
| `seLinuxOptions` | pod, container | SELinux labels (RHEL-family nodes) |
| `seccompProfile: {type: RuntimeDefault}` | pod, container | syscall filtering |
| `appArmorProfile: {type: RuntimeDefault}` | pod, container | AppArmor profile (Ubuntu nodes) |

Other pod-only fields worth recognising: `supplementalGroups` (extra groups for every container), `fsGroupChangePolicy` and `sysctls`.

| Concept | Plain meaning |
|---|---|
| UID/GID access control | classic Linux file permissions: who owns a file and who may read or write it |
| Linux capabilities | root's powers split into pieces (`NET_ADMIN`, `SYS_TIME`, ...), so you can grant one without full root |
| Privilege escalation | a process gaining more rights than its parent, for example through a setuid binary |
| seccomp | a filter on which kernel system calls a process may make |
| AppArmor / SELinux | kernel security modules that limit what files and resources a process may touch |

**Precedence.** The pod-level `securityContext` is the default for all containers in the pod. A container-level setting of the same field overrides it for that container.

```mermaid
flowchart TB
  POD["pod.spec.securityContext<br/>runAsUser 1000, fsGroup 2000"] --> C1["container A: no own value<br/>runs as UID 1000"]
  POD --> C2["container B: runAsUser 3000<br/>runs as UID 3000, container wins"]
  POD --> VOL["volumes owned by group 2000<br/>fsGroup is pod-only"]
```

- When pod and container set the same field, the **container wins**.
- The two levels accept different fields. Check with `k explain pod.spec.securityContext` and `k explain pod.spec.containers.securityContext`.
- There is no `kubectl` flag for these: write YAML. On the exam copy from the docs page "Configure a Security Context for a Pod or Container".

Try the repo's example, [`manifests/pod-securitycontext.yaml`](manifests/pod-securitycontext.yaml):

```bash
k apply -f manifests/pod-securitycontext.yaml
k exec -it sec-demo -- sh
  ps            # processes run as UID 1000
  id            # uid=1000 gid=3000 groups=2000,3000
  ls -ld /data  # group 2000 (fsGroup)
  touch /data/ok /ro-test   # first works, second fails (read-only root)
  exit
```

What this proves: `runAsUser` and `runAsGroup` set the process identity, `fsGroup` appears as an extra group and owns the volume, and `readOnlyRootFilesystem` blocks writes everywhere except mounted volumes.

Cluster-wide guard rails: **Pod Security Admission** enforces the `privileged` / `baseline` / `restricted` standards per namespace through labels such as `pod-security.kubernetes.io/enforce=restricted`. That is the admission gate from 5.1 checking securityContext values before a pod is accepted.

| Pod Security level | Allows |
|---|---|
| `privileged` | anything |
| `baseline` | blocks the obvious escapes: privileged containers, host namespaces, hostPath and similar |
| `restricted` | also requires non-root, `allowPrivilegeEscalation: false`, dropping all capabilities and a seccomp profile |

### 5.3 Users, ServiceAccounts and API Access

**What it is.** Kubernetes has two kinds of identity. *Users* are for people and are managed outside Kubernetes. *ServiceAccounts* are for workloads and are real API objects.

**Why two kinds.** Human identities usually already exist somewhere (a company directory, Google, Microsoft Entra ID), so Kubernetes trusts those instead of keeping its own copy. Pods have no such identity, so Kubernetes creates one for them.

| | User | ServiceAccount |
|---|---|---|
| For | humans (and external tools) | pods |
| Stored in Kubernetes? | **no**, there is no User object | yes, a namespaced object |
| Identity comes from | client certificate signed by the cluster CA, or an external OIDC provider | a token mounted into the pod |
| Name in RBAC | `jane` (cert CN), groups from cert O | `system:serviceaccount:<ns>:<name>` |
| Created with | a certificate or the identity provider | `k create sa <name>` |
| Scope | cluster-wide name | belongs to one namespace |

- Every namespace gets a ServiceAccount named `default`. Pods use it unless you set `serviceAccountName`. It can discover the API but read almost nothing.
- Give an app more access by creating its own ServiceAccount and binding a Role to it.

**How a pod gets its token.** The kubelet mounts a **projected** token into every pod (unless `automountServiceAccountToken: false`) at `/var/run/secrets/kubernetes.io/serviceaccount/`, together with the cluster CA certificate and the namespace name. The token is a short-lived signed JWT bound to that pod; the kubelet refreshes it before it expires. Client libraries inside the pod read it automatically, and the in-cluster Service `kubernetes.default` points at the API server.

```mermaid
sequenceDiagram
  participant P as app in pod mysapod
  participant A as kube-apiserver
  participant R as RBAC
  P->>P: read token from /var/run/secrets/.../token
  P->>A: GET /api/v1/namespaces/default/pods with Bearer token
  A->>A: verify token signature: system:serviceaccount:default:mysa
  A->>R: may it list pods in default?
  R-->>A: yes, via RoleBinding list-pods
  A-->>P: pod list
```

> 💡 A ServiceAccount on its own grants nothing. It is only a name. Permissions come from the RoleBindings that mention it.

### 5.4 Understanding Role Based Access Control (RBAC)

**What it is.** RBAC is the authorizer that decides "may this identity do this verb on this resource?". It is configured entirely with four kinds of API object.

**How it fits together.** A **Role** is a list of permissions. A **binding** connects subjects (users, groups, ServiceAccounts) to one role. Nothing is granted until both exist.

```mermaid
flowchart LR
  U[User / Group] --> RB[RoleBinding /<br/>ClusterRoleBinding]
  SA[ServiceAccount] --> RB
  RB --> R[Role / ClusterRole<br/>verbs on resources]
```

| Object | Scope | Purpose |
|---|---|---|
| `Role` | one namespace | verbs (`get`, `list`, `watch`, `create`, `update`, `patch`, `delete`) on resources |
| `ClusterRole` | cluster-wide | same, for cluster-scoped resources (nodes, PVs) or as a reusable template |
| `RoleBinding` | one namespace | gives a Role or ClusterRole to subjects **in that namespace** |
| `ClusterRoleBinding` | cluster-wide | gives a ClusterRole to subjects everywhere |

**Anatomy of a rule.** Each rule in a Role answers: which API group, which resources, which verbs (and optionally which named objects):

```yaml
rules:
- apiGroups: [""]              # "" = core group (pods, services, secrets)
  resources: ["pods", "pods/log"]
  verbs: ["get", "list", "watch"]
- apiGroups: ["apps"]          # deployments, replicasets live in "apps"
  resources: ["deployments"]
  verbs: ["get", "list", "update"]
  resourceNames: ["web"]       # optional: only this one object
```

| Verb | HTTP action | Example command |
|---|---|---|
| `get` | read one object | `k get pod x` |
| `list` | read a collection | `k get pods` |
| `watch` | stream changes | `k get pods -w` |
| `create` | POST | `k create`, `k apply` (new) |
| `update` / `patch` | PUT / PATCH | `k edit`, `k apply` (existing), `k scale` |
| `delete` | DELETE | `k delete` |

**How permissions combine.**

- RBAC is additive: there are no "deny" rules. Your effective permissions are the union of every binding that names you, your groups or your ServiceAccount.
- A binding's `roleRef` cannot be changed after creation; delete and recreate the binding instead.
- Groups matter: binding to `system:serviceaccounts:dev` covers every ServiceAccount in `dev`; `system:authenticated` covers everyone who logged in.

Real-world example: the Calico pods use their own ServiceAccount, bound to a ClusterRole that lets them manage network resources (assigning pod IPs, reading nodes). Every add-on you install works this way.

### 5.5 Setting Up RBAC for ServiceAccounts

**The idea.** Prove the default ServiceAccount cannot do much, then create a dedicated ServiceAccount, a Role and a RoleBinding, and run a pod with that ServiceAccount.

```mermaid
flowchart LR
  SA["ServiceAccount mysa<br/>namespace default"] --> RB["RoleBinding list-pods"]
  RB --> RO["Role list-pods<br/>verb list on pods"]
  POD["pod mysapod<br/>serviceAccountName: mysa"] -->|"token proves it is mysa"| SA
```

Step 1: show that the default ServiceAccount is not enough.

```bash
k run mypod --image=alpine -- sleep 3600
k get pod mypod -o yaml | grep -i serviceaccount     # serviceAccountName: default
k get sa
k exec -it mypod -- sh
  apk add --update curl
  curl -k https://kubernetes/api/v1                   # 403: system:anonymous
  TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
  curl -k -H "Authorization: Bearer $TOKEN" https://kubernetes/api/v1                          # works: API discovery
  curl -k -H "Authorization: Bearer $TOKEN" https://kubernetes/api/v1/namespaces/default/pods  # 403: system:serviceaccount:default:default
  exit
```

What this proves: without a token you are anonymous; with the token you are a known identity (the 403 names it), but the default ServiceAccount has no permission to list pods.

Step 2: a ServiceAccount that may list pods.

```bash
k create sa mysa
k create role list-pods --verb=list --resource=pods
k create rolebinding list-pods --role=list-pods --serviceaccount=default:mysa   # <namespace>:<name>
k auth can-i list pods --as=system:serviceaccount:default:mysa                  # yes

k run mysapod --image=alpine --dry-run=client -o yaml -- sleep 3600 > mysapod.yaml
#   add under spec:   serviceAccountName: mysa
k apply -f mysapod.yaml
k exec -it mysapod -- sh       # repeat the curl with the token: now the pod list comes back
```

- A running pod's ServiceAccount cannot be changed; recreate the pod. For a Deployment: `k set serviceaccount deploy <name> mysa` (rolls out new pods).
- `k create role -h` and `k create rolebinding -h` print ready-to-adapt examples.
- Need a token outside a pod (e.g. to test with curl)? `k create token mysa` prints a short-lived one.

> 💡 Always verify with `k auth can-i <verb> <resource> --as=system:serviceaccount:<ns>:<name> -n <ns>`. It answers yes or no in a second, without building a test pod.

### 5.6 ClusterRoles and ClusterRoleBindings

**What it is.** Same mechanics as Roles, cluster scope. A ClusterRole is not tied to a namespace, so it can describe cluster-scoped resources (nodes, PersistentVolumes, namespaces themselves) or act as a reusable permission set for all namespaces.

```bash
k get clusterroles                     # many system:* roles plus the generic ones
k get clusterrolebindings
k describe clusterrole view
k create clusterrole node-reader --verb=get,list,watch --resource=nodes
k create clusterrolebinding app-node-reader --clusterrole=node-reader --serviceaccount=default:mysa
```

| Default ClusterRole | Grants |
|---|---|
| `cluster-admin` | everything |
| `admin` | full control inside a namespace (when bound with a RoleBinding) |
| `edit` | read/write most namespaced objects, not RBAC |
| `view` | read-only, no Secrets |

The many `system:*` ClusterRoles belong to the control plane itself (`system:kube-scheduler`, `system:node`, ...). Leave them alone.

Binding a ClusterRole with a **RoleBinding** limits it to that one namespace: a handy way to reuse `view` or `edit`.

**Which role with which binding:**

| Role kind | Bound by | Result |
|---|---|---|
| Role | RoleBinding (same namespace) | permissions in that namespace |
| ClusterRole | RoleBinding | the ClusterRole's permissions, but only in the binding's namespace |
| ClusterRole | ClusterRoleBinding | permissions in every namespace and on cluster-scoped resources |
| Role | ClusterRoleBinding | not possible |

```mermaid
flowchart TB
  CR["ClusterRole view"] --> RB1["RoleBinding in dev<br/>subject anna"]
  CR --> CRB["ClusterRoleBinding<br/>subject auditor"]
  RB1 --> R1["anna: read-only in dev only"]
  CRB --> R2["auditor: read-only in all namespaces"]
```

> 💡 A ServiceAccount from one namespace can be bound anywhere: the subject carries its own namespace (`--serviceaccount=tools:robot`). The binding's namespace decides where the permissions apply.

### 5.7 Setting Up RBAC for Users

**What it is.** Creating users is more CKS than CKA, but it shows how the certificate pieces fit. A "user" is nothing more than a certificate the cluster CA signed, plus RBAC bindings for that name.

The steps:

1. Private key + certificate signing request with `CN=<user>` and `O=<group>`.
2. Get it signed by the cluster CA.
3. Add the credentials and a context to a kubeconfig.
4. Create a Role and a RoleBinding for the user, then test.

```mermaid
flowchart LR
  K["openssl genrsa<br/>anna.key"] --> CSR["openssl req<br/>anna.csr: CN anna, O k8s"]
  CSR --> SIGN["signed by cluster CA<br/>CSR API or openssl x509"]
  SIGN --> CRT["anna.crt"]
  CRT --> KC["kubeconfig: set-credentials,<br/>set-context"]
  KC --> RBAC["Role + RoleBinding<br/>for user anna"]
  RBAC --> T["k auth can-i, k get pods"]
```

```bash
openssl genrsa -out anna.key 2048
openssl req -new -key anna.key -out anna.csr -subj "/CN=anna/O=k8s"

# 2a. preferred: the CertificateSigningRequest API (see the lab, part 4)
# 2b. the course's shortcut on the control plane: sign directly with the CA key
sudo openssl x509 -req -in anna.csr -CA /etc/kubernetes/pki/ca.crt -CAkey /etc/kubernetes/pki/ca.key \
  -CAcreateserial -out anna.crt -days 365

k create ns staff
k config set-credentials anna --client-certificate=anna.crt --client-key=anna.key --embed-certs=true
k config set-context anna-context --cluster=kubernetes --namespace=staff --user=anna
k --context=anna-context get pods          # Forbidden: authenticated, not authorized

k create role staff -n staff --verb=get,list,watch,create,update,patch,delete --resource=deployments,replicasets,pods
k create rolebinding staff-rolebinding -n staff --role=staff --user=anna
k create role viewers -n default --verb=get,list,watch --resource=deployments,replicasets,pods
k create rolebinding viewers -n default --role=viewers --user=anna

k config use-context anna-context
k create deploy nginx --image=nginx        # allowed in staff
k get all -n default                       # pods/deploys/rs shown, Services forbidden
k config use-context kubernetes-admin@kubernetes
```

What this proves: the first `get pods` returning Forbidden (not Unauthorized) shows the certificate worked and only RBAC was missing. After two bindings, anna has the *union* of both roles: full control in `staff`, read-only on three resource types in `default`, nothing else.

The course also creates a Linux account for the user (`useradd`, `passwd`, `su - anna`) and gives it its own `~/.kube/config`. That is optional: one kubeconfig with several contexts works just as well for practice.

`k auth whoami` shows which user and groups the current context authenticates as.

> 💡 Why the CSR API is better: whoever runs `openssl x509 -CAkey ca.key` holds the key that can mint *any* identity, including cluster admins. The CertificateSigningRequest API lets an admin approve one request without anyone touching `ca.key`.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k config view` | shows the current user's certificate-based credentials (redacted) |
| `kubectl proxy --port=8001` + `curl http://127.0.0.1:8001/api/v1/...` | API access through an authenticated local proxy |
| `k explain pod.spec.securityContext` / `pod.spec.containers.securityContext` | the fields allowed at each level |
| `k apply -f pod-securitycontext.yaml` | creates the security-context demo pod |
| `k exec -it <pod> -- sh`, then `ps`, `id`, `ls -l` | checks UID, groups and volume ownership inside |
| `k label ns <ns> pod-security.kubernetes.io/enforce=restricted` | turns on Pod Security enforcement for a namespace |
| `k run mypod --image=alpine -- sleep 3600` | a long-running test pod |
| `k get pod mypod -o yaml` | shows `serviceAccountName` |
| `k get sa` / `k create sa <name>` | lists / creates ServiceAccounts |
| `apk add --update curl` | installs curl in an Alpine container |
| `curl -k https://kubernetes/api/v1` | anonymous API call from a pod (forbidden) |
| `TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)` | reads the pod's ServiceAccount token |
| `curl -k -H "Authorization: Bearer $TOKEN" https://kubernetes/api/v1/namespaces/default/pods` | API call as the ServiceAccount |
| `k create token <sa>` | prints a short-lived token for a ServiceAccount |
| `k create role <name> --verb=... --resource=... [-n ns]` | creates a Role |
| `k create role -h` | examples for the command |
| `k create rolebinding <name> --role=<role> --serviceaccount=<ns>:<sa> \| --user=<u> \| --group=<g>` | binds a Role |
| `k create rolebinding <name> --clusterrole=view --user=<u> -n <ns>` | reuses a ClusterRole in one namespace |
| `k set serviceaccount deploy <name> <sa>` | changes a Deployment's ServiceAccount |
| `k get clusterroles` / `k get clusterrolebindings` | the defaults and their bindings |
| `k create clusterrole ...` / `k create clusterrolebinding ...` | cluster-wide equivalents |
| `k auth can-i <verb> <resource> --as=<user> [--as-group=<g>] [-n ns]` | tests permissions by impersonation |
| `k auth can-i --list --as=<user> -n <ns>` | lists everything an identity may do in a namespace |
| `k auth whoami` | who the current context is |
| `openssl genrsa -out anna.key 2048` | user private key |
| `openssl req -new -key anna.key -out anna.csr -subj "/CN=anna/O=k8s"` | signing request (CN = user, O = group) |
| `sudo openssl x509 -req -in anna.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out anna.crt -days 365` | signs directly with the cluster CA |
| `k certificate approve <csr>` | approves a CertificateSigningRequest (API method) |
| `k config set-credentials` / `set-context` / `use-context` / `get-contexts` | kubeconfig user, context, switch, list |
| `k create ns <name>` | namespace for the exercise |
| `useradd -m -G sudo -s /bin/bash anna`, `passwd anna`, `su - anna` | optional Linux account for the user |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Authentication | establishing who sent a request (certificate, token, OIDC) |
| Authorization | deciding whether that identity may perform the request (RBAC, Node) |
| Admission control | final mutating and validating checks on objects being written |
| Cluster CA | the certificate authority whose signature the API server trusts for client certificates |
| CN / O | certificate Common Name (becomes the username) and Organization (becomes a group) |
| system:anonymous | identity of a request with no valid credentials |
| kubectl proxy | local helper that forwards plain HTTP to the API server with your credentials |
| securityContext | pod or container settings for Linux identity and privileges |
| fsGroup | pod-level group that owns mounted volumes and is added to every container's groups |
| Capabilities | individual pieces of root's power that can be added or dropped |
| allowPrivilegeEscalation | whether a process may gain more privileges than its parent |
| Pod Security Admission | built-in admission check that enforces the privileged, baseline or restricted standard per namespace |
| User | a human identity, not stored as an object; comes from a certificate or external provider |
| ServiceAccount | namespaced API object that gives pods an identity |
| Projected token | short-lived, pod-bound ServiceAccount token the kubelet mounts and refreshes |
| RBAC | role-based access control: Roles and bindings that grant verbs on resources |
| Role / ClusterRole | namespaced / cluster-wide set of permission rules |
| RoleBinding / ClusterRoleBinding | grants a role to subjects in one namespace / everywhere |
| Subject | who a binding grants to: User, Group or ServiceAccount |
| Verb | the action in a rule: get, list, watch, create, update, patch, delete |
| apiGroups | which API group a rule covers (`""` for core, `apps` for Deployments) |
| Impersonation | acting as another identity with `--as`, used by `kubectl auth can-i` |
| CertificateSigningRequest | API object for asking the cluster CA to sign a certificate |

## 🆕 Updated since the course (Kubernetes 1.31 → 1.37)

| Course shows | Do this now | Why |
|---|---|---|
| Signing user certificates with `openssl x509 -CA ca.crt -CAkey ca.key` on the control plane | `CertificateSigningRequest` + `kubectl certificate approve` (lab part 4) | the API method needs no access to the CA key and sets an expiry; both still work |
| Reading the token file and treating it as the ServiceAccount's identity | tokens are projected, short-lived and auto-rotated; use `kubectl create token <sa>` outside pods | no long-lived token Secrets are created for ServiceAccounts since 1.24 |
| AppArmor and seccomp listed as options, no syntax shown | `securityContext.appArmorProfile` and `securityContext.seccompProfile` fields | AppArmor became a GA field in 1.30; older guides use annotations, which are deprecated |
| (not covered) PodSecurityPolicy | Pod Security Admission namespace labels | PSP was removed in 1.25; older guides still mention it |
| A YAML file to set `serviceAccountName` on a pod | same; or `kubectl run ... --overrides='{"spec":{"serviceAccountName":"mysa"}}'` | `kubectl run` has no `--serviceaccount` flag any more, so do not look for one |
| (not covered) | `kubectl auth whoami` | GA since 1.28, quick check of your identity |

## 🧪 Labs

| Lab | Type | Time goal |
|---|---|---|
| [Lesson 5 lab: Managing security](lesson-5-lab-managing-security.md) | course lab (part 1) + extra parts | 5 min for part 1, 20 min for all |

## ⚠️ Common mistakes

- `--serviceaccount=mysa` without the namespace. The format is `<namespace>:<name>`.
- Creating the RoleBinding in a different namespace from the Role (or from where the access is needed).
- Using a `ClusterRoleBinding` when the task says "in namespace X". Use a RoleBinding (it can point at a ClusterRole).
- Resource names in the wrong form: use the plural (`pods`, `deployments`); the API group is filled in by `kubectl create role`.
- Forgetting to test with `k auth can-i ... --as=...` before moving on.
- Expecting to change `serviceAccountName` on a running pod. Recreate it.

## ✅ Self-check

<details><summary>Q: A user gets `403 Forbidden: User "anna" cannot list resource "pods"`. Is her certificate broken?</summary>

A: No. A 403 means authentication worked (the API server knows she is anna) and authorization refused. Her certificate is fine; she lacks an RBAC binding. A bad certificate would give 401 Unauthorized.
</details>

<details><summary>Q: You bind the ClusterRole `edit` to ServiceAccount `ci` with a RoleBinding in namespace `build`. Where can `ci` edit objects?</summary>

A: Only in `build`. A RoleBinding always limits the permissions to its own namespace, even when it references a ClusterRole. Use a ClusterRoleBinding for all namespaces.
</details>

<details><summary>Q: The pod sets `runAsUser: 1000` and one container sets `runAsUser: 2000`. Which UID does each container use?</summary>

A: The container with its own setting runs as 2000 (the more specific level wins). All other containers inherit 1000 from the pod level.
</details>

<details><summary>Q: Why can you not put `fsGroup` in a container's securityContext?</summary>

A: Volumes belong to the pod, not to one container, so the group that owns them is set once at pod level. `fsGroup` only exists in `pod.spec.securityContext`.
</details>

<details><summary>Q: Anna has a Role allowing `get` on pods and a second Role, also bound to her, without any pod permissions. Can she get pods?</summary>

A: Yes. RBAC is purely additive. Her permissions are the union of all her bindings; there is no way for one role to remove what another grants.
</details>

<details><summary>Q: How does the API server know the name of a user created with a certificate, if there is no User object?</summary>

A: From the certificate itself. The CN becomes the username and each O becomes a group. The API server trusts it because the cluster CA signed it.
</details>

<details><summary>Q: Which identity does a pod use if you do not set `serviceAccountName`, and what can it do?</summary>

A: `system:serviceaccount:<namespace>:default`. Out of the box it can do API discovery but cannot read or change workload objects, unless someone has bound a role to it.
</details>

<details><summary>Q: How do you check, without creating a pod, whether ServiceAccount `robot` in namespace `tools` can delete deployments in `prod`?</summary>

A: `k auth can-i delete deployments -n prod --as=system:serviceaccount:tools:robot`.
</details>

<details><summary>Q: In which order are the three API gates applied, and which one can change the object?</summary>

A: Authentication, then authorization, then admission. Only mutating admission can change the object (for example by adding defaults); validating admission and the earlier gates only accept or reject.
</details>

## 🔗 References

- [Controlling Access to the Kubernetes API](https://kubernetes.io/docs/concepts/security/controlling-access/): the authentication, authorization and admission chain
- [Authenticating](https://kubernetes.io/docs/reference/access-authn-authz/authentication/): users vs ServiceAccounts, certificates, tokens, OIDC
- [Using RBAC Authorization](https://kubernetes.io/docs/reference/access-authn-authz/rbac/): Roles, bindings, default ClusterRoles and kubectl commands
- [Admission Control in Kubernetes](https://kubernetes.io/docs/reference/access-authn-authz/admission-controllers/): what admission plugins do and which are enabled
- [Service Accounts](https://kubernetes.io/docs/concepts/security/service-accounts/): what a ServiceAccount is and how its token works
- [Configure Service Accounts for Pods](https://kubernetes.io/docs/tasks/configure-pod-container/configure-service-account/): `serviceAccountName`, token mounting, `kubectl create token`
- [Configure a Security Context for a Pod or Container](https://kubernetes.io/docs/tasks/configure-pod-container/security-context/): the YAML to copy on the exam
- [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/): what privileged, baseline and restricted allow
- [Pod Security Admission](https://kubernetes.io/docs/concepts/security/pod-security-admission/): namespace labels that enforce the standards
- [Certificates and Certificate Signing Requests](https://kubernetes.io/docs/reference/access-authn-authz/certificate-signing-requests/): creating a user with the CSR API
