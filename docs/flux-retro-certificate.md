# flux-retro's certificate

flux-retro is served over HTTPS at `flux-retro.urmanac.com` by the Gateway's
`websecure` listener (`k8s/clusters/chudmax/infrastructure/configs/gateway.yaml`),
with the certificate in the Secret `flux-system/flux-retro-tls`. That Secret is
not in Git. There is no cert-manager on this cluster yet, so the certificate is
a Let's Encrypt certificate that certbot requests on chudmax itself, outside
Kubernetes, and loads into the Secret. Let's Encrypt certificates last 90 days;
**the current one expires on 2027-03-14.** certbot renews at 30 days left, so a
daily run keeps it current with nothing changed by hand.

## The pieces

| Piece | Where | In Git |
| --- | --- | --- |
| Service `flux-system/acme`, no selector, port 80 to 8402 | `infrastructure/configs/httproute-acme.yaml` | yes |
| HTTPRoute `flux-system/acme` on the `web` listener, host `flux-retro.urmanac.com`, path `/.well-known/acme-challenge/` only | the same file | yes |
| EndpointSlice `flux-system/acme-chudmax`: chudmax's own address, port 8402 | made by hand on the cluster | no: it holds a home-network address |
| `~/bin/flux-retro-cert` | chudmax, the cluster owner's account | no |
| `~/letsencrypt/` (certbot's account, certificates and keys; mode 700) | chudmax, the same account | no |
| `flux-retro-cert.service` and `.timer`, systemd user units | `~/.config/systemd/user/` on chudmax | no |
| Secret `flux-system/flux-retro-tls` | the cluster | no |

## How it works

Let's Encrypt checks that we control the name with the HTTP-01 challenge: it
fetches `http://flux-retro.urmanac.com/.well-known/acme-challenge/<token>` from
the internet and expects certbot's answer. The router forwards public port 80
to chudmax, where Traefik holds port 80 itself (`hostNetwork`), so certbot
cannot listen there. Instead:

1. certbot runs in rootless podman on chudmax, in standalone mode, listening on
   host port 8402 only while it asks Let's Encrypt for something.
2. The route `flux-system/acme` sends that one path on that one name to the
   Service `acme`, whose only endpoint is chudmax's own address on port 8402.
   Every other path on that name, and that name on the `websecure` listener's
   port, is not reachable from the internet: the router does not forward 443.
3. When the certificate certbot holds differs from the one in the Secret, the
   script replaces the Secret. Traefik picks up a changed Secret by itself;
   nothing restarts.

When certbot is not running, nothing listens on 8402 and the route answers
502, which is all it gives away.

`~/bin/flux-retro-cert` does steps 1 and 3:

- The first time (no `~/letsencrypt/config/renewal/flux-retro.urmanac.com.conf`
  yet) it runs `certbot certonly --standalone --http-01-port 8402
  --agree-tos -m <the owner's address> --no-eff-email -d flux-retro.urmanac.com`.
  `--agree-tos` accepts the Let's Encrypt Subscriber Agreement; the owner
  agreed to it. The address is where Let's Encrypt sends expiry notices.
- After that it runs `certbot renew`, which does nothing until 30 days are
  left. The renewal file remembers the standalone method and port 8402.
- It compares the SHA-256 fingerprint of `live/flux-retro.urmanac.com/fullchain.pem`
  with the certificate in the Secret, and only when they differ loads it:

  ```bash
  kubectl -n flux-system create secret tls flux-retro-tls \
    --cert="$live/fullchain.pem" --key="$live/privkey.pem" \
    --dry-run=client -o yaml | kubectl apply -f -
  ```

  `fullchain.pem` holds the certificate and Let's Encrypt's intermediate, which
  is what a TLS server must send. The key goes from the file into the API
  server and is not printed.
- `STAGING=1 flux-retro-cert` does the same against Let's Encrypt's staging
  server (`--test-cert`), in `~/letsencrypt-staging`, and loads nothing. A
  mistake there does not count against the real server's rate limits; try it
  first after changing anything.

certbot runs from the image `docker.io/certbot/certbot:v5.11.0`, with
`~/letsencrypt/{config,work,logs}` mounted at its usual paths.

## Running it every day

The timer runs the script once a day, at a random time within the hour after
midnight, and catches up after the machine was off:

`~/.config/systemd/user/flux-retro-cert.service`

```ini
[Unit]
Description=Renew flux-retro's certificate and load it into the cluster
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=%h/bin/flux-retro-cert
```

`~/.config/systemd/user/flux-retro-cert.timer`

```ini
[Unit]
Description=Renew flux-retro's certificate daily

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
```

```bash
systemctl --user daemon-reload
systemctl --user enable --now flux-retro-cert.timer
systemctl --user list-timers flux-retro-cert.timer
journalctl --user -u flux-retro-cert.service    # what the last runs said
```

A user timer runs while the account has a session, or always with lingering
on (`loginctl enable-linger`).

## Checking it

```bash
# what the Secret holds, without showing the key
kubectl -n flux-system get secret flux-retro-tls -o jsonpath='{.data.tls\.crt}' \
  | base64 -d | openssl x509 -noout -subject -issuer -enddate

# what is served, from the home network
openssl s_client -connect flux-retro.urmanac.com:443 -servername flux-retro.urmanac.com </dev/null 2>/dev/null \
  | openssl x509 -noout -enddate

# that a renewal would succeed, against staging, without changing anything
podman run --rm -p 8402:8402 -v ~/letsencrypt/config:/etc/letsencrypt \
  -v ~/letsencrypt/work:/var/lib/letsencrypt -v ~/letsencrypt/logs:/var/log/letsencrypt \
  docker.io/certbot/certbot:v5.11.0 renew --dry-run
```

The dry run must say "Congratulations, all simulated renewals succeeded". If
the challenge gets a 404 or 502, check that the EndpointSlice still exists
and names port 8402:

```bash
kubectl -n flux-system get endpointslice -l kubernetes.io/service-name=acme -o wide
```

If it is gone (it is not in Git, so a rebuilt cluster does not have it), make
it again with chudmax's own address in place of `<chudmax's address>`:

```yaml
apiVersion: discovery.k8s.io/v1
kind: EndpointSlice
metadata:
  name: acme-chudmax
  namespace: flux-system
  labels:
    kubernetes.io/service-name: acme
    endpointslice.kubernetes.io/managed-by: by-hand
addressType: IPv4
endpoints:
  - addresses: [<chudmax's address>]
    conditions: {ready: true}
ports:
  - {name: http, port: 8402, protocol: TCP}
```

Port 8402 was chosen because 8080 and 8081 are taken on chudmax.

## The first time (2026-12-14)

The first certificate was requested by certbot in a pod (`flux-retro/certbot`),
with its own Service and a temporary HTTPRoute for the challenge path, all
deleted afterwards. The certificate was read out of the pod straight into the
Secret. That works, but the pod and everything certbot wrote in it are gone
afterwards, so each renewal would repeat it by hand. The same day it moved to
the host: the host's certbot requested a new certificate (the one served now)
and keeps it. The pod's certificate was not revoked; it expires on its own.

## cert-manager instead

cert-manager does the same steps by itself, in the cluster: an `Issuer` for
Let's Encrypt with the HTTP-01 solver through the Gateway API
(`gatewayHTTPRoute` with `parentRefs` to `chudmax-gateway`, listener `web`), and
a `Certificate` for `flux-retro.urmanac.com` whose `secretName` is
`flux-retro-tls`. Its solver makes its own route for the challenge path, so
then the route `acme`, the EndpointSlice, the script and the timer all go away.

## What port 80 exposes

The router forwards public port 80 to chudmax, where Traefik answers with the
Gateway's `web` listener. A request from the internet can carry any `Host`
header, whatever DNS says, so every route on that listener is reachable by
anyone who knows or guesses its host name. Since 2026-12-14 the `web` listener
admits routes from `flux-system` only, which leaves:

| Route | Host | Reaches |
| --- | --- | --- |
| `flux-system/flux-webhook-receiver` | any | Flux's webhook receiver. Built to be public: a request needs the receiver's secret path. |
| `flux-system/acme` | `flux-retro.urmanac.com` | `/.well-known/acme-challenge/` only: certbot while it runs, 502 otherwise |

`chudmax-releases/chudmax-tickets` still names the `web` listener but is not
admitted, and `chudmax-releases/chudmax-web` names no listener; both are
unreachable until they move to HTTPS (issue #73).

Before that day every namespace could attach to `web`, and flux-retro in LAN
mode (no sign-in, write access to `main` and the fixture's branch) answered to
`Host: flux-retro.chudmax` from the internet. It was taken offline as soon as
this was seen, and came back with sign-in, on the `websecure` listener only,
which admits the `flux-retro` namespace alone. To check, from the home network,
with the public address in place of `<public address>`:

```bash
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: flux-retro.urmanac.com' http://<public address>/   # 404
curl -s -o /dev/null -w '%{http_code}\n' -H 'Host: flux-retro.chudmax' http://<public address>/       # 404
kubectl get httproute -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,LISTENER:.spec.parentRefs[*].sectionName
kubectl -n flux-system get gateway chudmax-gateway -o jsonpath='{range .status.listeners[*]}{.name}={.attachedRoutes}{"\n"}{end}'
```

The routes on `web` must be the two above and no others (`web=2`).
