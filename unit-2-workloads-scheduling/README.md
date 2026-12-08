# Unit 2 · Workloads & Scheduling

> **Exam domain:** Workloads & Scheduling, **15 %**. Helm and Kustomize also count toward Cluster Architecture, Installation & Configuration (25 %). · **Course:** Unit 2, lessons 6-8.

Short on exam weight, long on exam *speed*: most tasks here are "generate YAML with an imperative command, edit three lines, apply". The unit covers the workload controllers, the two templating tools the exam names (Helm and Kustomize), and every way to influence where the scheduler puts a pod.

## 🗺️ How the three lessons fit together

Lesson 7 decides **how the YAML is produced**, lesson 6 decides **what runs** (which controller keeps the pods alive), and lesson 8 decides **where it runs** and whether it is allowed to run at all.

```mermaid
flowchart LR
  subgraph L7["Lesson 7: package"]
    H["Helm chart<br/>+ values"]
    KZ["Kustomize<br/>base + overlay"]
  end
  subgraph L6["Lesson 6: run"]
    WL["Deployment, DaemonSet,<br/>StatefulSet, HPA"]
    PODS["pods with init<br/>and sidecar containers"]
  end
  subgraph L8["Lesson 8: place"]
    ADM["namespace admission:<br/>LimitRange, ResourceQuota"]
    SCH["kube-scheduler:<br/>filter and score"]
    NODE["node chosen:<br/>labels, taints, resources"]
  end
  H --> WL
  KZ --> WL
  WL -->|"controllers create"| PODS
  PODS --> ADM --> SCH --> NODE
```

## 🎯 You are done with this unit when

- [ ] You can create a Deployment, DaemonSet, and StatefulSet from memory (imperative + `--dry-run=client -o yaml`).
- [ ] You can add an init container and a native sidecar to a pod spec in under 3 minutes.
- [ ] You can taint a node, schedule a pod onto it with a toleration, and remove the taint.
- [ ] You can install, upgrade, roll back and template a Helm release, and apply a Kustomize overlay.
- [ ] You set a ResourceQuota + LimitRange and explain why a pod got rejected.

## 📖 Lessons

| Lesson | Topics | Course lab | Extra labs |
|---|---|---|---|
| [6 · Deploying Kubernetes Applications](lesson-06-deploying-kubernetes-applications/README.md) | Deployments, DaemonSets, StatefulSets, bare pods, init containers, scaling, HPA, sidecars | [Running a DaemonSet](lesson-06-deploying-kubernetes-applications/lesson-6-lab-running-a-daemonset.md) | [Scaling and the HPA](lesson-06-deploying-kubernetes-applications/extra-lab-scaling-and-autoscaling.md) |
| [7 · Using Templating Tools](lesson-07-using-templating-tools/README.md) | multi-resource YAML, **Helm** (repos, install, values, template, upgrade, rollback), **Kustomize** (base + overlays) | [Managing applications with Helm](lesson-07-using-templating-tools/lesson-7-lab-managing-applications-with-helm.md) | [Kustomize](lesson-07-using-templating-tools/extra-lab-kustomize.md) |
| [8 · Managing Scheduling](lesson-08-managing-scheduling/README.md) | scheduler process, nodeSelector, affinity / anti-affinity, **taints and tolerations**, requests/limits, ResourceQuota, LimitRange, PriorityClass | [Configuring taints](lesson-08-managing-scheduling/lesson-8-lab-configuring-taints.md) | [Quota, LimitRange, priority](lesson-08-managing-scheduling/extra-lab-resources-quota-and-priority.md) |

## ⚠️ Common mistakes (unit-wide)

- Forgetting a DaemonSet **does not** run on the (tainted) control plane unless it tolerates the taint.
- Leaving a taint behind and wondering why later pods go `Pending`. Always remove it.
- A compute quota with no pod `requests`/`limits` and no LimitRange rejects every pod.
- Selector labels in a Deployment must match the pod template labels, and they are immutable.
- `kubectl scale` on a StatefulSet scales **down in reverse order**, one at a time.
