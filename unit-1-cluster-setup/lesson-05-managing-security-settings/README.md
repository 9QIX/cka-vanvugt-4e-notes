# Lesson 5 · Managing Security Settings

> **Unit 1** · **Exam domain:** Cluster Architecture, Installation & Configuration (25 %) · **Course videos:** 7
> [⬅️ Unit 1](../README.md) · [Previous: Lesson 4](../lesson-04-performing-node-maintenance-tasks/README.md) · [Next: Lesson 6](../../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md)

"Manage role-based access control" is an explicit curriculum item. Expect a task like "create a ServiceAccount, a Role and a RoleBinding so that X can do Y", checked with `kubectl auth can-i`. SecurityContext shows up inside pod-spec tasks.

## 🎯 Learning objectives

- Explain how certificates authenticate clients to the API server, and the difference between authentication and authorization.
- Set pod-level and container-level `securityContext` fields and verify them inside the container.
- Explain the difference between users and ServiceAccounts.
- Create Roles, ClusterRoles and their bindings imperatively, for users, groups and ServiceAccounts.
- Test permissions with `kubectl auth can-i` and with a ServiceAccount token.
- Create a certificate-based user and a kubeconfig context for it.

## 📚 Notes

### 5.1 Understanding API Access

Every API request passes three gates:

```mermaid
flowchart LR
  C[kubectl / pod / curl] --> A[Authentication<br/>who are you?<br/>cert, token, OIDC]
  A --> Z[Authorization<br/>may you do this?<br/>RBAC]
  Z --> AD[Admission<br/>is the object allowed?<br/>e.g. Pod Security]
  AD --> E[(etcd)]
```

- kubeadm creates a cluster **CA** (`/etc/kubernetes/pki/ca.crt` + `ca.key`). Anything it signs is trusted by the API server.
- Your kubeconfig user is just a client certificate + key signed by that CA (`k config view` shows it, redacted). `kubectl` presents it on every request.
- Without kubectl: `kubectl proxy` opens a local, already-authenticated HTTP port, so plain `curl` works:

```bash
kubectl proxy --port=8001 &
curl http://127.0.0.1:8001/api/v1/namespaces/default/pods
```

(`kubectl proxy` is a client-side helper, not the same thing as the `kube-proxy` DaemonSet.)

- Two users with valid certificates differ only in what **RBAC** grants them.

### 5.2 Managing Security Context

`securityContext` sets privilege and access-control options for a pod or a container.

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

Cluster-wide guard rails: **Pod Security Admission** enforces the `privileged` / `baseline` / `restricted` standards per namespace through labels such as `pod-security.kubernetes.io/enforce=restricted`.

### 5.3 Users, ServiceAccounts and API Access

| | User | ServiceAccount |
|---|---|---|
| For | humans (and external tools) | pods |
| Stored in Kubernetes? | **no**, there is no User object | yes, a namespaced object |
| Identity comes from | client certificate signed by the cluster CA, or an external OIDC provider | a token mounted into the pod |
| Name in RBAC | `jane` (cert CN), groups from cert O | `system:serviceaccount:<ns>:<name>` |

- Every namespace gets a ServiceAccount named `default`. Pods use it unless you set `serviceAccountName`. It can discover the API but read almost nothing.
- Give an app more access by creating its own ServiceAccount and binding a Role to it.

### 5.4 Understanding Role Based Access Control (RBAC)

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

RBAC is additive: there are no "deny" rules. Real-world example: the Calico pods use their own ServiceAccount, bound to a ClusterRole that lets them manage network resources.

### 5.5 Setting Up RBAC for ServiceAccounts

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

### 5.6 ClusterRoles and ClusterRoleBindings

Same mechanics as Roles, cluster scope.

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

Binding a ClusterRole with a **RoleBinding** limits it to that one namespace: a handy way to reuse `view` or `edit`.

### 5.7 Setting Up RBAC for Users

Creating users is more CKS than CKA, but it shows how the certificate pieces fit. The steps:

1. Private key + certificate signing request with `CN=<user>` and `O=<group>`.
2. Get it signed by the cluster CA.
3. Add the credentials and a context to a kubeconfig.
4. Create a Role and a RoleBinding for the user, then test.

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

The course also creates a Linux account for the user (`useradd`, `passwd`, `su - anna`) and gives it its own `~/.kube/config`. That is optional: one kubeconfig with several contexts works just as well for practice.

`k auth whoami` shows which user and groups the current context authenticates as.

### 🧾 Command reference

| Command | What it does |
|---|---|
| `k config view` | shows the current user's certificate-based credentials (redacted) |
| `kubectl proxy --port=8001` + `curl http://127.0.0.1:8001/api/v1/...` | API access through an authenticated local proxy |
| `k explain pod.spec.securityContext` / `pod.spec.containers.securityContext` | the fields allowed at each level |
| `k apply -f pod-securitycontext.yaml` | creates the security-context demo pod |
| `k exec -it <pod> -- sh`, then `ps`, `id`, `ls -l` | checks UID, groups and volume ownership inside |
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
| `k auth whoami` | who the current context is |
| `openssl genrsa -out anna.key 2048` | user private key |
| `openssl req -new -key anna.key -out anna.csr -subj "/CN=anna/O=k8s"` | signing request (CN = user, O = group) |
| `sudo openssl x509 -req -in anna.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out anna.crt -days 365` | signs directly with the cluster CA |
| `k certificate approve <csr>` | approves a CertificateSigningRequest (API method) |
| `k config set-credentials` / `set-context` / `use-context` / `get-contexts` | kubeconfig user, context, switch, list |
| `k create ns <name>` | namespace for the exercise |
| `useradd -m -G sudo -s /bin/bash anna`, `passwd anna`, `su - anna` | optional Linux account for the user |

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
