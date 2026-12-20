# Auditing compose + nginx reverse-proxy configs

Use when a diff touches `docker-compose.yml`, an app's `*.env`, and `nginx/*.conf` together. The two sides must agree; a change is only correct if all of these line up.

## Alignment checklist

| Check | Pass condition | Typical failure |
|---|---|---|
| Upstream port vs app mode | `proxy_pass http://<service>:<port>` equals the port the app actually listens on **in its configured edge mode** | compose sets the app to proxy mode, which binds plain HTTP on 8080, while nginx still targets `:80` → 502 connection refused |
| Public port variable vs host mapping | App's public-port variable equals the host port nginx publishes for this vhost | Host maps `8443:443` but app variable stays `443`; links/redirects go to a dead port |
| Name resolution | nginx and the app are on the same compose network (default network of one compose project); nginx targets the service name, not `127.0.0.1` | Two separate compose projects → `host not found in upstream` |
| WebSocket upgrade | `proxy_http_version 1.1`, `Upgrade $http_upgrade`, `Connection` from a `map` block, and `proxy_read_timeout`/`proxy_send_timeout` raised (up to `3600s`) | Default 60s read timeout silently drops idle gateway sockets |
| Upload size | `client_max_body_size` raised to the app's documented max (Fluxer: `512m`; nginx default 1m → 413 on any real upload) | Default 1m body limit |
| Streaming | `proxy_buffering off; proxy_request_buffering off;` for chat/media/upload apps | Buffered responses break long-lived streams and upload progress |
| Host header | `Host $http_host` on non-standard ports (keeps `:8443`); `$host` strips the port | Auth redirects drop the port |
| Client IP | `X-Forwarded-For $remote_addr` (replaces rather than appends) for apps that trust private-range proxies; set the app's trusted-proxies var to the bridge range only | `$proxy_add_x_forwarded_for` lets a client spoof the first entry |
| Duplicate definitions | No second compose file in a subdir re-declaring the same service, host ports, or globally-named volume | Two stacks share named volume `fluxer-data` and port `7881` → port conflict or split-brain data |

The nginx file is a `conf.d` include, so `map` blocks are legal at the top of the file (http context). Prefix map variables per upstream (`$fluxer_connection_upgrade`) so multiple vhosts do not collide.

## Known-good upstream block (nginx)

```nginx
map $http_upgrade $fluxer_connection_upgrade {
    default upgrade;
    ''      close;
}

server {
    listen 443 ssl http2;
    server_name fluxer.example.com;
    ssl_certificate     /etc/letsencrypt/live/example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/example.com/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://fluxer:8080;          # proxy-mode listen port, not 80
        proxy_http_version 1.1;
        proxy_set_header Host $http_host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $fluxer_connection_upgrade;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_buffering off;
        proxy_request_buffering off;
        client_max_body_size 512m;
    }
}
```

The shared cert must carry a SAN for the subdomain (the pattern of reusing the base-domain cert for `torrsrv.`, `media.`, `beszel.` etc. only works if the cert covers them — flag `*.example.com` / SAN coverage as a deploy-time check, not something `nginx -t` proves).

## Fluxer (ghcr.io/fluxerapp/fluxer) specifics

Docs: https://docs.fluxer.com/operator/reverse-proxy/ , https://docs.fluxer.com/operator/settings/ , https://docs.fluxer.com/operator/docker/

- **Edge modes** (`FLUXER_EDGE_MODE`): `bundled` (default) serves HTTPS itself on 80/443 with its own Let's Encrypt cert; `proxy` and `tunnel` serve **plain HTTP on port 8080**. In the image `FLUXER_EDGE_BIND` defaults to `0.0.0.0:8080`. So behind nginx: set `FLUXER_EDGE_MODE=proxy`, publish/route to `fluxer:8080`, drop the 80/443 port mappings.
- **Voice/video always bypass the proxy**: TCP `7881` and UDP `7882` must be published on the host on every interface; they are not proxied by nginx.
- **`FLUXER_PUBLIC_PORT`**: set to the port visitors open when it is not 443 (e.g. `8443` when nginx maps host `8443:443`).
- **`FLUXER_EDGE_TRUSTED_PROXIES`**: `private_ranges` trusts any private address that sets `X-Forwarded-For` (fine for docker-bridge nginx; note the spoofing surface for other containers on the bridge). Default outside proxy mode is `127.0.0.1/32`.
- **`FLUXER_INSTALL_METHOD=compose`** only affects which upgrade command the admin UI shows.
- **Proxy requirements from the docs**: TLS 1.2+1.3, pass WebSockets unchanged, XFF replaced not appended, request bodies ≥512 MiB, idle connections kept open ≈1 hour, do **not** add `Content-Security-Policy` (Fluxer sets its own), health endpoint `/_health`.
- **Official compose file** publishes `80:80`, `443:443`, `443:443/udp`, `7881:7881`, `7882:7882/udp` and mounts named volume `fluxer-data` at `/var/lib/fluxer` (data dir holds DB, uploads, keys). Pin the image tag and check against the docs' current release tag.
- The reference `compose.yaml` shipped in release tarballs is **not usable behind nginx as-is** — it still maps 80/443 (conflicting with host nginx) and uses `env_file: fluxer.env` relative to its own folder. When adding Fluxer to an existing root compose, delete the subdir copy or reduce it to the single source of truth.
