# Guac-in-a-Box 🥑

Apache Guacamole in Docker, prescooped. One script, one scoop, done.

A hardened Docker Compose stack that runs **Apache Guacamole** - a browser-based
remote desktop gateway. Connect to VNC, RDP, SSH, and telnet machines from any
browser. No client software on the target. No client software on your laptop.
Just a URL.

## What is this?

| Piece | What it does |
|---|---|
| `guacamole/guacamole:1.6.0` | The web app you log into. Renders remote desktops in your browser. |
| `guacamole/guacd:1.6.0` | The protocol proxy. Translates Guacamole's protocol into VNC/RDP/SSH. |
| `postgres:17-alpine` | Stores users, permissions, and connection settings. |
| `deploy.sh` | One-command setup. Asks 4 questions, brings the stack up. |
| `initdb.sql` + `set-admin-password.sh` | First-boot DB init. Creates the schema, sets your admin, removes default credentials. |

## Requirements

- **Docker** with the Compose plugin (Docker 20.10+ / Compose v2). Check:
  ```bash
  docker --version && docker compose version
  ```
- A Linux host (tested on Ubuntu 24.04). Windows/Mac Docker Desktop also work.
- ~1 GB free RAM for the three containers.
- Nothing else. No Python, no Node, no Java on the host - it is all in the
  images.

## Quick start

```bash
git clone <your-repo-url> guac-in-a-box
cd guac-in-a-box
./deploy.sh
```

`deploy.sh` asks 4 questions, in this order:

| # | Prompt | Default | Notes |
|---|---|---|---|
| 1 | Admin username | `guacadmin` | Renames the stock admin at first boot. Pick anything, e.g. `boss`. |
| 2 | Admin password | *(none)* | Min 12 chars. This same password is also used for PostgreSQL - the DB only listens inside the Docker network, so it never leaks. |
| 3 | Bind address | `0.0.0.0` | `0.0.0.0` = reachable from your whole LAN. `127.0.0.1` = this machine only. |
| 4 | Web UI port | `8082` | Change it if the port is taken. |

That's it. Open your browser:

```
http://<host-ip>:8082/
```

Login with the username and password from step 1 and 2.

> **No default credentials exist.** If you skip a password or type less than 12 chars, the script aborts instead of starting with a weak one.

## Manual deployment (no script)

Copy the template and edit it:

```bash
cp .env.example .env
$EDITOR .env    # set GUAC_ADMIN_PASSWORD and GUAC_PASSWORD
docker compose up -d
```

Or export the variables:

```bash
export GUAC_ADMIN_PASSWORD='a-strong-admin-passphrase'
export GUAC_PASSWORD='a-strong-db-passphrase'
docker compose up -d
```

The compose file parses without the env vars (so `docker compose down`, `logs`,
and `ps` always work). The fail-closed enforcement happens where it matters:

- the **Postgres image** refuses to start without `GUAC_PASSWORD` (it errors out
  instead of silently using a weak default),
- **`set-admin-password.sh`** refuses to run without `GUAC_ADMIN_PASSWORD` and
  aborts the DB init.

So a missing password can never produce a default-credential stack.

## All variables

| Variable | Default | Controls |
|---|---|---|
| `GUAC_ADMIN_PASSWORD` | *(required)* | Initial admin password. Min 12 chars. Applied at first DB init. |
| `GUAC_PASSWORD` | *(required)* | PostgreSQL password. Min 12 chars. `deploy.sh` reuses the admin password here. |
| `GUAC_ADMIN_USERNAME` | `guacadmin` | Initial admin username. Renames the stock user at first boot. |
| `GUAC_DATABASE` | `guacamole_db` | PostgreSQL database name. |
| `GUAC_USERNAME` | `guacamole_user` | PostgreSQL application user. |
| `GUAC_PORT` | `8082` | Host port for the web UI. |
| `GUAC_BIND_ADDRESS` | `0.0.0.0` | Interface the web UI binds to. |
| `WEBAPP_CONTEXT` | `ROOT` | URL path. `ROOT` serves at `http://host:8082/`. Set to `guacamole` to restore `/guacamole/`. |

## How it works

```
+----------------+        +------------------+        +-----------------+
|                |  HTTP  |                  |  TCP   |                 |
|   browser      | -----> |  guacamole       | -----> |  guacd          |
|   (you)        |  :8082 |  web app         |  :4822 |  protocol proxy |
+----------------+        +------------------+        +-----------------+
                                    |
                                    | TCP :5432 (auth + config)
                                    v
                          +------------------+
                          |  postgres        |
                          |  guacamole-db    |
                          +------------------+
```

- The browser talks to `guacamole` over HTTP/WebSocket.
- `guacamole` asks `postgres` who you are and what connections exist.
- `guacamole` asks `guacd` to open the actual VNC/RDP/SSH session to your target
  machine. The pixels stream back to your browser.

`guacd` is **not exposed** on a host port. It performs no authentication and
should stay inside the Docker network.

## First boot (how the admin gets created)

Postgres auto-initializes the schema the first time the data volume is empty:

1. `initdb.sql` - stock Apache Guacamole schema, creates the default `guacadmin`
   user.
2. `set-admin-password.sh` - sets `GUAC_ADMIN_PASSWORD` on that user and renames
   it to `GUAC_ADMIN_USERNAME` if you chose a custom name.

This only runs **once**. If you already have a `guacadmin` login lying around
from a previous attempt, the stack keeps using the old data.

To force a fresh re-init (destroys all users and connections):

```bash
docker compose down -v && docker compose up -d
```

> ⚠️ **This deletes ALL data** in the Guacamole database: users, permissions,
> saved connections, settings. Back up first (see below).

## Adding your first connection

1. Log in to the web UI.
2. Click the top-right menu (hamburger) -> **Settings** -> **Connections**.
3. Click **New Connection**.
4. Give it a name, pick the protocol (VNC / RDP / SSH).
5. Enter the target host and port, plus credentials if needed.
6. Save, then click the connection tile to launch the session.

## Security notes

- **No default passwords.** The stock `guacadmin`/`guacadmin` login is replaced
  at first boot. The DB password is generated from your admin password and only
  exists inside the Docker network.
- **Fail-closed where it counts.** Postgres refuses to start without a
  password, and the init script refuses to run without `GUAC_ADMIN_PASSWORD`.
  No silent defaults.
- **Min 12-char passwords**, enforced in `deploy.sh` and the init script.
- **Custom admin username** removes the well-known `guacadmin` login name.
  Permission grants survive the rename (they are keyed by internal id, not
  name).
- **LAN-bound by default.** `GUAC_BIND_ADDRESS=0.0.0.0` makes it reachable from
  your LAN. For loopback only, set `127.0.0.1`.
- **No HTTPS inside the stack.** The web UI speaks plain HTTP. Fine on a trusted
  LAN. For anything beyond that, put a TLS reverse proxy (Caddy, nginx, or
  Cloudflare Tunnel) in front and set `GUAC_BIND_ADDRESS=127.0.0.1` so only the
  proxy can reach it.

## Back up and restore

Back up (the DB holds everything):

```bash
docker compose exec postgres pg_dump -U guacamole_user guacamole_db > guac-backup.sql
```

Restore into a fresh stack:

```bash
docker compose up -d            # first boot, let it create the schema
docker compose exec -T postgres psql -U guacamole_user guacamole_db < guac-backup.sql
```

## Update the stack

```bash
docker compose pull && docker compose up -d
```

Images are pinned to `1.6.0` for reproducibility. Bump the tags in
`docker-compose.yml` when you want a newer release.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `GUAC_PASSWORD must be set` error | This only appears if you use an old compose version. The current stack enforces missing passwords at the container level (Postgres refuses to start). Use `./deploy.sh` or copy `.env.example` to `.env`. |
| Login rejected with the correct password | The DB volume was initialized earlier with different credentials. Reset it: `docker compose down -v && docker compose up -d`. |
| `password authentication failed for user "guacamole_user"` in guacamole logs | Guacamole is pointing at the wrong database, usually because another container on the host is named `postgres`. The compose file uses `POSTGRESQL_HOSTNAME: guacamole-db` on purpose - do not change it back to `postgres`. |
| UI not reachable from another machine | Check the bind address: `docker compose port guacamole 8080`. If it says `127.0.0.1:8082`, set `GUAC_BIND_ADDRESS=0.0.0.0` and redeploy. |
| Port already in use | `docker compose ps` to see what owns `:8082`, then pick another port: `GUAC_PORT=8083 ./deploy.sh`. |
| App loads but sessions fail to start | `docker compose logs guacd` - usually a target-side issue (wrong port, credentials, or the target blocks the connection). |
| Want the `/guacamole` path back | Set `WEBAPP_CONTEXT=guacamole` on the guacamole service. |

## Project layout

```
.
+-- .env.example              # all tunables, copy to .env for manual deploys
+-- .gitignore                # keeps .env (and secrets) out of git
+-- README.md
+-- deploy.sh                 # one-command setup with prompts + validation
+-- docker-compose.yml        # the stack definition
+-- initdb.sql                # stock Apache Guacamole schema (do not edit)
+-- set-admin-password.sh     # first-boot: set admin password + rename user
```

## License and credits

- Apache Guacamole - Apache License 2.0. See https://guacamole.apache.org
- `initdb.sql` is the stock schema from the upstream
  `guacamole-auth-jdbc` PostgreSQL extension.
