# One wrapper image for Tela on Railway, built from Tela's own pinned release images:
# the Go backend, the nginx-served web app and the Caddy edge that routes between them.
# Upstream runs them as three containers; here they share one service (one public port,
# localhost between them), which needs no private-network DNS and costs a deployer one
# service instead of three. The wrapper adds what Railway needs: the first admin from
# variables with self-registration closed, a wait for Postgres, the real client IP for
# Tela's rate limits, and a notice page instead of a crash loop.
FROM ghcr.io/zcag/tela-backend:0.12.2 AS backend
FROM ghcr.io/zcag/tela-proxy:0.12.2 AS proxy
FROM ghcr.io/zcag/tela-frontend:0.12.2

# git: Tela's Atlas imports clone repositories (upstream's backend image ships it too).
# postgresql-client: the entrypoint waits for Postgres with psql.
RUN apk add --no-cache git postgresql17-client

COPY --from=backend /tela /usr/local/bin/tela
# The backend sits behind Caddy on 127.0.0.1, and the MCP Go SDK refuses any request that
# reaches a loopback listener with a non-local Host header (its DNS-rebinding guard for
# desktop MCP servers), so /api/mcp would answer 403 to every client. The entrypoint sets
# MCPGODEBUG=disablelocalhostprotection=1; the SDK drops that switch in 1.8.0, so fail
# the build if the binary no longer knows it.
RUN grep -q disablelocalhostprotection /usr/local/bin/tela
COPY --from=proxy /usr/bin/caddy /usr/bin/caddy
COPY --from=proxy /etc/caddy/sites.caddy /etc/caddy/sites.caddy

# Upstream's routing (sites.caddy) is used as is, with these changes, each checked so
# an upstream change fails the build instead of shipping silently:
#  0. The org custom-domain block (a catch-all https:// site with on-demand Let's Encrypt
#     certificates) is dropped: Railway terminates TLS, so it could never work here.
#  1. Railway's edge (100.64.0.0/10) is the hop in front of Caddy, so the backend's
#     "rightmost X-Forwarded-For" would be the edge for everyone and one person's failed
#     logins would rate-limit the whole team. Send the client IP Caddy resolved instead.
#  2. The access log rolls at 10 MB x 2 instead of 100 MB x 10 (container disk).
#  3. nginx (the web app) listens on localhost only, with 2 workers instead of one per
#     host CPU (Railway hosts show dozens of CPUs, each worker costs memory).
RUN set -e; f=/etc/caddy/sites.caddy; \
    grep -q '^https:// {$' $f; awk '/^https:\/\/ \{$/{exit} {print}' $f > $f.new; mv $f.new $f; if grep -q '^[[:space:]]*on_demand' $f; then exit 1; fi; \
    n=$(grep -c 'reverse_proxy {\$TELA_UPSTREAM_BACKEND:backend:8080}$' $f); [ "$n" -gt 10 ]; \
    sed -i 's#reverse_proxy {\$TELA_UPSTREAM_BACKEND:backend:8080}$#reverse_proxy {$TELA_UPSTREAM_BACKEND:backend:8080} {\n        header_up X-Forwarded-For {client_ip}\n    }#' $f; \
    [ "$(grep -c 'header_up X-Forwarded-For {client_ip}' $f)" -eq "$n" ]; \
    grep -q 'output file {\$TELA_ACCESS_LOG:/var/log/caddy/tela-access.jsonl}$' $f; \
    sed -i 's#output file {\$TELA_ACCESS_LOG:/var/log/caddy/tela-access.jsonl}$#output file {$TELA_ACCESS_LOG:/var/log/caddy/tela-access.jsonl} {\n            roll_size 10MiB\n            roll_keep 2\n        }#' $f; \
    t=/etc/nginx/templates/default.conf.template; grep -q '^    listen 80;$' $t; \
    sed -i 's#^    listen 80;$#    listen 127.0.0.1:8081;#' $t; \
    grep -q '^worker_processes  *auto;' /etc/nginx/nginx.conf; \
    sed -i 's#^worker_processes  *auto;#worker_processes 2;#' /etc/nginx/nginx.conf; \
    rm -f /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh

COPY Caddyfile /etc/caddy/Caddyfile
COPY notice.Caddyfile /etc/caddy/notice.Caddyfile
COPY --chmod=0755 railway-entrypoint.sh /railway-entrypoint.sh
RUN TELA_SITE_ADDRESS=:8080 caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile \
 && PORT=8080 caddy validate --config /etc/caddy/notice.Caddyfile --adapter caddyfile

ENTRYPOINT ["/railway-entrypoint.sh"]
CMD []
