#!/bin/sh
# Railway entrypoint for Tela: checks the settings, waits for Postgres, then runs Tela's
# three upstream processes in one container:
#   tela backend  127.0.0.1:8090   (API, websockets, MCP, migrations, first admin)
#   nginx         127.0.0.1:8081   (the web app)
#   caddy         :$PORT           (upstream's routing; the only public port)
# Anything that needs fixing shows a notice page (with /api/health 200) instead of a
# crash loop; the deploy logs say the same.
set -u
PORT="${PORT:-8080}"
export PORT

# Railway passes variables the deployer cleared as empty strings; Tela treats some of
# them as set, so drop the empty ones.
for v in $(env | sed -n 's/^\(TELA_[A-Z0-9_]*\)=$/\1/p'); do unset "$v"; done

notice() {
  echo "railway: Tela did not start: $1" >&2
  mkdir -p /tmp/tela-notice
  msg="$(printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
  cat > /tmp/tela-notice/index.html <<HTML
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Tela needs one fix</title>
<body style="font:16px/1.5 system-ui,sans-serif;max-width:40rem;margin:4rem auto;padding:0 1rem;color:#222">
<h1 style="font-size:1.4rem">Tela did not start</h1>
<p>$msg</p>
<p>Fix it in the Railway dashboard: open the Tela service, then Variables. The service
redeploys after you save, and this page goes away once Tela starts.</p></body>
HTML
  pkill -x caddy 2>/dev/null
  exec caddy run --config /etc/caddy/notice.Caddyfile --adapter caddyfile
}

# --- settings -----------------------------------------------------------------------------
[ -n "${TELA_DATABASE_URL:-}" ] || notice "TELA_DATABASE_URL is empty. It should point at the Postgres service."

# Without a first-admin password Tela opens a setup wizard at /setup, and whoever finds
# the address first becomes the admin. Never start that way on a public domain.
pw="${TELA_ADMIN_PASSWORD:-}"
[ "${#pw}" -ge 12 ] || notice "TELA_ADMIN_PASSWORD must be at least 12 characters. Without it Tela would open its setup page to whoever finds this address first. Paste a long password (the template generates one)."
unset pw

case "${TELA_ADMIN_USERNAME:-admin}" in
  *@*|*" "*|*/*) notice "TELA_ADMIN_USERNAME is \"${TELA_ADMIN_USERNAME}\": use a plain handle such as admin, with no @, spaces or slashes (the email goes in TELA_ADMIN_EMAIL)." ;;
esac
if [ -n "${TELA_ADMIN_EMAIL:-}" ]; then
  printf '%s' "$TELA_ADMIN_EMAIL" | grep -Eq '^[^@ ]+@[^@ ]+\.[^@ ]+$' \
    || notice "TELA_ADMIN_EMAIL is \"$TELA_ADMIN_EMAIL\", which is not an email address. Fix it or clear it (the admin can sign in with the username)."
fi

for s in TELA_SHARE_SECRET TELA_API_KEY_SECRET; do
  eval "val=\${$s:-}"
  [ "${#val}" -ge 32 ] || notice "$s must be at least 32 characters; the template generates 64. Set it once and keep it: changing TELA_SHARE_SECRET signs out password-protected share links, changing TELA_API_KEY_SECRET invalidates every API token."
done
unset val

case "${TELA_PUBLIC_BASE_URL:-}" in
  https://?*|http://?*) TELA_PUBLIC_BASE_URL="${TELA_PUBLIC_BASE_URL%/}"; export TELA_PUBLIC_BASE_URL ;;
  *) notice "TELA_PUBLIC_BASE_URL must be the address people open Tela at, starting with https://. It is \"${TELA_PUBLIC_BASE_URL:-}\". If the service has no public domain, generate one under Settings > Networking." ;;
esac

# Self-registration closed on the first boot unless the deployer chose otherwise; after
# that the admin's toggle in Settings > Instance wins.
export TELA_REGISTRATION_OPEN="${TELA_REGISTRATION_OPEN:-false}"
export TELA_ADDR=127.0.0.1:8090
# See the Dockerfile: MCP clients reach the backend through Caddy on loopback, so turn
# off the SDK's guard for local desktop servers (the endpoint still requires a token).
export MCPGODEBUG="${MCPGODEBUG:-disablelocalhostprotection=1}"
export TELA_BACKEND=127.0.0.1:8090 TELA_RESOLVER=127.0.0.1
export TELA_UPSTREAM_BACKEND=127.0.0.1:8090 TELA_UPSTREAM_FRONTEND=127.0.0.1:8081
export TELA_SITE_ADDRESS=":$PORT"

# --- Postgres -------------------------------------------------------------------------------
# Until Postgres answers, show a "starting" notice so the healthcheck passes; a fresh
# deploy starts every service at once and Postgres is often a few seconds behind.
mkdir -p /tmp/tela-notice
cat > /tmp/tela-notice/index.html <<'HTML'
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<meta http-equiv="refresh" content="5"><title>Tela is starting</title>
<body style="font:16px/1.5 system-ui,sans-serif;max-width:40rem;margin:4rem auto;padding:0 1rem;color:#222">
<h1 style="font-size:1.4rem">Tela is starting</h1>
<p>Waiting for the database. This page reloads by itself.</p></body>
HTML
caddy run --config /etc/caddy/notice.Caddyfile --adapter caddyfile >/tmp/notice-caddy.log 2>&1 &

export PGOPTIONS="-c client_min_messages=warning" PGCONNECT_TIMEOUT=5
n=0
until err="$(psql "$TELA_DATABASE_URL" -qAtX -c 'select 1' 2>&1 >/dev/null)"; do
  case "$err" in
    *"password authentication failed"*|*"does not exist"*|*"no pg_hba.conf entry"*|*"invalid "*)
      notice "Postgres refused the connection: $(printf '%s' "$err" | head -c 300). Check TELA_DATABASE_URL." ;;
  esac
  n=$((n + 1))
  [ $((n % 6)) -eq 1 ] && echo "railway: waiting for Postgres: $(printf '%s' "$err" | head -c 200)"
  sleep 5
done

# Semantic search needs pgvector; Tela's migration creates the extension, which only
# works when the image has it (the template's Postgres is pgvector/pgvector).
psql "$TELA_DATABASE_URL" -qAtX -c "select 1 from pg_available_extensions where name = 'vector'" 2>/dev/null | grep -q 1 \
  || notice "This Postgres has no pgvector extension, which Tela's migrations need. Use the pgvector/pgvector image for the Postgres service (the template's default)."

# --- run ------------------------------------------------------------------------------------
# The backend migrates the database and creates the first admin before it listens.
tela &
TELA_PID=$!
i=0
until wget -q -O /dev/null http://127.0.0.1:8090/api/health 2>/dev/null; do
  if ! kill -0 "$TELA_PID" 2>/dev/null; then
    wait "$TELA_PID"; rc=$?
    notice "The Tela backend stopped during start-up (exit $rc), usually a failed database migration. The deploy logs show why."
  fi
  i=$((i + 1)); [ "$i" -gt 600 ] && notice "The Tela backend did not answer within 10 minutes. The deploy logs show why."
  sleep 1
done

pkill -x caddy 2>/dev/null; sleep 1
/docker-entrypoint.sh nginx -g 'daemon off;' &
NGINX_PID=$!
caddy run --config /etc/caddy/Caddyfile --adapter caddyfile &
CADDY_PID=$!
echo "railway: Tela is up on port $PORT ($TELA_PUBLIC_BASE_URL)"

trap 'kill -TERM $TELA_PID $NGINX_PID $CADDY_PID 2>/dev/null; wait; exit 0' TERM INT
# If any of the three stops, stop the rest and exit so Railway restarts the container.
while kill -0 "$TELA_PID" 2>/dev/null && kill -0 "$NGINX_PID" 2>/dev/null && kill -0 "$CADDY_PID" 2>/dev/null; do
  sleep 5
done
echo "railway: a Tela process stopped; restarting the container" >&2
kill -TERM $TELA_PID $NGINX_PID $CADDY_PID 2>/dev/null
sleep 3
exit 1
