# flux-retro's certificate

flux-retro is served over HTTPS at `flux-retro.urmanac.com` by the Gateway's
`websecure` listener (`k8s/clusters/chudmax/infrastructure/configs/gateway.yaml`),
with the certificate in the Secret `flux-system/flux-retro-tls`. That Secret is
not in Git. There is no cert-manager on this cluster yet, so the certificate is
a Let's Encrypt certificate requested by hand with certbot, and it has to be
requested again before it expires: **every 90 days, the first one expires on
2027-03-14.** Renewing at 60 days leaves room for a mistake.

## How it was done the first time (2026-12-14)

Let's Encrypt checks that we control the name with the HTTP-01 challenge: it
fetches `http://flux-retro.urmanac.com/.well-known/acme-challenge/<token>` from
the internet and expects certbot's answer. Traefik holds port 80 on chudmax
itself (`hostNetwork`), so certbot cannot listen there. Instead certbot ran in
a pod, and the Gateway sent only that path to it.

What has to be true first:

- Public DNS resolves `flux-retro.urmanac.com` to the home network's public
  address (it is a CNAME to `chudmax.urmanac.com`), and the home DNS resolves
  it to chudmax.
- The router forwards public port 80 to chudmax port 80. (It already did; see
  "What port 80 exposes" below.)

Then, all with `kubectl` on chudmax:

1. Start a pod with certbot, a Service in front of it, and an HTTPRoute on the
   `web` listener for `flux-retro.urmanac.com` that sends only
   `/.well-known/acme-challenge/` to it. Everything else on that name stays
   404. None of this is in Git, and it is deleted afterwards.

   ```yaml
   apiVersion: v1
   kind: Pod
   metadata: {name: certbot, namespace: flux-retro, labels: {app: certbot}}
   spec:
     restartPolicy: Never
     containers:
       - name: certbot
         image: docker.io/certbot/certbot:v5.11.0
         command: ["sleep", "3600"]       # idle; certbot is run with kubectl exec
   ---
   apiVersion: v1
   kind: Service
   metadata: {name: certbot, namespace: flux-retro}
   spec:
     selector: {app: certbot}
     ports: [{port: 80, targetPort: 8081, name: http}]
   ---
   apiVersion: gateway.networking.k8s.io/v1
   kind: HTTPRoute
   metadata: {name: certbot, namespace: flux-retro}
   spec:
     parentRefs: [{name: chudmax-gateway, namespace: flux-system, sectionName: web}]
     hostnames: [flux-retro.urmanac.com]
     rules:
       - matches: [{path: {type: PathPrefix, value: /.well-known/acme-challenge/}}]
         backendRefs: [{name: certbot, port: 80}]
   ```

   The pod sleeps for an hour and is then gone, with everything certbot wrote
   in it. Do the next steps within that hour.

2. Ask Let's Encrypt's staging server first. A mistake there does not count
   against the real server's rate limits. `--test-cert` is the staging server;
   the files go under `/tmp` in the pod.

   ```bash
   kubectl -n flux-retro exec certbot -- certbot certonly --standalone \
     --http-01-port 8081 --test-cert --non-interactive --agree-tos \
     -m <the owner's address> --no-eff-email -d flux-retro.urmanac.com \
     --config-dir /tmp/le-staging --work-dir /tmp/le-work --logs-dir /tmp/le-logs
   ```

   `--agree-tos` accepts the Let's Encrypt Subscriber Agreement; the owner
   agreed to it. The address is where Let's Encrypt sends expiry notices.

3. When staging says "Successfully received certificate", the same without
   `--test-cert`, into another directory:

   ```bash
   kubectl -n flux-retro exec certbot -- certbot certonly --standalone \
     --http-01-port 8081 --non-interactive --agree-tos \
     -m <the owner's address> --no-eff-email -d flux-retro.urmanac.com \
     --config-dir /tmp/le --work-dir /tmp/le-work --logs-dir /tmp/le-logs
   ```

4. Load it into Kubernetes. The certificate and key are read out of the pod
   straight into the Secret; neither is printed or written to a file anywhere
   else.

   ```bash
   kubectl -n flux-system create secret tls flux-retro-tls \
     --cert=<(kubectl -n flux-retro exec certbot -- cat /tmp/le/live/flux-retro.urmanac.com/fullchain.pem) \
     --key=<(kubectl -n flux-retro exec certbot -- cat /tmp/le/live/flux-retro.urmanac.com/privkey.pem)
   ```

   `fullchain.pem` holds the certificate and Let's Encrypt's intermediate, which
   is what a TLS server must send. To check what was loaded without showing the
   key:

   ```bash
   kubectl -n flux-system get secret flux-retro-tls -o jsonpath='{.data.tls\.crt}' \
     | base64 -d | openssl x509 -noout -subject -issuer -enddate
   ```

5. Delete the pod, the Service and the route.

   ```bash
   kubectl -n flux-retro delete pod/certbot service/certbot httproute/certbot
   ```

So the certificate exists in three places, and in one afterwards: in the pod
(gone with it), in the Secret, and at Let's Encrypt, which keeps the
certificate but never the key. The certbot account made for it lived in the pod
too and is gone; a renewal makes a new one, which is fine.

Two things that went wrong the first time, so they need not again: a test web
server left on port 8080 in the pod made certbot unable to bind there, so it
used 8081 and the Service was pointed at 8081; and the first try after that
change got a 404 because Traefik still sent the challenge to 8080 for a few
seconds. Check that the Service's EndpointSlice names the port certbot uses
before asking Let's Encrypt.

## Renewing

Do the same again, and in step 4 replace the Secret instead of creating it:

```bash
kubectl -n flux-system create secret tls flux-retro-tls --dry-run=client -o yaml \
  --cert=<(kubectl -n flux-retro exec certbot -- cat /tmp/le/live/flux-retro.urmanac.com/fullchain.pem) \
  --key=<(kubectl -n flux-retro exec certbot -- cat /tmp/le/live/flux-retro.urmanac.com/privkey.pem) \
  | kubectl apply -f -
```

Traefik picks up the changed Secret by itself; nothing restarts.

## cert-manager instead

cert-manager does the same steps by itself and renews 30 days before expiry:
an `Issuer` for Let's Encrypt with the HTTP-01 solver through the Gateway API
(`gatewayHTTPRoute` with `parentRefs` to `chudmax-gateway`, listener `web`), and
a `Certificate` for `flux-retro.urmanac.com` whose `secretName` is
`flux-retro-tls`. Then this page and the 90-day reminder go away. It needs
port 80 forwarded for as long as it renews, and that needs what is below
settled first.

## What port 80 exposes

The router forwards public port 80 to chudmax, where Traefik answers with the
Gateway's `web` listener. A request from the internet can carry any `Host`
header, whatever DNS says, so every route on that listener is reachable by
anyone who knows or guesses its host name:

| Route | Host | Reaches |
| --- | --- | --- |
| `flux-system/flux-webhook-receiver` | any | Flux's webhook receiver. Built to be public: a request needs the receiver's secret path. |
| `chudmax-releases/chudmax-tickets` | `chudmax` | the chudmax MCP service |
| `chudmax-releases/chudmax-web` | `web.chudmax` | chudmax-web |
| `flux-retro/flux-retro` | `flux-retro.chudmax` | flux-retro in LAN mode, until it moves to sign-in |
| `flux-retro/certbot` | `flux-retro.urmanac.com` | certbot, while it exists |

In LAN mode flux-retro has no sign-in and lets whoever reaches it commit to
`main` and to the fixture's branch with the deploy keys it may read. It
checks the `Host` header, which does not stop a request from the internet that
sets it. On 2026-12-14, once this was seen, flux-retro was taken offline:
its HelmRelease suspended and its Deployment scaled to 0, by hand. It comes
back with the move to sign-in: after that change is merged,

```bash
kubectl -n flux-retro patch helmrelease flux-retro --type=merge -p '{"spec":{"suspend":false}}'
```

and the upgrade Helm then makes sets the Deployment back to one replica.
From then on flux-retro is reached on the home network only: by the
`websecure` listener on port 443, which the router does not forward, and by
no route on `web`. To check it after the move, from the home network, with
the public address in place of `<public address>`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: flux-retro.urmanac.com' http://<public address>/   # 404
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: flux-retro.chudmax' http://<public address>/       # 404
kubectl get httproute -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,LISTENER:.spec.parentRefs[*].sectionName
```

The last must show `websecure` for `flux-retro/flux-retro`, and no route of
flux-retro on `web`. A renewal's certbot route on `web` matches only
`/.well-known/acme-challenge/` and is deleted afterwards.

That is why flux-retro moves to sign-in over HTTPS, on the
`websecure` listener, which admits flux-retro alone. Whether the other routes
and the forward of port 80 should stay public is a separate question.
