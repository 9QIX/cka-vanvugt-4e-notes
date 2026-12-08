# Unit 6 · Sample Exams

> **Exam domains:** all five · **Course:** Unit 6 (sample exam instructions, sample exam 1, sample exam 2, course summary).
> [⬅️ Lesson 13](../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) · [🏠 Home](../README.md)
>
> The two exams in this folder are **original**: written for this repo, in the style of the CKA (hands-on, task-based, weighted). They are **not** the course's questions and **not** real exam questions. Never share or ask for real exam content; that is against the exam rules.

This unit follows the course's Unit 6 layout: first how to prepare and run a sample exam, then two full exams, then a summary of what to have nailed before you book.

## 🧭 Context: where this unit fits

- Units 1-5 teach each skill on its own. This unit tests them **mixed, under a clock**, the way the real exam does: about 15-20 hands-on tasks in 2 hours, each in its own cluster context.
- The exam rewards **speed and verification** as much as knowledge: generating YAML, using the docs well, and checking your result before moving on.
- Treat a practice exam as a **diagnostic**: the score matters less than the list of tasks that were slow or wrong, which sends you back to a specific lesson.

```mermaid
flowchart LR
  L["Lessons 1-13<br/>one skill at a time"] --> E["Practice exam<br/>2 h, mixed tasks"]
  E --> S{"Score >= 66 %<br/>and no task > 7 min?"}
  S -- no --> R["Redo list:<br/>back to the lesson"]
  R --> L
  S -- yes --> K["killer.sh simulator"]
  K --> B["Book the exam"]
```

### How the exam weights the domains

```mermaid
pie showData
  title CKA domain weights
  "Troubleshooting" : 30
  "Cluster architecture, installation and configuration" : 25
  "Services and networking" : 20
  "Workloads and scheduling" : 15
  "Storage" : 10
```

### Exam-day strategy for every task

```mermaid
flowchart TB
  A["Read the task"] --> B["Run the context command<br/>shown in the task"]
  B --> C{"Do I know how?"}
  C -- yes --> D["Imperative command<br/>or $do > taskN.yaml"]
  C -- "need syntax" --> E["kubectl explain or -h<br/>then kubernetes.io example"]
  E --> D
  D --> F["Apply"]
  F --> G["Verify: get, describe,<br/>logs, curl, auth can-i"]
  G --> H{"Correct and<br/>under ~7 min?"}
  H -- yes --> I["Next task"]
  H -- "stuck" --> J["Flag it, move on,<br/>come back at the end"]
  J --> I
```

> 💡 Each task names a cluster context. Running a correct command against the wrong cluster scores zero, so switch context first, every time.

## 🎯 You are done with this unit when

- [ ] You scored **≥ 66 %** on both exams, in 2 hours, docs only.
- [ ] Every task you missed has been redone from a clean snapshot, solution closed, in under 7 minutes.
- [ ] You did the course's own sample exams too, with the course's grading scripts.

## 📖 Contents

| Section | Course video topics | Here |
|---|---|---|
| 6.1 Sample exam instructions | preparing an environment, working through the exams, the grade script | [below](#61-sample-exam-instructions) |
| 6.2 Sample exam 1 | HA cluster, scheduling, init containers, storage, access, NetworkPolicy, quota, static pod, node services, RBAC, taints | [skills map](#62-sample-exam-1-skills-map) · [repo exam 1](exam-1.md) · [solutions](exam-1-solutions.md) |
| 6.3 Sample exam 2 | cluster build, control-plane upgrade, logging sidecar, PVCs, pod logs, performance, scheduling, Ingress, node maintenance, scaling, etcd | [skills map](#63-sample-exam-2-skills-map) · [repo exam 2](exam-2.md) · [solutions](exam-2-solutions.md) |
| 6.4 Course summary | final checklist | [below](#64-course-summary-before-you-book) |
| 6.5 Techniques | every command the solutions use, in current form | [below](#65-techniques-and-commands-from-the-sample-exam-solutions) |

---

## 6.1 Sample exam instructions

### Preparing an environment

| | The course's sample exams | This repo's exams |
|---|---|---|
| Exam 1 nodes | **5 VMs** `control1-3` + `worker1-2`, because one task builds an **HA cluster** | the standard 3-node [lab-setup](../lab-setup/README.md) cluster |
| Exam 2 nodes | 3 VMs `control`, `worker1`, `worker2`, Kubernetes not yet installed (built one minor behind with the course's `setup-kubetools-previousversion.sh`) | 3 nodes built **one minor version behind** (`K8S_MINOR=v1.36`), see [exam 2](exam-2.md) |
| Per node | 2 vCPU, 2 GB RAM, 10 GB disk, network access | same (the Vagrantfile already does this) |
| OS | Ubuntu LTS | Ubuntu **24.04** LTS |
| Also | name resolution between nodes, passwordless `sudo`, SSH keys from the control node to the workers | all three are set up by [lab-setup](../lab-setup/README.md) and the [VMware path](../lab-setup/vmware-workstation/README.md) |

Passwordless sudo, if you build your own VMs: run `sudo visudo` and make the `%sudo` line read `%sudo ALL=(ALL:ALL) NOPASSWD: ALL`.

> 🆕 For the course's 5-node HA exam, the [VMware path](../lab-setup/vmware-workstation/README.md) or your own VMs work better than three Vagrant boxes. HA build notes are in [Lesson 4](../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md).

### Working through an exam

1. **Fresh cluster**: revert the `clean` snapshot ([lab-setup](../lab-setup/README.md)).
2. Run the exam's **Setup** block (creates the prerequisites; the timer is not running yet).
3. Start a **2-hour** timer. Solutions closed. Docs allowed: **kubernetes.io** and **helm.sh** only (the real exam's rule).
4. First thing, set up your shell (see the [cheat sheet](../docs/exam-cheatsheet.md)).
5. Work the tasks in any order. Over ~7 minutes with no progress → flag it and move on. Keep the last 15 minutes for flagged tasks.
6. Stop at 2:00. Score yourself, **then** open the solutions. Read the solutions for the tasks you passed too: there is often a faster way.

### Grading

The course's grade scripts live in its public repo, [github.com/sandervanvugt/cka](https://github.com/sandervanvugt/cka). After a course sample exam, on the control node:

```bash
git clone https://github.com/sandervanvugt/cka && cd cka   # skip if already cloned
./exam1-grade.sh      # or ./exam2-grade.sh; each sources labs/examN-taskM.sh and prints a score + PASS/FAIL
```

> ⚠️ The scripts find nodes **by name**: exam 1 expects `control1`, `control2`, `control3`, `worker1`, `worker2`; exam 2 expects `control`, `worker1`, `worker2`. They also check fixed file paths such as `/tmp/etcdbackup`, `/tmp/failingdb.log` and `/tmp/load.txt`. On this repo's `cp1/w1/w2` cluster those checks fail even when your work is right, so build the course exams on VMs named the course's way. The scripts' pass line is 70 % (the real exam is 66 %).

This repo's own exams are self-scored instead:

| Rule | |
|---|---|
| Each task has a weight (percent). Full marks only if the **verification** passes. | |
| Partial credit: you may give yourself half the weight when the object exists but one requirement fails. | |
| Pass mark | **66 %** |

A pass on a practice exam is a good sign, not a guarantee. Record your results:

| Date | Exam | Score | Slowest tasks | Weak domains |
|---|---|---|---|---|
| | repo 1 | | | |
| | repo 2 | | | |
| | course 1 | | | |
| | course 2 | | | |

---

## 6.2 Sample exam 1: skills map

The skill each course task tests, where it is taught, and where to drill it in this repo.

| Skill | Lesson notes | Drill here |
|---|---|---|
| Configure an HA control plane | [Lesson 4](../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md) | build it on 5 VMs (not in the repo exams) |
| Schedule a pod onto a specific node | [Lesson 8](../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) | [lab](../unit-2-workloads-scheduling/lesson-08-managing-scheduling/lesson-8-lab-configuring-taints.md) |
| Application initialization (init containers) | [Lesson 6](../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) | exam 1 · task 5 |
| Persistent storage (PV, PVC, pod) | [Lesson 11](../unit-4-storage/lesson-11-managing-storage/README.md) | exam 1 · task 6 |
| Application access (Services, Ingress) | [Lesson 9](../unit-3-networking/lesson-09-managing-application-access/README.md) | exam 1 · task 9 |
| Secure network traffic (NetworkPolicy) | [Lesson 10](../unit-3-networking/lesson-10-managing-networking/README.md) | exam 1 · task 7, exam 2 · task 6 |
| Namespace quota | [Lesson 8](../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) | exam 1 · task 8 |
| Static pod | [Lesson 3](../unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/README.md) | exam 1 · task 3 |
| Troubleshoot node services | [Lesson 13](../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) | exam 1 · task 10 |
| Cluster access (RBAC, users) | [Lesson 5](../unit-1-cluster-setup/lesson-05-managing-security-settings/README.md) | exam 1 · task 2, exam 2 · task 2 |
| Taints and tolerations | [Lesson 8](../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) | exam 1 · task 4 |

## 6.3 Sample exam 2: skills map

| Skill | Lesson notes | Drill here |
|---|---|---|
| Build a cluster with kubeadm | [Lesson 2](../unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/README.md) | [Lesson 2 lab](../unit-1-cluster-setup/lesson-02-creating-a-kubernetes-cluster-with-kubeadm/lesson-2-lab-building-a-kubernetes-cluster.md) |
| Control-plane upgrade | [Lesson 4](../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md) | exam 2 · task 1 |
| Application logging with a sidecar | [Lesson 6](../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) | [Lesson 6 notes](../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) |
| PersistentVolumeClaims | [Lessons 11-12](../unit-4-storage/README.md) | exam 2 · task 7 |
| Investigate pod logs | [Lesson 13](../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) | exam 2 · task 11 |
| Analyze performance (`kubectl top`) | [Lesson 4](../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md), [Lesson 13](../unit-5-troubleshooting/lesson-13-logging-monitoring-and-troubleshooting/README.md) | `k top pods -A --sort-by=cpu` on your lab cluster |
| Application scheduling | [Lesson 8](../unit-2-workloads-scheduling/lesson-08-managing-scheduling/README.md) | exam 2 · tasks 4 and 9 |
| Ingress | [Lesson 9](../unit-3-networking/lesson-09-managing-application-access/README.md) | exam 1 · task 9, exam 2 · task 5 (Gateway) |
| Prepare a node for maintenance | [Lesson 3](../unit-1-cluster-setup/lesson-03-managing-kubernetes-clusters/README.md) | exam 1 · task 14 |
| Scale applications | [Lesson 6](../unit-2-workloads-scheduling/lesson-06-deploying-kubernetes-applications/README.md) | exam 1 · task 13 (HPA) |
| etcd backup and restore | [Lesson 4](../unit-1-cluster-setup/lesson-04-performing-node-maintenance-tasks/README.md) | exam 1 · task 1, exam 2 · task 12 |

---

## 6.4 Course summary: before you book

- **etcd backup and restore** from memory: `etcdctl snapshot save` with the three cert flags (look the files up in `/etc/kubernetes/pki/etcd/`), then restore into a data dir and point the etcd static pod at it.
- **Upgrade** one minor version, control plane then workers.
- **Troubleshooting** is 30 %: node `NotReady`, broken static pods, Service endpoints, `describe` Events.
- **NetworkPolicy**, **taints/tolerations**, **RBAC**, **PV/PVC** without the docs open.
- Do what the task literally asks (same names, same namespace, same paths), then verify it.

### 🆕 Updated since the course

| Course shows | Do this now | Why |
|---|---|---|
| `apt install etcd-client` for `etcdctl` | install the matching etcd release tools with [`install-etcd-tools.sh`](../lab-setup/scripts/install-etcd-tools.sh) (gives `etcdctl` **and** `etcdutl`) | the distro package can lag far behind the cluster's etcd |
| `etcdctl snapshot restore` | `etcdutl snapshot restore` | the `etcdctl` restore subcommand is deprecated |
| Restore by moving all static pod manifests out, swapping `/var/lib/etcd`, moving them back | still works; the alternative is restoring to a **new** data dir and editing the `etcd-data` hostPath in `etcd.yaml` | the new-dir method never touches the original data |
| Ubuntu 22.04 or later | Ubuntu 24.04 | current LTS used by this repo |
| Upgrade by editing `kubernetes.list` from `v1.30` to `v1.31` | same method, one minor up from the version you run (e.g. `v1.36` → `v1.37`) | pkgs.k8s.io has one repo per minor |
| A Calico manifest URL from docs.projectcalico.org | Calico via the Tigera operator (what [`10-control-plane.sh`](../lab-setup/scripts/10-control-plane.sh) does) | the single-manifest URL moved; the operator is the documented install |
| Logging "sidecar" as a plain second container | either works on the exam; a **native sidecar** (`initContainers` + `restartPolicy: Always`) starts first and stops last | native sidecars are GA |
| Toleration `operator: Equals` (typo in the video, then fixed) | `operator: Equal` or `operator: Exists` | only those two values are valid |

---

## 6.5 Techniques and commands from the sample exam solutions

The course's exam solutions keep reusing the same reflexes. Every one is worth practising until it is automatic. Current (1.37) forms:

### Exam workflow

| Reflex | Command |
|---|---|
| Save each task's YAML under the task number, so you can find it again to verify at the end | `k run web --image=nginx $do > task2.yaml` (with `export do="--dry-run=client -o yaml"`) |
| Turn on tab completion if the shell lacks it | `source <(kubectl completion bash)` |
| Let `-h` give you the example line, then edit it | `k create quota -h`, `k create role -h`, `k create rolebinding -h`, `k create ingress -h`, `k set resources -h`, `k autoscale -h` |
| Look up a field instead of guessing | `k explain pv.spec.persistentVolumeReclaimPolicy` |
| Prove scheduling isn't luck: cordon the other nodes, apply, check, **then uncordon** | `k cordon w1 w2` · `k get pod -o wide` · `k uncordon w1 w2` |
| Positive **and** negative test for a NetworkPolicy | `k exec -n access client -- wget --spider --timeout=1 web.restricted.svc.cluster.local` from an allowed pod, then from a pod that should be blocked |
| Running commands from shell history | re-read the line first: wrong namespace or name is the classic slip |

### Command reference

| Command | What it does |
|---|---|
| `sudo kubeadm init --control-plane-endpoint <VIP>:6443 --upload-certs` | first control plane of an HA cluster behind a load balancer / virtual IP |
| `sudo kubeadm join <VIP>:6443 --token … --discovery-token-ca-cert-hash … --control-plane --certificate-key …` | extra control-plane node (the init output prints this line) |
| keepalived (virtual IP) + HAProxy in front of the API servers | the HA load balancer; the course provides a setup script; check the interface name in `keepalived.conf` matches `ip a` and `ping` the VIP before `kubeadm init`. On the exam it is pre-built |
| `ssh-keygen` · `ssh-copy-id user@node` | key-based SSH between nodes (needs working names in `/etc/hosts`) |
| `git clone <repo>` | the course clones its setup-scripts repo on every node; here, use [lab-setup](../lab-setup/README.md) |
| `sudo vim /etc/apt/sources.list.d/kubernetes.list` | switch the pkgs.k8s.io repo to the next minor before an upgrade |
| `sudo apt update && apt-cache madison kubeadm` | list the exact package versions available (e.g. `1.37.x-1.1`) |
| `sudo apt-mark unhold kubeadm && sudo apt install -y kubeadm=1.37.x-1.1 && sudo apt-mark hold kubeadm` | upgrade kubeadm first |
| `sudo kubeadm upgrade plan` · `sudo kubeadm upgrade apply v1.37.x` | check, then upgrade the control plane (apply takes the plain version, no `-1.1`) |
| same unhold/install/hold for `kubelet kubectl` · `sudo systemctl daemon-reload && sudo systemctl restart kubelet` | finish the node, between `drain` and `uncordon` |
| `sudo crictl ps \| grep etcd` | confirm etcd stopped (manifests moved out) or is back, during a restore |
| `sudo mv /etc/kubernetes/manifests/*.yaml /etc/kubernetes/` · and back | course restore method: stop all control-plane static pods while swapping the data dir |
| `k get all` | quick view; shows the Deployment, ReplicaSet and pods (e.g. an init container stuck in `Init:0/1`) |
| `k run failingdb --image=mariadb` · `k get pods -w` · `k logs failingdb` | a pod that fails on purpose (missing required env), read why from its logs; `k logs --previous` shows the last crashed run |
| `k get node cp1 -o yaml \| grep -A3 taints` | read the exact taint key and effect before writing a toleration |
| `k taint node w2 type=db:NoSchedule` | only pods tolerating `type=db` may land on `w2` |
| `k label node w1 storage=ssd` + `nodeSelector: {storage: ssd}` | pin a pod to labelled nodes |
| `k create deploy web --image=nginx --replicas=3` · `k expose deploy web --port=80 --type=NodePort` | Deployment + NodePort Service |
| `k edit svc web` → set `spec.ports[0].nodePort: 32567` | fixed NodePort (or generate YAML and set it before applying) |
| `k expose pod web --port=80 --type=NodePort --name=web-svc` | `--name` sets the Service name (default is the pod's name) |
| `k create ingress simple --rule="host/path=svc:80"` · `k describe ingress simple` | Ingress resource; `describe` shows the backend endpoints even without a controller |
| `k create quota q -n limited --hard=pods=5,requests.memory=1Gi` | namespace quota; with a `requests.memory` quota every new pod must declare a memory request (add `limits.memory` only if the task asks, then pods need limits too) |
| `k set resources deploy web -n limited --requests=memory=32Mi` | add requests to an existing Deployment |
| `k create role r -n access --verb=create --resource=pods,deployments,daemonsets,statefulsets` | Role over several resources |
| `k create sa app -n access` · `k create rolebinding rb -n access --role=r --serviceaccount=access:app` | ServiceAccount and its binding; set `serviceAccountName: app` in the pod |
| `k autoscale deploy web --min=2 --max=6 --cpu-percent=80` · `k get hpa` | HorizontalPodAutoscaler |
| `k drain w2 --ignore-daemonsets --delete-emptydir-data --force` · `k uncordon w2` | maintenance: evict everything, then return the node |
| `sudo systemctl status kubelet` · `sudo systemctl enable --now kubelet` | node `NotReady` because the kubelet is stopped |
| `k logs failingdb \| grep '^ERROR' > /tmp/failingdb.log` | write matching log lines to a file (check the case the task uses) |
| `k top pods -A --sort-by=cpu` | busiest pod; needs metrics-server with `--kubelet-insecure-tls` on kubeadm labs ([`install-metrics-server.sh`](../lab-setup/scripts/install-metrics-server.sh) adds it) |
| StorageClass with `allowVolumeExpansion: true` · edit PVC `resources.requests.storage` | PVC resize; the PVC's class must allow expansion. With hostPath no real resize happens; the request field changes (`k get pvc -o yaml`) |
| `persistentVolumeReclaimPolicy: Delete` | PV removed when its claim goes away (default for static PVs is `Retain`) |
| `k exec -it pod -c container -- sh` | shell into one container of a multi-container pod |
| `while true; do date >> /output/date.log; sleep 60; done` | "run every minute" loop for a busybox container |

## 📖 Key terms

| Term | Meaning |
|---|---|
| Context | the cluster + user + namespace triple in kubeconfig; each exam task tells you which one to use |
| Imperative command | `kubectl create/run/expose ...`: creates an object without writing YAML; fastest when it covers the task |
| `$do` | shell variable for `--dry-run=client -o yaml`, to generate YAML you then edit |
| Weight | the share of the total score a task is worth; spend time in proportion |
| Flagging | marking a task to revisit; the exam UI supports it |
| Verification | proving the result with a read command before moving on |
| Pass mark | 66 % on the CKA (the course's grade scripts use 70 %) |
| killer.sh | the exam simulator included with the exam purchase; harder than the exam |
| Allowed docs | kubernetes.io/docs, kubernetes.io/blog and helm.sh/docs; check the candidate handbook for the current list |

## ✅ Self-check

<details><summary>Q: You have 40 minutes left and three tasks: a 4 % RBAC task, a 10 % node troubleshooting task you are stuck on, and a 7 % NetworkPolicy task. What order?</summary>

A: Do the ones you can finish quickly first (RBAC, then NetworkPolicy), banking 11 %, then return to the troubleshooting task with the time left. Never let one stuck task eat the time for several solvable ones.
</details>

<details><summary>Q: Why save generated YAML as task7.yaml instead of applying it straight from the pipe?</summary>

A: So you can find it, fix it and re-apply it in seconds, and re-check it during the final review. It also makes partial work recoverable when you return to a flagged task.
</details>

<details><summary>Q: A task asks for a Deployment in namespace "limited". You created it in "default". Does it score?</summary>

A: No. Graders check names, namespaces and paths literally. Delete it and recreate it with `-n limited`.
</details>

<details><summary>Q: Your NetworkPolicy allows the intended client. Is the task verified?</summary>

A: Only half. Also prove that a client which should be blocked times out: test from the wrong namespace and from a pod without the label.
</details>

<details><summary>Q: The course's grade script fails a task you are sure you solved on cp1/w1/w2. Why?</summary>

A: The scripts look nodes up by the course's names (`control`, `worker1`, `worker2` and so on). Build the course exams on VMs with those names.
</details>

## 🔗 References

- [CKA certification page (Linux Foundation)](https://training.linuxfoundation.org/certification/certified-kubernetes-administrator-cka/): current curriculum, domains and exam details
- [kubectl Quick Reference](https://kubernetes.io/docs/reference/kubectl/quick-reference/): aliases, completion and the common commands
- [kubectl command reference](https://kubernetes.io/docs/reference/kubectl/generated/kubectl/): every subcommand and flag
- [Configure access to multiple clusters](https://kubernetes.io/docs/tasks/access-application-cluster/configure-access-multiple-clusters/): contexts and kubeconfig
- [Helm docs](https://helm.sh/docs/): the other site allowed during the exam
- [The course's public repo](https://github.com/sandervanvugt/cka): grade scripts for the course's sample exams

## After the exam: the redo loop

For every task you missed or took > 7 minutes:

1. Read the solution **once**.
2. Wait a day.
3. Redo that task from a clean state, solution closed. Time it.
4. Only count it done when it is clean **and** under 7 minutes.

## Beyond this repo

- The official **killer.sh** simulator sessions come with the exam purchase. Treat them as the final gate: they are harder than the exam.
- Read the current **CKA curriculum** and **candidate handbook** from the Linux Foundation before booking. Domain weights and the Kubernetes version change.
