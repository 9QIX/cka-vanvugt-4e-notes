# Lesson 5 lab · Managing security: RBAC, ServiceAccounts, a user certificate, SecurityContext

> [⬅️ Lesson 5 notes](README.md)

Part 1 is the course lab. Parts 2-5 are extra practice for the rest of the lesson.

## Part 1 · Course lab: "view pods in `default`; allow every authenticated user to use it"

**Task:** create a Role that allows viewing pods in the `default` namespace, and a RoleBinding that lets all authenticated users use this Role.

```bash
kubectl create role pod-viewer --verb=get,list,watch --resource=pods -n default
kubectl create rolebinding pod-viewer-all --role=pod-viewer --group=system:authenticated -n default
```

"All authenticated users" is the built-in group `system:authenticated`. Declarative versions: [`manifests/rbac-pod-viewer.yaml`](manifests/rbac-pod-viewer.yaml) (`kubectl apply -f` it instead, if you prefer).

### Verify

Test with impersonation (no extra credentials needed):

```bash
kubectl describe rolebinding pod-viewer-all -n default                                   # Group system:authenticated -> Role pod-viewer
kubectl auth can-i list pods -n default --as=anyone --as-group=system:authenticated      # yes
kubectl auth can-i watch pods -n default --as=anyone --as-group=system:authenticated     # yes
kubectl auth can-i delete pods -n default --as=anyone --as-group=system:authenticated    # no
kubectl auth can-i list pods -n kube-system --as=anyone --as-group=system:authenticated  # no
```

## Part 2 · ServiceAccount with its own permissions

```bash
kubectl create namespace rbac-lab
kubectl -n rbac-lab create serviceaccount app
kubectl -n rbac-lab create role pod-lister --verb=get,list --resource=pods
kubectl -n rbac-lab create rolebinding app-pod-lister --role=pod-lister --serviceaccount=rbac-lab:app

kubectl auth can-i list pods    -n rbac-lab --as=system:serviceaccount:rbac-lab:app    # yes
kubectl auth can-i list secrets -n rbac-lab --as=system:serviceaccount:rbac-lab:app    # no
```

Prove it from inside a pod, with the ServiceAccount's own token (the course's demo):

```bash
kubectl -n rbac-lab run probe --image=alpine --overrides='{"spec":{"serviceAccountName":"app"}}' -- sleep 3600
kubectl -n rbac-lab run nosa  --image=alpine -- sleep 3600          # uses the "default" ServiceAccount
kubectl -n rbac-lab wait --for=condition=Ready pod/probe pod/nosa --timeout=90s

kubectl -n rbac-lab exec -it probe -- sh
  apk add --update curl
  TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
  curl -sk https://kubernetes/api/v1/namespaces/rbac-lab/pods | head -5                                # 403 system:anonymous
  curl -sk -H "Authorization: Bearer $TOKEN" https://kubernetes/api/v1/namespaces/rbac-lab/pods | head  # PodList
  exit

kubectl -n rbac-lab exec -it nosa -- sh
  apk add --update curl
  TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token)
  curl -sk -H "Authorization: Bearer $TOKEN" https://kubernetes/api/v1/namespaces/rbac-lab/pods | head  # 403 ...:rbac-lab:default
  exit
```

Bonus: `kubectl -n rbac-lab create token app` prints a short-lived token you can use with curl from `cp1` (`https://192.168.56.11:6443/...`, substitute your control-plane IP).

## Part 3 · ClusterRole + ClusterRoleBinding

```bash
kubectl get clusterroles | head -20             # the defaults: admin, edit, view, cluster-admin, system:*
kubectl get clusterrolebindings | head
kubectl create clusterrole node-reader --verb=get,list,watch --resource=nodes
kubectl create clusterrolebinding app-node-reader --clusterrole=node-reader --serviceaccount=rbac-lab:app
kubectl auth can-i list nodes --as=system:serviceaccount:rbac-lab:app    # yes
```

## Part 4 · Give a human a certificate-based login

Work in a scratch directory outside the repo; never commit keys.

```bash
cd "$(mktemp -d)"
openssl genrsa -out jane.key 2048
openssl req -new -key jane.key -out jane.csr -subj "/CN=jane/O=dev"

cat <<EOF | kubectl apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: jane
spec:
  request: $(base64 -w0 < jane.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 86400
  usages: ["client auth"]
EOF

kubectl get csr jane                            # Pending
kubectl certificate approve jane
kubectl get csr jane -o jsonpath='{.status.certificate}' | base64 -d > jane.crt

kubectl config set-credentials jane --client-certificate=jane.crt --client-key=jane.key --embed-certs=true
kubectl config set-context jane --cluster=kubernetes --user=jane --namespace=rbac-lab
kubectl config get-contexts

kubectl --context jane auth whoami              # Username jane, Groups [dev system:authenticated]
kubectl --context jane get deployments          # Forbidden: authenticated, but not authorised
kubectl -n rbac-lab create role staff --verb=get,list,watch,create,update,patch,delete --resource=deployments,replicasets,pods
kubectl -n rbac-lab create rolebinding jane-staff --role=staff --user=jane
kubectl --context jane create deployment web --image=nginx      # works now
kubectl --context jane get deploy,rs,pods
kubectl --context jane get services             # still Forbidden: not in the Role
```

The course signs the CSR with `openssl x509 -req ... -CA ca.crt -CAkey ca.key` directly on the control plane. That works too, but the CSR API above is the current, documented way and needs no access to the CA key.

## Part 5 · SecurityContext

```bash
kubectl explain pod.spec.securityContext | less
kubectl explain pod.spec.containers.securityContext | less
kubectl apply -f manifests/pod-securitycontext.yaml      # run from this lesson's folder
kubectl wait --for=condition=Ready pod/sec-demo --timeout=60s
kubectl exec sec-demo -- id                 # uid=1000 gid=3000 groups=2000,3000
kubectl exec sec-demo -- ps                 # processes run as 1000
kubectl exec sec-demo -- ls -ld /data       # group 2000 (fsGroup)
kubectl exec sec-demo -- touch /data/ok     # works
kubectl exec sec-demo -- touch /ro-test     # fails: read-only root filesystem
```

Change `runAsUser` at container level to `2000`, recreate the pod and check `id` again: the container setting wins.

## Clean up

```bash
kubectl delete namespace rbac-lab
kubectl delete clusterrole node-reader && kubectl delete clusterrolebinding app-node-reader
kubectl delete csr jane
kubectl config delete-context jane && kubectl config delete-user jane
kubectl delete rolebinding pod-viewer-all -n default && kubectl delete role pod-viewer -n default
kubectl delete pod sec-demo
```

## Done when

- [ ] Part 1 takes you under 3 minutes, including the `auth can-i` checks.
- [ ] Each other part takes under 5 minutes, using `--dry-run=client -o yaml` when you want a manifest.
- [ ] You know the difference between **authentication** (cert/token: who are you?) and **authorization** (RBAC: what may you do?).
