# Guac-in-a-Box 🥑

Apache Guacamole in Docker, prescooped. One script, one scoop, done.

Access existing SSH, RDP and VNC servers from your browser using official Guacamole 1.6.0, guacd 1.6.0 and PostgreSQL 17 Alpine images. The target must already provide the remote-access service.

## Quick start

Use a current Docker Engine and Compose v2 supporting `up --wait`. The interactive installer targets Linux, requires curl for automatic login verification, and recommends about 1 GB free RAM.

```bash
git clone https://github.com/techroy23/Guac-In-A-Box.git
cd Guac-In-A-Box
bash deploy.sh
```

| Prompt | Default | What to choose |
|---|---|---|
| Admin username | guacadmin | Your chosen login |
| Admin password | Required | Strong, unique password, at least 12 characters |
| Bind address | 127.0.0.1 | Host-only, or an explicit LAN IPv4 address |
| Host port | 3000 | Change if already occupied |

The installer generates a separate random database password, then creates **docker-compose.yml**, with comments retained and mode 600. No .env is required. On a fresh full installation, the installer verifies the administrator through the local Guacamole API, clears the bootstrap password from the private Compose file, recreates only PostgreSQL using the existing volume, and verifies login again. Open http://127.0.0.1:3000/ on the Docker host, or use your configured address. For remote access, use a trusted HTTPS reverse proxy.

Run `bash deploy.sh --generate-only` to create the configuration without starting containers. Running the installer again uses your existing Compose file without changing credentials. For an already-running installation created by the installer, run `bash deploy.sh --clear-admin-password` to verify login and clear the bootstrap password without restarting the web container. This supports the generated IPv4 port mapping and ROOT web context.

## Manual setup

```bash
umask 077
cp -n docker-compose.example.yml docker-compose.yml
chmod 600 docker-compose.yml
${EDITOR:-nano} docker-compose.yml
docker compose up -d --wait
```

Set the database password and initial administrator password to distinct strong values before first boot. The DB name, user and password are defined once in the postgres service; YAML anchors automatically reuse them in the web service. Keep the aliases intact.

All customization lives in the generated Compose file: port, bind IP, database settings, admin name, optional MFA, URL context, and trusted reverse proxy settings. Read the comments next to each option.

In double-quoted YAML values, represent a literal dollar sign as `$$`, a backslash as `\\` and a double quote as `\"`. The installer handles these automatically. See [Compose interpolation](https://docs.docker.com/reference/compose-file/interpolation/).

**Never commit or share your real docker-compose.yml.** It contains credentials and is Git-ignored. Do not use `git add -f`. The public example has empty passwords.

For manual setup or a custom configuration, after successful first login, set only `GUAC_ADMIN_PASSWORD: ""` in your private Compose file, then run `docker compose up -d --wait` to remove the initial password from the recreated database container environment. Keep the DB password unchanged. Docker administrators can inspect container environments. Automatic cleanup never deletes a volume or rotates the database or administrator password. If initial login verification fails, the installer leaves the password and stack intact and reports the failure. The database recreation can briefly interrupt access. Removing the value is not secure erasure of old backups, logs or filesystem history.

## Existing installations — migrate carefully

Before updating an older checkout, back up the database, your existing Compose file, and any .env or deployment settings privately outside the repository. Record the exact Compose project name (see `docker compose ls`), existing volume, database name, user, original database password, bind IP and port. Older deploy.sh versions reused the initial admin password for PostgreSQL; use that original DB password, not a subsequently changed web login password.

Stop the old web service before upgrading, especially if default credentials may still be active. Pull the new code. The old tracked Compose file is replaced by the example template in this release; do not force a checkout over local customizations.

Copy the new example to docker-compose.yml manually, protect it with chmod 600, and enter your original DB settings at the anchors. Leave GUAC_ADMIN_PASSWORD empty for a successfully initialized existing database. Restore other customizations, keep the volume mapping, and use the exact same project name (the same checkout directory by default; if customized, add top-level `name:` with the original project name or use `docker compose -p OLD_NAME` consistently). Verify that the intended existing volume will be used before starting. Archive the legacy .env privately outside the repository once its settings are migrated; Compose may automatically load .env even when the stack no longer references it.

```bash
docker compose config --quiet
docker compose pull
docker compose up -d --wait
```

No automatic password rotation, database role migration, or volume deletion occurs. The interactive installer refuses to generate a fresh configuration if it detects an old Guacamole volume or legacy .env. This guard is intentionally conservative.

## First boot and troubleshooting

The PostgreSQL image initializes only an empty data directory. The unmodified Apache 1.6.0 schema is loaded first, then your selected administrator and grants are created in a single transaction using the documented hash format. No stock account is seeded.

The database health check verifies network authentication, user and admin tables, and rejects the exact stock password hash. This is a startup guard, not a general password-strength detector; Compose does not stop an already-running web app when its dependency becomes unhealthy.

```bash
docker compose ps
docker compose logs postgres
docker compose logs guacamole
docker compose logs guacd
```

If initialization fails after PostgreSQL creates its directory, init scripts are not automatically rerun. For an explicitly confirmed disposable empty test database only, `docker compose down -v` removes it; correct passwords in docker-compose.yml before retrying. **Never delete a volume containing data you need.** Back up and repair uncertain or existing installations offline.

| Symptom | What to check |
|---|---|
| Database unhealthy | Original DB password, initialization logs and existing volume |
| Login rejected | Initial admin settings never reset existing accounts |
| UI not reachable | Host binding, port, firewall and reverse proxy |
| Port conflict | Edit host port in the ports mapping, not container port 3000 |
| Sessions fail | guacd logs and target service, credentials and connectivity |
| Want /guacamole/ instead of / | Set WEBAPP_CONTEXT to guacamole |

## Security and architecture

Browser → trusted HTTPS reverse proxy → Guacamole → guacd → target. Guacamole also connects to PostgreSQL for authentication and configuration.

- Keep the dedicated Docker bridge. guacd is unauthenticated; neither it nor PostgreSQL should publish host ports.
- Loopback is the default. Docker versions older than 28 have a localhost publishing caveat for hosts on the same L2 segment. Use a current Docker Engine and appropriate firewall rules.
- A containerized reverse proxy cannot access the host via its own loopback. Configure a restricted reachable address or network path. Do not expose plain HTTP directly to the internet.
- Enable optional MFA with TOTP_ENABLED: "true". Enable REMOTE_IP_VALVE_ENABLED only behind trusted proxies and restrict PROXY_ALLOWED_IPS_REGEX to their addresses. See [Apache Docker documentation](https://guacamole.apache.org/doc/gug/guacamole-docker.html).
- The dedicated PostgreSQL role follows the upstream deployment pattern for compatibility. Do not share the database with other apps.
- Logs rotate at 10 MB, up to three files per container.

## Adding a connection

Log in, open Settings → Connections → New Connection, choose SSH/RDP/VNC, specify the target hostname, port and required credentials, then save and launch.

## Backup and restore

Protect your private Compose file separately, and back up the database:

```bash
umask 077
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > guac-backup.dump
```

To restore a custom-format dump into the dedicated Guacamole database, first verify a separate backup and stop the web service. The command replaces dumped objects and data in one transaction:

```bash
docker compose stop guacamole
docker compose exec -T postgres sh -c 'pg_restore --clean --if-exists --single-transaction --exit-on-error --no-owner --no-privileges -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < guac-backup.dump
```

Only after successful restore, run `docker compose up -d --wait`. Older plain SQL dumps require restoration into an empty database with psql and ON_ERROR_STOP.

## Updates

```bash
docker compose pull
docker compose up -d --wait
```

Your private Compose file will not be overwritten by git pull. To adopt the new port on an existing installation, copy the new web-service startup-hook mount from the public template and set the web port mapping to `127.0.0.1:3000:3000` (or retain your preferred host port with container port 3000). Apply both changes together; the stock image listens on 8080 without the hook. Preserve database credentials, project name, and volume. Existing private configurations using port 8080 internally remain functional if left unchanged. Review changes to the public example and manually apply relevant improvements to your private copy. Keep both Guacamole image tags in sync and follow upstream database schema migration guidance when changing versions.

### Folder layout update

The helper scripts now live under `scripts/` and the SQL schema under `db/`. New Compose files use these paths. **Existing private Compose files with root-level bind sources must be updated before restarting or recreating containers.** Back up your private Compose file and change only the four host-side paths listed below; leave the container-side paths, `:ro` flags, port mapping, project name, credentials and volume unchanged. Do not recreate or delete the database volume for this layout change.

| Old host-side bind source | New host-side bind source |
|---|---|
| `./initdb.sql` | `./db/initdb.sql` |
| `./set-admin-password.sh` | `./scripts/set-admin-password.sh` |
| `./check-db.sh` | `./scripts/check-db.sh` |
| `./configure-web-port.sh` | `./scripts/configure-web-port.sh` |

Only change the web-port hook path if it already exists in your Compose file. The old root-level paths have been removed. Use the new paths before starting containers.

## Project files

- docker-compose.example.yml: tracked, commented configuration template
- docker-compose.yml: generated private configuration (not tracked)
- deploy.sh: interactive setup
- db/initdb.sql: unmodified Apache 1.6.0 schema, no default-account seed
- scripts/set-admin-password.sh: first-boot admin creation
- scripts/check-db.sh: database health check
- scripts/clear-admin-password.sh: verified one-time password cleanup
- scripts/configure-web-port.sh: startup hook sets Tomcat HTTP listener to 3000
- tests/deployment.sh: integration tests for disposable Docker hosts only

GitHub Actions runs regression tests on pull requests; no images are published.

## License and credits

Apache Guacamole is licensed under Apache License 2.0. The upstream PostgreSQL schema retains its Apache license header. See https://guacamole.apache.org.
