| Login rejected with the correct password | Existing volumes retain their original accounts. Changing initial admin variables does not reset them. Do not delete the volume. |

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
| `initdb.sql` + `set-admin-password.sh` | First-boot DB init. Creates the schema and your administrator without stock credentials. |

## Requirements

- **Docker** with the Compose plugin (current Docker Engine / Compose v2 with up --wait support). Check:
  ```bash
  docker --version && docker compose version
  ```
- A Linux host (tested on Ubuntu 24.04). Docker Desktop users can use the manual setup; the interactive script targets Linux.
- ~1 GB free RAM for the three containers.
- Nothing else. No Python, no Node, no Java on the host - it is all in the
  images.

## Quick start

```bash
git clone https://github.com/techroy23/Guac-In-A-Box.git guac-in-a-box
cd guac-in-a-box
bash deploy.sh
```

`deploy.sh` asks 4 questions, in this order:

| # | Prompt | Default | Notes |
|---|---|---|---|
| 1 | Admin username | `guacadmin` | Renames the stock admin at first boot. Pick anything, e.g. `boss`. |
| 2 | Admin password | *(none)* | Min 12 chars. A separate random database password is generated and persisted in .env. |
| 3 | Bind address | `127.0.0.1` | Host-local by default. Choose a specific LAN IP for remote access. |
| 4 | Web UI port | `8082` | Change it if the port is taken. |

That's it. Open your browser:

```
http://127.0.0.1:8082/
```

Login with the username and password from step 1 and 2.

> Fresh deployments never create the stock default account. The script saves database credentials in a private `.env` file; keep it and the database volume. For remote access use a trusted HTTPS reverse proxy or an explicit LAN bind.

## Manual deployment (no script)

Copy the template and edit it:

```bash
cp .env.example .env
chmod 600 .env
$EDITOR .env    # set GUAC_ADMIN_PASSWORD and GUAC_PASSWORD
docker compose up -d
```

Or export the variables:

```bash
export GUAC_ADMIN_PASSWORD='a-strong-admin-passphrase'
export GUAC_PASSWORD='a-strong-db-passphrase'
docker compose up -d
```

The Compose file can still be parsed without credentials for troubleshooting. First initialization validates separate passwords and creates the administrator in one transaction. The database healthcheck requires initialized authentication tables and rejects the stock default hash. If initialization fails after PostgreSQL creates its data directory, its scripts will not run again automatically. See recovery below.

## All variables

| Variable | Default | Controls |
|---|---|---|
| `GUAC_ADMIN_PASSWORD` | *(required)* | Initial admin password. Min 12 chars. Applied at first DB init. |
| `GUAC_PASSWORD` | *(required)* | PostgreSQL password. Min 12 chars. Generated independently by `deploy.sh`. |
| `GUAC_ADMIN_USERNAME` | `guacadmin` | Initial admin username. Renames the stock user at first boot. |
| `GUAC_DATABASE` | `guacamole_db` | PostgreSQL database name. |
| `GUAC_USERNAME` | `guacamole_user` | PostgreSQL application user. |
| `GUAC_PORT` | `8082` | Host port for the web UI. |
| `GUAC_BIND_ADDRESS` | `127.0.0.1` | Interface the web UI binds to. |
| `WEBAPP_CONTEXT` | `ROOT` | URL path. Set to `guacamole` for `/guacamole/`. |
| `TOTP_ENABLED` | `false` | Optional authenticator-app MFA. |
| `REMOTE_IP_VALVE_ENABLED` | `false` | Enable trusted proxy header processing. |
| `PROXY_ALLOWED_IPS_REGEX` | `^# Guac-in-a-Box 🥑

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
git clone https://github.com/techroy23/Guac-In-A-Box.git guac-in-a-box
cd guac-in-a-box
bash deploy.sh
```

`deploy.sh` asks 4 questions, in this order:

| # | Prompt | Default | Notes |
|---|---|---|---|
| 1 | Admin username | `guacadmin` | Renames the stock admin at first boot. Pick anything, e.g. `boss`. |
| 2 | Admin password | *(none)* | Min 12 chars. A separate random database password is generated and persisted in .env. |
| 3 | Bind address | `127.0.0.1` | Host-local by default. Choose a specific LAN IP for remote access. |
| 4 | Web UI port | `8082` | Change it if the port is taken. |

That's it. Open your browser:

```
http://127.0.0.1:8082/
```

Login with the username and password from step 1 and 2.

> Fresh deployments never create the stock default account. The script saves database credentials in a private `.env` file; keep it and the database volume. For remote access use a trusted HTTPS reverse proxy or an explicit LAN bind.

## Manual deployment (no script)

Copy the template and edit it:

```bash
cp .env.example .env
chmod 600 .env
$EDITOR .env    # set GUAC_ADMIN_PASSWORD and GUAC_PASSWORD
docker compose up -d
```

Or export the variables:

```bash
export GUAC_ADMIN_PASSWORD='a-strong-admin-passphrase'
export GUAC_PASSWORD='a-strong-db-passphrase'
docker compose up -d
```

The Compose file can still be parsed without credentials for troubleshooting. First initialization validates separate passwords and creates the administrator in one transaction. The database healthcheck requires initialized authentication tables and rejects the stock default hash. If initialization fails after PostgreSQL creates its data directory, its scripts will not run again automatically. See recovery below.

## All variables

| Variable | Default | Controls |
|---|---|---|
| `GUAC_ADMIN_PASSWORD` | *(required)* | Initial admin password. Min 12 chars. Applied at first DB init. |
| `GUAC_PASSWORD` | *(required)* | PostgreSQL password. Min 12 chars. Generated independently by `deploy.sh`. |
| `GUAC_ADMIN_USERNAME` | `guacadmin` | Initial admin username. Renames the stock user at first boot. |
| `GUAC_DATABASE` | `guacamole_db` | PostgreSQL database name. |
| `GUAC_USERNAME` | `guacamole_user` | PostgreSQL application user. |
| `GUAC_PORT` | `8082` | Host port for the web UI. |
| `GUAC_BIND_ADDRESS` | `127.0.0.1` | Interface the web UI binds to. |
 | Java regex of trusted proxy addresses. |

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

## First boot and upgrades

`initdb.sql` is the unmodified Apache 1.6.0 schema without the stock administrator seed. `set-admin-password.sh` creates the chosen administrator and permissions in one transaction. The database healthcheck checks TCP connectivity, credentials, authentication tables and administrator grants. Changing initial admin settings does not change existing accounts.

Existing installations: preserve the original database volume and credentials. If your previous deployment did not save `.env`, recreate it with the original database password (the old script reused the original admin password), database name, username, bind and port. Do not generate a new password for an existing volume. Existing installations using the stock default hash will be marked unhealthy; stop the web service and repair the account offline before exposing it again.

Failed fresh initialization: inspect `docker compose logs postgres`. If the volume is absolutely confirmed disposable and contains no data you need, `docker compose down -v` removes it; then set valid passwords in `.env` and run `docker compose up -d --wait`. **Never use `down -v` on an existing installation with data you need.** For a valuable or uncertain volume, back it up and repair it rather than deleting it. If only image pulling failed before DB initialization, supply the original initial admin password again before retrying.

## Adding your first connection

1. Log in to the web UI.
2. Click the top-right menu (hamburger) -> **Settings** -> **Connections**.
3. Click **New Connection**.
4. Give it a name, pick the protocol (VNC / RDP / SSH).
5. Enter the target host and port, plus credentials if needed.
6. Save, then click the connection tile to launch the session.

## Security notes

- Fresh deployments create no stock administrator. Separate passwords are required on first initialization; existing database passwords are not automatically changed.
- `.env` contains the database password and should have mode 600. Docker administrators can inspect container environment variables. After successful first boot, clear `GUAC_ADMIN_PASSWORD` from a manually configured `.env`; a subsequent container recreation removes it from the database container environment.
- The default bind is host-local, not public. Docker versions before 28 have a localhost port-publishing caveat on the same L2 segment. Use a current Docker Engine and appropriate host firewall rules.
- Use HTTPS with a trusted reverse proxy for remote access. A containerized reverse proxy cannot reach the host's loopback via its own loopback; configure an explicitly restricted reachable host address or network path. Avoid exposing the HTTP port directly to the internet.
- `guacd` is unauthenticated: keep it and PostgreSQL on the dedicated bridge without published ports.
- For MFA set `TOTP_ENABLED=true`. For trusted forwarded client IPs enable `REMOTE_IP_VALVE_ENABLED` and set `PROXY_ALLOWED_IPS_REGEX` to match only the connecting trusted proxies. See [Apache Docker documentation](https://guacamole.apache.org/doc/gug/guacamole-docker.html).

## Back up and restore

Back up the database (contains sensitive connection information). Protect the dump and `.env` separately:

```bash
umask 077
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > guac-backup.dump
```

Restore into an initialized **dedicated Guacamole database** only after verifying a separate backup and stopping the web app. This replaces its database objects and data. Do not run on a shared database.

```bash
docker compose stop guacamole
docker compose exec -T postgres sh -c 'pg_restore --clean --if-exists --single-transaction --exit-on-error --no-owner --no-privileges -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < guac-backup.dump
docker compose up -d --wait
```

Check the restore result before restarting the web app. Older plain SQL backups require a different restore procedure (restore to an empty database with `psql -v ON_ERROR_STOP=1`).

## Update the stack

```bash
docker compose pull && docker compose up -d --wait
```

Images are pinned to `1.6.0` for reproducibility. Bump the tags in
`docker-compose.yml` when you want a newer release.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Database unhealthy | Inspect `docker compose logs postgres` and confirm original credentials and first-boot initialization. |
| Login rejected with the correct password | Existing volumes retain their original accounts. Changing initial admin variables does not reset them. Do not delete the volume. |
| `password authentication failed for user "guacamole_user"` in guacamole logs | Guacamole is pointing at the wrong database, usually because another container on the host is named `postgres`. The compose file uses `POSTGRESQL_HOSTNAME: guacamole-db` on purpose - do not change it back to `postgres`. |
| UI not reachable from another machine | Check the bind address: `docker compose port guacamole 8080`. If it says `127.0.0.1:8082`, choose a specific reachable LAN address in `.env` and redeploy. |
| Port already in use | `docker compose ps` to see what owns `:8082`, then pick another port: edit `GUAC_PORT=8083` in `.env` and run `docker compose up -d --wait`. |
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
+-- initdb.sql                # unmodified Apache 1.6.0 schema, no stock admin
+-- set-admin-password.sh     # first-boot: create administrator and grants
+-- check-db.sh               # database startup healthcheck
```

## License and credits

- Apache Guacamole - Apache License 2.0. See https://guacamole.apache.org
- `initdb.sql` is the stock schema from the upstream
  `guacamole-auth-jdbc` PostgreSQL extension.
