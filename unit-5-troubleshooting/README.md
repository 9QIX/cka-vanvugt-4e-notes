# Unit 5 · Troubleshooting

> **Exam domain:** Troubleshooting, **30 %**, the **biggest** domain, and the one with the least course video. · **Course:** Unit 5, lesson 13.

The course teaches the method in under an hour. The *skill* comes from breaking a cluster and fixing it, repeatedly, under a timer. The method, status tables and commands are in the [lesson 13 notes](lesson-13-logging-monitoring-and-troubleshooting/README.md); the drills use [`break.sh`](lesson-13-logging-monitoring-and-troubleshooting/scripts/break.sh).

## 🗺️ The unit in one picture

Every failure sits at one layer of the cluster, and each layer has its own evidence. Find the layer first, then use the matching tools.

```mermaid
flowchart TB
  L1["Access: DNS, Ingress, Service, endpoints"] -->|"tools"| T1["describe ingress and svc, endpointslices, curl from a test pod"]
  L2["Workload: pod phases and container states"] -->|"tools"| T2["get, describe, events, logs --previous, exec, debug"]
  L3["Node: kubelet, containerd, pressure, certs"] -->|"tools"| T3["describe node, systemctl, journalctl, df, crictl"]
  L4["Control plane: static pods"] -->|"tools"| T4["crictl ps -a, crictl logs, /etc/kubernetes/manifests"]
  L1 --> L2 --> L3 --> L4
  M["Monitoring: metrics-server"] -->|"tools"| T5["k top nodes, k top pods"]
```

## 🎯 You are done with this unit when

- [ ] You can name the first three commands you run for *any* failing workload without thinking.
- [ ] You fixed every scenario in [`break.sh`](lesson-13-logging-monitoring-and-troubleshooting/scripts/break.sh) **without** reading the solutions.
- [ ] You can bring a node from `NotReady` to `Ready` using only `systemctl` and `journalctl`.
- [ ] You can fix the control plane when `kubectl` itself is down (using `crictl` and the static pod manifests).
- [ ] Each scenario takes you **under 7 minutes**.

## 📖 Lessons

| Lesson | Topics | Course lab | Extra labs |
|---|---|---|---|
| [13 · Logging, Monitoring, and Troubleshooting](lesson-13-logging-monitoring-and-troubleshooting/README.md) | monitoring resources, the troubleshooting flow, applications, cluster nodes, application access | [Troubleshooting nodes](lesson-13-logging-monitoring-and-troubleshooting/lesson-13-lab-troubleshooting-nodes.md) | [The method, on broken apps](lesson-13-logging-monitoring-and-troubleshooting/extra-lab-troubleshooting-method.md), [Break and fix drills](lesson-13-logging-monitoring-and-troubleshooting/extra-lab-break-and-fix.md), [SOLUTIONS](lesson-13-logging-monitoring-and-troubleshooting/SOLUTIONS.md) (spoilers) |

## ⚠️ Common mistakes (unit-wide)

- Fixing the **symptom** (recreating the pod) instead of the cause.
- Reading `describe` from the top. **Events are at the bottom.**
- Forgetting `--previous` for a crash-looping container.
- Editing a static pod manifest in place and leaving a backup copy *inside* `/etc/kubernetes/manifests/` (the kubelet runs every file there).
- Spending 15 minutes on one task. Past 7 minutes: flag it and move on.
