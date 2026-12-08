# Lesson 9 lab · Managing networking (Services, Ingress, port-forward)

> [⬅️ Lesson 9 notes](README.md)

**Task (from the course):**

1. Run a Deployment named `apples` with 3 replicas of the `nginx` image.
2. Expose it so that it is reachable on the host name `my.fruit`.
3. Test access with port forwarding.

"Reachable on a host name" means an Ingress rule (or a Gateway API route, see the [extra lab](extra-lab-gateway-api.md)), which needs an Ingress controller.

## 0 · Ingress controller (lab only; the exam has one ready)

Run from the repo root (needs `helm`):

```bash
bash lab-setup/scripts/install-ingress-controller.sh   # Traefik, NodePort 30080/30443
kubectl get pods -n traefik
kubectl get ingressclass                               # note the class name: traefik
```

## Solution (exam style, imperative)

### 1 · Deployment

```bash
kubectl create deploy apples --image=nginx --replicas=3
kubectl get pods -l app=apples -o wide
```

### 2 · Service + Ingress for `my.fruit`

```bash
kubectl expose deploy apples --port=80                 # ClusterIP is enough behind an Ingress
kubectl get endpointslices -l kubernetes.io/service-name=apples   # 3 pod IPs

kubectl create ingress apples --class=traefik --rule="my.fruit/*=apples:80"
kubectl describe ingress apples                        # backend apples:80 with 3 endpoints
```

> The `/` after the host is required in `--rule`. Forgot `--class` and there is no default IngressClass? The controller ignores the rule. Fix it with `kubectl edit ingress apples` and add `ingressClassName: traefik` under `spec`.

### 3 · Test with port forwarding

Forward a local port to the **controller's** Service, then make `my.fruit` resolve to your own machine:

```bash
kubectl -n traefik get svc                             # the controller Service is "traefik"
kubectl -n traefik port-forward svc/traefik 8080:80 &
echo "127.0.0.1 my.fruit" | sudo tee -a /etc/hosts
curl http://my.fruit:8080                              # Welcome to nginx!
kill %1
```

No sudo, or you do not want to touch `/etc/hosts`? Send the host name as a header instead: `curl -H 'Host: my.fruit' http://127.0.0.1:8080`.

Port-forwarding straight to the app also works, and proves the app answers, but it skips the Ingress:

```bash
kubectl port-forward svc/apples 8081:80 &
curl http://127.0.0.1:8081
kill %1
```

## Verify

```bash
kubectl get deploy apples                              # 3/3 READY
kubectl get ingress apples                             # CLASS traefik, HOSTS my.fruit
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: my.fruit'    http://192.168.56.21:30080/   # 200 (adjust node IP)
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: wrong.fruit' http://192.168.56.21:30080/   # 404
```

## Go further: NodePort and load balancing (declarative)

The repo's manifests build the same app plus a NodePort Service and the Ingress as YAML. Delete the imperative objects first so the names do not clash:

```bash
kubectl delete ingress apples; kubectl delete svc apples; kubectl delete deploy apples
cd unit-3-networking/lesson-09-managing-application-access/manifests
kubectl apply -f 01-apples-and-services.yaml -f 02-ingress.yaml
kubectl get svc apples apples-nodeport

# ClusterIP, from inside the cluster
kubectl run curl --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- http://apples

# NodePort, from outside: any node IP, port 30085
curl http://192.168.56.21:30085              # adjust to one of YOUR node IPs
```

Make each pod identifiable, so you can *see* load balancing:

```bash
for p in $(kubectl get pods -l app=apples -o name); do
  kubectl exec ${p#pod/} -- sh -c 'echo "hello from $(hostname)" > /usr/share/nginx/html/index.html'
done
for i in 1 2 3 4 5 6; do curl -s http://192.168.56.21:30085; done      # a mix of 3 hostnames
```

Generate the Ingress YAML instead of writing it (a good exam habit):

```bash
kubectl create ingress apples2 --class=traefik --rule="my.fruit/*=apples:80" --dry-run=client -o yaml
```

## Troubleshoot

| Symptom | Look at |
|---|---|
| 404 from the controller | host header wrong, or no matching rule: `kubectl describe ingress` |
| 502/503 | Service has no endpoints, or wrong port |
| Ingress has no ADDRESS / nothing answers | wrong or missing `ingressClassName`, controller pods not running |

## Clean up

```bash
kubectl delete -f 02-ingress.yaml -f 01-apples-and-services.yaml   # from the manifests folder
# or, if you skipped "Go further":
kubectl delete ingress apples; kubectl delete svc apples; kubectl delete deploy apples
sudo sed -i '/ my.fruit$/d' /etc/hosts
```

Keep Traefik installed if you want to practise more Ingress; it does not clash with the Gateway controller in the extra lab. To remove it: `helm uninstall traefik -n traefik`.

## Done when

- [ ] `curl http://my.fruit:8080` answers through the Ingress controller.
- [ ] You can explain `port` vs `targetPort` vs `nodePort` without notes.
- [ ] You created an Ingress for a host in under 3 minutes using `kubectl create ingress`.
