# The model service on chudmax: a C4 map

One graphics card, one model, and everything in the house that wants an answer from it. Since 2027-01-01 the model
server (the Strata engine) is a pod in this repository's k3s cluster, beside the chat page (the Strata page), which
already was one. Before that it was a program in a terminal that a person had to start.

The point of the move: after a boot the model comes back by itself. The point that did not change: the human can still
take the card back and start an engine by hand, to test a release.

This page draws that service seven times, each time for a different reader, after Simon Brown's
[C4 model](https://c4model.com): three levels of zoom (context, containers, components) and four supplementary views.
The manifests are in [`k8s/clusters/chudmax/engine/`](../k8s/clusters/chudmax/engine/), and the commands to build it are
in the cluster README's [First start](../k8s/clusters/chudmax/README.md#first-start).

| View | For | It answers |
|---|---|---|
| [Context](#context) | Everybody, technical or not. | what is this, who uses it, and what does it depend on? Nothing here needs Kubernetes to read. |
| [Containers](#containers) | Anyone technical, inside or outside the project. | what are the running parts, what is each one for, and who talks to whom? |
| [Inside the engine pod](#inside-the-engine-pod) | Whoever changes the pod or has to debug it: us, and anyone copying the manifest. | what are the parts of this one pod, and which part does which job? |
| [Where it is written](#where-it-is-written) | Whoever has to change it or rebuild it. | where do I look, and what would I have to make again by hand? |
| [Deployment](#deployment) | Whoever operates the box. | what runs where, what starts it, and what shares the machine with the model? |
| [A boot, step by step](#a-boot-step-by-step) | Whoever is woken when the model does not answer. | in what order does it come back, how long should each step take, and where can it stop? |
| [The card switch](#the-card-switch) | The human, before testing a release, and any agent asked to help. | what must happen in which order, and what goes wrong if it does not? |

## Rules in force

- One card, one holder: the pod or an engine on the host, never both.
- Who has the card is the pod count: 1 is the pod, 0 is the host or nobody. It is not in Git. Change it with
  `kubectl scale` only.
- The image is pinned by digest and never updates itself. No tag is `latest`.
- The keys, the tool lists, the node's address and the models volume are made by hand, in no repository.
- A restart of the engine interrupts Hermes, the house's agent: ask first.
- Only the human starts or stops an engine on the host, and runs anything as root.

## Shown on 2027-01-01, and not shown yet

Shown:

- It serves from the pod since 11:18 EST. Hermes answered at once, at the address he always used. The Strata page's
  setting did not change either; no chat through it was recorded that day.
- After a reboot it served again in 3 min 4 s, with no hands.
- The terminal monitor works through `kubectl exec`.
- All three tool sets answered from the engine's built-in chat page: tickets, Mecris readings and Strata's own.

Not shown yet:

- The switch to the host and back, and the pod's start-up check (`card-guard`) waiting for a busy card.
- A reboot with the count at 0.
- Recovery from a dead freeze: the board's watchdog does not fire.

## Context

**The model service: who asks it, and what it needs from outside.** The system in focus is the thing that turns a question into an answer: Strata, serving one model from the box's one card. Everything else here either asks it or feeds it.

**For:** Everybody, technical or not. It answers: what is this, who uses it, and what does it depend on? Nothing here needs Kubernetes to read.

![The model service: who asks it, and what it needs from outside](c4/context.svg)

Key: brown, with a head: a person; grey: outside this system; rust: in focus; dashed arrow: happened once.

Worth knowing at this level:

- Strata is an open-source program that serves large models from a small card. We run releases of our own fork, kingdonb/Strata, which follows upstream and carries a few changes of ours. "The engine" is Strata serving a model; "the Strata page" is a separate chat page in front of it.
- The model is Mistral's NemoChonk Nano (95B, the Compact file, 35.5 GiB). Part of it sits on the card and the rest in ordinary memory, so it runs on a 16 GB card. Which model is served is written in the pod's manifest (FAMILY, MODEL, MODEL_PATH).
- Hermes is the house's agent. He is drawn outside because he is a separate system with his own releases. He runs in the same cluster, and on 2027-01-01 each of his requests carried about 112,000 to 114,000 tokens.
- Nothing outside the home network reaches the model service, the Strata page or Hermes. The router forwards one port, 80, to the gateway, and that listener admits only Flux's webhook receiver and a certificate challenge. Hermes reaches out to Telegram; Telegram does not reach in.

## Containers

**Two Strata pods, one card: what runs, and how a chat reaches the model.** The Strata page is the chat page and holds no card. The Strata engine is the model server and holds all of it. Everything inside the cluster that wants the model (the Strata page, Hermes) goes through one small Service that points at port 8080 on the node. Coding agents on another computer and the engine's built-in page use that port directly. Either way it does not matter whether the pod or an engine on the host is serving.

**For:** Anyone technical, inside or outside the project. It answers: what are the running parts, what is each one for, and who talks to whom?

![Two Strata pods, one card: what runs, and how a chat reaches the model](c4/container.svg)

Key: grey: outside this system; brown, with a head: a person; green: hardware and its driver; dark blue: a running part; rust: in focus; dark blue, drum: a data store; peach, dashed border: made by hand, in no repository; orange: on the host, outside Kubernetes; dashed arrow: the other place the pointer can lead, when the engine on the host serves.

Worth knowing at this level:

- "Container" is C4's word for a separately running thing: here, a pod or a program on the host. It is not a Docker container. The engine pointer is not a running thing either; it is drawn because every call from inside the cluster goes through it.
- Three names to keep apart: strata-engine is the model server's pod; chudmax-engine is only the pointer to it, named when the engine ran outside the cluster; and the Flux layer called engine holds the pod and the device plugin.
- The engine pod uses the node's own network, so it listens on the node's port 8080, where the engine on the host always listened. That is why the Strata page and Hermes were not reconfigured when the engine moved. The price: no NetworkPolicy applies to it. The key locks the API on that port; the engine's built-in chat page on the same port has no sign-in (level 3).
- While nobody serves (a load, 41 s on 2027-01-01; the switch; a count of 0) nothing listens on port 8080 and a caller gets a refused connection. The Service cannot hide that: it only points.
- Flux reads the repository every minute and re-applies this layer every 10 minutes. The device plugin offers the card to Kubernetes as one nvidia.com/gpu; it cannot see a program on the host using it.
- The engine's built-in chat page and Hermes call the tool servers too. Only the Strata page's line is drawn.
- Hermes's settings still name the model that was served before, and the engine answered him with the model it has. By its code it refuses only a name that looks like another Strata catalog id.
- Also in the cluster and not drawn: the test Hermes and Prometheus's monitor, which both point at the engine pointer (Prometheus's target was down with a 401 on 2027-01-01); and cert-manager, SPIRE, Flagger with the canary of chudmax-web, flux-retro and podinfo, which do not touch the model path.

## Inside the engine pod

**The strata-engine pod: what is in it, and what each part is trusted to do.** One image, used twice: once as a guard that waits for the card, once as the engine. The image is the fork's 0.2.49 release for CUDA 13, pinned by digest. It runs as root with every capability dropped.

**For:** Whoever changes the pod or has to debug it: us, and anyone copying the manifest. It answers: what are the parts of this one pod, and which part does which job?

![The strata-engine pod: what is in it, and what each part is trusted to do](c4/component.svg)

Key: grey: outside this system; brown, with a head: a person; light blue: a component; green: hardware and its driver; dark blue, drum: a data store; peach, dashed border: made by hand, in no repository.

Worth knowing at this level:

- Reading order: the kubelet runs the guard first and, when it exits 0, starts the entrypoint, which starts the server. Clients send API calls with the key. The probes read the entrypoint's phase file and then ask the server for its model list, with the key. Not every line is drawn: the server reads the key file from the Secret, and the server and the engine write their settings and logs to /data.
- The guard is a backstop, not a lock. It runs when a pod is made, not when a container restarts, and an engine started on the host in the seconds between the guard and the load is not seen. The ordered steps of the switch are the real control.
- There is no liveness probe on purpose: the entrypoint already ends the container when its server stops answering. The start-up budget is 15 minutes (90 tries, 10 s apart); a slower load is killed and starts over.
- Both probes ask inside the container, and check the phase file first, because on the node's network an engine on the host could answer for the pod.
- The built-in chat page has no sign-in: on 2027-01-01 the page loaded without a key while the API refused one (401). Strata's own 11 tools include install, remove, reset, start and stop, and there is no read-only setting: it is all eleven or none (`"mcp": {"builtin_strata": false}`). Keep the port on a network you trust.
- The key is not copied onto /data. The entrypoint's code would write /data/state/api-key, but that file is not in the pod (looked on 2027-01-01, by file name only). That is why strata monitor needs the key handed to it. The tool list is mounted into /data from its Secret and holds a token for the ticket tools.
- On TERM the entrypoint unloads the model and exits 0; the pod allows 130 s for it. In a trial of this image under Podman a stop took 5 s and the card went back to 2 MiB.
- Measured in the pod: ready 54 to 55 s after the pod is made, about 50 tokens a second, a small picture read in 3.5 s, 44.0 GB of pod memory with page cache. Whether the pod reads pictures on the card was not read from its launch line; in the trial under Podman the same setting did.

## Where it is written

**Which repository holds which piece, and what is in none.** C4's fourth level zooms into one component's code and is optional; for YAML and shell it would repeat the files. This is a supplementary map instead: which public repository holds which piece, and the part that is in no repository, which is the part to remember when the box is rebuilt.

**For:** Whoever has to change it or rebuild it. It answers: where do I look, and what would I have to make again by hand?

![Which repository holds which piece, and what is in none](c4/code.svg)

Key: pale: a file, or a note; rust: in focus; peach, dashed border: made by hand, in no repository; orange: on the host, outside Kubernetes.

Worth knowing at this level:

- How a new release arrives: the fork's workflow builds and pushes an image, and its tag and digest go into engine/strata-engine.yaml by pull request. strata update on the host does not change the pod.
- The host setup is done once, as root: the NVIDIA Container Toolkit (pinned at 1.20.3) and a systemd drop-in that starts k3s after the toolkit has described the card. The commands are in the README's First start.
- A rebuilt box needs the right-hand bottom quarter. Before the engine layer can start: the two engine Secrets, the volume, the model files and the host setup. Before the apps layer can: the pointer's Secret and the page's three. The README's First start and its Secrets section give them as commands.
- The image is not signed. It is pinned by digest and built from the release's signed package feed. Publishing it is not a promise to keep publishing images.
- urmanac/chudmax-mcp is this repository. The pod called chudmax-mcp is something else: the ticket-tools server.

## Deployment

**Where it all runs: one box, three ways of running things.** A C4 deployment diagram maps the running parts onto real machines. Here there is one machine. k3s runs the pods, Podman runs other services of the house, and the host itself keeps the driver and the stopped hand-started engine.

**For:** Whoever operates the box. It answers: what runs where, what starts it, and what shares the machine with the model?

![Where it all runs: one box, three ways of running things](c4/deployment.svg)

Key: rust: in focus; dark blue: a running part; grey: outside this system; green: hardware and its driver; orange: on the host, outside Kubernetes; dark blue, drum: a data store; dashed arrow: the other holder of the card, stopped now.

Worth knowing at this level:

- Colour shows what belongs to the model service: the engine pod, the Strata page, and the engine on the host. The grey pods share the cluster with it.
- The pods and the other services came back by themselves after the reboot of 2027-01-01. An engine started by hand on the host would not have: that was the reason for the move.
- What ties the engine pod to this machine: the card, reached through the nvidia runtime, and the disk, where it reads the model files from a hostPath volume and writes /data.
- Nothing resets this box when it freezes dead. The board's watchdog arms and never counts down. A lock-up the kernel can see is now set to panic and reboot; no crash was tried.
- Two pods use the host's network, the engine and Traefik, so NetworkPolicies do not hold them back. The key locks the engine's API; its built-in chat page has no sign-in. The Strata page has its own key.
- The only copy of several things is on this disk: Hermes's volume (except what he pushes to his own repository), the hand-made Secrets, the engine's settings on the host, and the data of the other services on this box. The models can be downloaded again.

## A boot, step by step

**What happens at a boot: the reboot of 2027-01-01, step by step.** A timeline in the spirit of a C4 dynamic diagram: each box is a step, coloured by the part that acts in it. This is the run that proved the move: the box went down at 11:45:45 and the pod was ready again at 11:48:49, with nobody touching it.

**For:** Whoever is woken when the model does not answer. It answers: in what order does it come back, how long should each step take, and where can it stop?

![What happens at a boot: the reboot of 2027-01-01, step by step](c4/boot.svg)

Key: orange: on the host, outside Kubernetes; green: hardware and its driver; dark blue: a running part; light blue: a component; rust: in focus; pale: a file, or a note.

Worth knowing at this level:

- Why the old pod was rejected is our reading, not proven: the message was "no healthy devices present", and the timing fits the kubelet asking before the plugin had registered the card.
- The bottom row is what could go differently. The dead pod was seen at this boot. A dead freeze that needed the power cut was seen on 2026-12-31. The count at 0 and the slow load are expectations from reading the manifests.
- To clean up after a boot: `kubectl -n chudmax-releases delete pod <the dead one>`.

## The card switch

**Whose turn is it: handing the card to the host and back.** The host workflow stays: a new Strata release is still tried by hand, with strata update and strata launch. The switch is six steps in a fixed order. It is written down and has not been rehearsed with the pod yet.

**For:** The human, before testing a release, and any agent asked to help. It answers: what must happen in which order, and what goes wrong if it does not?

![Whose turn is it: handing the card to the host and back](c4/switch.svg)

Key: dark blue: a running part; brown, with a head: a person; rust: in focus; green: hardware and its driver; orange: on the host, outside Kubernetes; pale: a file, or a note.

Worth knowing at this level:

- To the host: 1. `kubectl -n chudmax-releases scale deploy/strata-engine --replicas=0`. 2. The Deployment ends the pod: wait until it is gone (`kubectl -n chudmax-releases wait --for=delete pod -l app.kubernetes.io/name=strata-engine --field-selector=status.phase!=Failed,status.phase!=Succeeded --timeout=150s`) and nvidia-smi shows 2 MiB. 3. strata launch in tmux. If it says the port is in use, or offers another port, stop: the pod is still there.
- Back to the pod: 4. stop the engine on the host, 5. `scale --replicas=1`, 6. the new pod's guard finds the card free and the engine loads.
- The trap: with the count still at 1, stopping and restarting an engine on the host loses the card to the pod within seconds. Hence step 1 before step 3.
- The other trap: a count left at 0 stays 0, through a reboot too, and then Hermes has no model. Flux will not fix it. That is deliberate: a test session on the host is never interrupted.
- Between the two holders nobody serves, and callers get a refused connection. A restart of either engine interrupts Hermes, so ask first.
- Not tried yet: all of it. The guard has only ever been seen finding the card free.

## Changing the map

The seven pictures are drawn from one JSON model inside [`c4/model-service.html`](c4/model-service.html). GitHub shows
that file as source, so clone the repository, or download the file, and open it in a browser. The tabs are the views, a
box marked ⤵ zooms in, and "Edit the model and draw your own" changes the drawing in the tab. "Download this level as
SVG" saves the view under the name it has in `c4/`, for example `context.svg`. The page loads nothing from outside. The
words on this page are the model's words, so change both together.

Where a box says "not tried", nobody has tried it.
