# Guac-in-a-Box 🥑

Apache Guacamole in Docker, prescooped. One script, one scoop, done.

Access existing SSH, RDP and VNC servers from your browser using official Guacamole 1.6.0, guacd 1.6.0 and PostgreSQL 17 Alpine images. The target machine must already provide the remote-access service.

## Quick start

Use a current Docker Engine and Compose v2 with `up --wait` support. The interactive installer targets Linux (approximately 1 GB free RAM recommended).

```bash
git clone https://github.com/techroy23/Guac-In-A-Box.git
cd Guac-In-A-Box
bash deploy.sh
```

The script asks four questions:

| Setting | Default | What to choose |
|---|---|---|
| Admin username | guacadmin | Your chosen login name |
| Admin password | Required | A strong, unique password, at least 12 characters |
| Bind address | 127.0.0.1 | Host-only; choose a specific LAN IP if necessary |
| Host port | 8082 | Change if already occupied |

The installer generates a separate random database password and saves persistent settings in a private `.env` file. Open http://127.0.0.1:8082/ on the Docker host and sign in using your chosen credentials. For remote access, use a trusted HTTPS reverse proxy.

## Manual deployment

```bash
cp .env.example .env
chmod 600 .env
${EDITOR:-nano} .env
docker compose up -d --wait
```

Set both passwords in the template before starting. Use separate, strong passwords. For special characters, follow [Compose environment file quoting rules](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/). Keep the original `.env` for future updates; shell environment variables can override its values.

| Setting | Default | Purpose |
|---|---|---|
| GUAC_ADMIN_PASSWORD | Required on first boot | Initial administrator password; minimum 12 characters |
| GUAC_ADMIN_USERNAME | guacadmin | Initial account name |
| GUAC_PASSWORD | Required | Database password; minimum 12 characters on fresh initialization |
| GUAC_DATABASE | guacamole_db | Database name |
| GUAC_USERNAME | guacamole_user | Database role |
| GUAC_PORT | 8082 | Host web port |
| GUAC_BIND_ADDRESS | 127.0.0.1 | Address to publish the web port on |
| WEBAPP_CONTEXT | ROOT | Set to guacamole for /guacamole/ |
| TOTP_ENABLED | false | Optional authenticator-app MFA |
| REMOTE_IP_VALVE_ENABLED | false | Enable trusted reverse proxy header processing |
| PROXY_ALLOWED_IPS_REGEX | Matches no IPs | Java regex matching trusted proxy addresses |

After successful setup, clear the initial administrator password from a manual `.env` file. The next container recreation removes it from the database container's environment; Docker administrators can inspect container environment variables. Initial account settings never reset an existing account.

## Existing installations — read before updating

Back up your database and preserve the original volume, DB username, database name and password. Older versions of deploy.sh reused the original administrator password for the database; if no .env exists, create one using that original database password, not your current web login password if it has since changed.

The host bind now defaults to loopback. Set your previous bind address explicitly if needed, but avoid directly publishing unencrypted HTTP to the internet. Stop the old web container before upgrading an installation suspected of retaining the default password.

```bash
docker compose stop guacamole
docker compose pull
docker compose up -d --wait
```

The patch makes no automatic changes to existing administrator accounts or database passwords. Keep the existing volume. The official schema is unchanged; only the stock account seed is removed from fresh initialization.

## How initialization works

The official PostgreSQL image initializes the database only when the data directory is empty. The unmodified Apache 1.6.0 schema is loaded first; the administrator and grants are then created in a single transaction, with a random salt and Apache's documented hashing formula. The stock default account is never seeded.

The DB health check uses TCP against the database container's network address, verifies authentication and checks the schema's user and administrator permission tables. It rejects the exact stock password hash from legacy seed data. This is a startup safeguard, not a general weak-password detector or continuous access-control mechanism. Compose does not automatically stop an already-running web app when its dependency becomes unhealthy.

If startup fails, inspect:

```bash
docker compose logs postgres
docker compose ps
```

If initialization fails after the data directory is created, PostgreSQL does not automatically rerun init scripts. For a confirmed empty, disposable test deployment only, remove the failed volume with `docker compose down -v`, configure valid passwords in .env, and retry. **Never do this to a database containing data you need.** For existing or uncertain databases, stop the web app, back up and repair the account offline rather than deleting data. If pulling images failed before initialization, supply the initial admin password in .env before retrying.

## Security and architecture

Browser → HTTPS reverse proxy (recommended for remote access) → Guacamole web app → guacd → target SSH/RDP/VNC machine. Guacamole also connects to PostgreSQL for authentication and configuration.

- Keep the dedicated Docker bridge; guacd is unauthenticated and neither it nor PostgreSQL should have published host ports.
- Loopback binding is the default. Docker Engine older than 28 has a localhost publishing caveat for other hosts on the same L2 network. Use a current Engine and appropriate firewall rules.
- A reverse proxy in another container cannot access the host through its own loopback. Configure a restricted reachable address or network path, and terminate TLS at the proxy. Do not expose the unencrypted HTTP port directly.
- Enable optional MFA with `TOTP_ENABLED=true`. Enable forwarded IP handling only with a trusted proxy and a matching `PROXY_ALLOWED_IPS_REGEX`. See [Apache's Docker documentation](https://guacamole.apache.org/doc/gug/guacamole-docker.html).
- The dedicated PostgreSQL database retains the upstream Docker deployment role setup for compatibility. It should not be shared with other apps.
- Protect .env and backups; both may contain sensitive credentials. Docker logs rotate at 10 MB per file, with up to three files per container.

## Adding a connection

Log in, open Settings → Connections → New Connection, choose SSH/RDP/VNC, specify the target hostname, port and any required credentials, then save and launch the connection.

## Backup and restore

Back up the database and separately protect .env:

```bash
umask 077
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > guac-backup.dump
```

To restore a custom-format dump into the **dedicated Guacamole database**, first verify a separate backup, then stop the web service. The following replaces the dumped objects and data in one transaction:

```bash
docker compose stop guacamole
docker compose exec -T postgres sh -c 'pg_restore --clean --if-exists --single-transaction --exit-on-error --no-owner --no-privileges -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < guac-backup.dump
```

Only after successful restore, run `docker compose up -d --wait`. Older plain SQL dumps require restoration to an empty database using psql with ON_ERROR_STOP enabled.

## Troubleshooting

| Symptom | What to check |
|---|---|
| Database unhealthy | Database logs, original credentials, initialization status |
| Login rejected | Existing volumes retain their accounts; initial variables don't reset them |
| UI not reachable remotely | Host binding, firewall, reverse proxy and published port |
| Port conflict | Edit GUAC_PORT in .env and recreate |
| Remote sessions fail | guacd logs, target address, credentials and connectivity |
| Want /guacamole/ instead of / | Set WEBAPP_CONTEXT=guacamole |

Use `docker compose logs guacamole` and `docker compose logs guacd` for further diagnostics.

## Project files

- `docker-compose.yml`: commented stack configuration
- `.env.example`: manual configuration template
- `deploy.sh`: interactive setup
- `initdb.sql`: upstream Apache 1.6.0 schema without the default-account seed
- `set-admin-password.sh`: first-boot administrator creation
- `check-db.sh`: database health check
- `tests/deployment.sh`: Docker integration regression tests (disposable host only)

The GitHub Actions regression workflow runs on pull requests. It tests failed and successful first boot, administrator login and persistence after recreation.

## License and credits

Apache Guacamole is licensed under Apache License 2.0. The upstream PostgreSQL schema retains its Apache license header. See https://guacamole.apache.org.
