# Lesson 10 lab · Using NetworkPolicies

> [⬅️ Lesson 10 notes](README.md)

**Task (from the course):**

1. Run a web server named `lab10-server` in the namespace `restricted`, using the `nginx` image, and expose it with a Service.
2. In the `default` namespace, start two pods `sleepybox1` and `sleepybox2`, both from the `busybox` image, running `sleep 3600`.
3. Create a NetworkPolicy that limits incoming traffic to `restricted` so that **only `sleepybox1` from `default`** has access. All other access is forbidden.

> Needs a CNI that enforces policy. Calico (used by this repo's lab-setup) does.

## Solution (exam style, imperative)

### 1 · Web server in `restricted`

```bash
kubectl create ns restricted
kubectl run lab10-server -n restricted --image=nginx:1.26 --labels=app=lab10-server
kubectl expose pod lab10-server -n restricted --port=80
kubectl get pod,svc -n restricted
```

### 2 · Two client pods in `default`

```bash
kubectl run sleepybox1 --image=busybox:1.36 --labels=app=sleepybox1 -- sleep 3600
kubectl run sleepybox2 --image=busybox:1.36 --labels=app=sleepybox2 -- sleep 3600
kubectl wait --for=condition=Ready pod/sleepybox1 pod/sleepybox2 -n default --timeout=90s
kubectl get pods --show-labels
```

> `kubectl run` without `--labels` gives the pod the label `run=<name>`. Either label works, as long as the policy uses the same one.

Before the policy, both can reach the server. Use the **FQDN**: the server is in another namespace.

```bash
kubectl exec sleepybox1 -- wget --spider --timeout=1 http://lab10-server.restricted.svc.cluster.local   # remote file exists
kubectl exec sleepybox2 -- wget --spider --timeout=1 http://lab10-server.restricted.svc.cluster.local   # remote file exists
```

### 3 · The NetworkPolicy

Think it through first:

| Question | Answer |
|---|---|
| Which namespace does the policy go in? | `restricted` (the destination) |
| Which pods does it apply to? | all of them: `podSelector: {}` |
| Which direction? | `policyTypes: [Ingress]` only |
| Who is allowed? | pods `app=sleepybox1` **in** namespace `default`: one `from` item with both selectors (AND) |
| How to select `default`? | its automatic label `kubernetes.io/metadata.name: default` |

Copy the example from the docs page "Network Policies", delete what you do not need (`ipBlock`, `egress`, ports), and fill it in. Try it yourself, then compare:

<details>
<summary>Solution YAML</summary>

```yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-sleepybox1-only
  namespace: restricted
spec:
  podSelector: {}
  policyTypes:
  - Ingress
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: default
      podSelector:
        matchLabels:
          app: sleepybox1
```

</details>

```bash
vim nwp-lab10.yaml                # paste and edit
kubectl apply -f nwp-lab10.yaml
kubectl -n restricted describe networkpolicy allow-sleepybox1-only
```

## Verify

```bash
kubectl exec sleepybox1 -- wget --spider --timeout=1 http://lab10-server.restricted.svc.cluster.local   # remote file exists
kubectl exec sleepybox2 -- wget --spider --timeout=1 http://lab10-server.restricted.svc.cluster.local   # download timed out
```

"bad address" instead of "timed out" is a DNS problem, not the policy: check the name.

## Shortcut: the whole scenario from one file

The repo's manifest builds the same scenario, policy included. Run from the repo root:

```bash
cd unit-3-networking/lesson-10-managing-networking/manifests
kubectl apply -f 05-networkpolicy-lab.yaml
```

## Experiments (this is where you actually learn it)

1. **AND → OR.** Split the `from` item into two list items (add a `-` before `podSelector`). Re-test: now `sleepybox2` gets in too, because every pod in `default` matches the namespace item. Put it back.
2. **Default deny.** Apply `default-deny-ingress` from [`06-networkpolicy-patterns.yaml`](manifests/06-networkpolicy-patterns.yaml) in a scratch namespace with a web pod; confirm everything is blocked.
3. **Egress + DNS.** Apply `default-deny-egress-allow-dns`; confirm `nslookup kubernetes.default` still works from a pod in `netpol-demo`, and a `wget` to any other pod does not.

```bash
kubectl create ns netpol-demo
kubectl apply -f unit-3-networking/lesson-10-managing-networking/manifests/06-networkpolicy-patterns.yaml   # path from the repo root
kubectl run web -n netpol-demo --image=nginx:1.26 --labels=app=web
kubectl run client -n netpol-demo --image=busybox:1.36 -- sleep 3600
kubectl exec -n netpol-demo client -- nslookup kubernetes.default        # works (DNS allowed)
kubectl exec -n netpol-demo client -- wget --spider --timeout=1 http://lab10-server.restricted.svc.cluster.local   # blocked by egress deny
```

## Troubleshooting checklist

- `kubectl get netpol -A` and `kubectl describe netpol <name> -n <ns>`: which pods does `podSelector` actually match? `kubectl get pods --show-labels`.
- Is the policy in the namespace of the **destination** pod (for ingress)?
- Does your CNI enforce policy? If a deny policy changes nothing, it does not.

## Clean up

```bash
kubectl delete ns restricted netpol-demo
kubectl delete pod sleepybox1 sleepybox2
rm -f nwp-lab10.yaml
```

## Done when

- [ ] You wrote the namespace+pod policy from scratch in under 5 minutes.
- [ ] You can say, from reading a policy, whether a `from` is an AND or an OR.
