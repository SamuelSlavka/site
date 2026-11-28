# site

Infrastructure for [samsla.org](https://samsla.org): nginx reverse proxy, Keycloak, and the Postgres databases. It is also the entry point for local development of [site-backend](https://github.com/SamuelSlavka/site-backend) and [site-frontend](https://github.com/SamuelSlavka/site-frontend).

| Path | Purpose |
| --- | --- |
| `docker-compose.yml` | Production stack: nginx, backend, Keycloak and both Postgres databases |
| `backup.sh` | Nightly `pg_dump` of both databases, optionally copied off-site |
| `docker-compose-dev.yml` | Local stack: Postgres (port 5435), Keycloak (8080), pgAdmin (5050) |
| `dev.sh` | Starts the local stack, backend and frontend with one command |
| `nginx.conf`, `includes/` | Virtual hosts for `samsla.org`, `api.samsla.org`, `keycloak.samsla.org` |
| `themes/site` | Keycloak login theme |
| `dev-realm-export.json` | `site` realm for local Keycloak, including a `dev` user |

## Local development

Clone the three repos side by side:

    workspace/
    ├── site/
    ├── site-backend/
    └── site-frontend/

Requirements: Docker, JDK 25, Node.js with npm.

    $ ./dev.sh          # start everything; Ctrl+C stops backend + frontend
    $ ./dev.sh stop     # stop the containers as well
    $ ./dev.sh logs     # follow container logs

On first run, missing `.env` files are created from `.env.dist` and frontend dependencies are installed. Other repo locations can be set with `BACKEND_DIR` and `FRONTEND_DIR`.

| Service | URL | Login |
| --- | --- | --- |
| Frontend | http://localhost:4200 | `dev` / `dev` (USER + ADMIN) |
| Backend | http://localhost:8090 | – |
| Keycloak admin | http://localhost:8080 | `admin` / `KC_PASS` from `.env` |
| pgAdmin | http://localhost:5050 | `admin@admin.com` / `admin` |

The frontend dev server proxies `/api` to the backend, so the browser talks to a single origin and CORS does not apply locally. In production the frontend calls `api.samsla.org` directly and the backend's CORS config applies.

Keycloak imports `dev-realm-export.json` the first time it starts. An existing `site` realm is not changed. To start over with a fresh realm (this deletes all local Keycloak data):

    $ docker compose -f docker-compose-dev.yml down
    $ docker volume rm site_postgres-kc-db

To run only the containers, without the apps:

    $ docker compose -f docker-compose-dev.yml up -d

### Environment

`.env` (from `.env.dist`):

| Variable | Used for |
| --- | --- |
| `DB_PASS` | Password of both Postgres instances (user `admin`). Must match `POSTGRES_PASSWORD` in the backend `.env` |
| `KC_PASS` | Keycloak `admin` password |

## Production

All services run from `docker-compose.yml`. Each one has `restart: unless-stopped` and a healthcheck, logs are rotated (3 × 10 MB per container), and Postgres is only reachable from the host's loopback (`127.0.0.1:5435`).

### Deploys

Each repo deploys itself when you push to `main`:

| Repo | What the workflow does |
| --- | --- |
| `site` | Pulls this repo on the server, writes `.env` from `SERVER_ENV_PROD`, runs `docker compose up -d --wait`, then reloads nginx after `nginx -t` |
| `site-backend` | Pushes `samsla/site-backend:<sha>` and `:latest`, writes `~/site/.env-backend`, recreates only the `backend` service and waits until it is healthy |
| `site-frontend` | Unpacks the build into `/site-frontend/releases/<sha>` and switches the `/site-frontend/current` symlink, which nginx serves. The switch is atomic and needs no nginx restart |

A deploy fails if a container doesn't become healthy within 5 minutes.

Rollback:

    $ cd ~/site && BACKEND_TAG=<older-sha> docker compose up -d --wait backend      # backend
    $ ln -sfn releases/<older-sha> /site-frontend/current                         # frontend (last 5 kept)

A backend rollback lasts until the next deploy of either `site` or `site-backend`. Both move the backend back to the newest image.

### Server setup (once)

- Docker Engine with the Compose v2 plugin, version 2.24 or newer (`docker compose version`)
- `sudo systemctl enable docker` so the stack comes back after a reboot
- Optional: `{"live-restore": true}` in `/etc/docker/daemon.json`, so containers keep running while the Docker daemon is restarted or upgraded
- Let's Encrypt certificates on the host. Create them once per domain:

      $ certbot certonly --standalone -d keycloak.samsla.org
      $ certbot certonly --standalone -d api.samsla.org
      $ certbot certonly --standalone -d samsla.org -d www.samsla.org

  The certificate files are bind-mounted individually, because symlinked directories do not work as Docker bind mounts. Reload nginx after renewal:

      $ certbot renew --deploy-hook "docker exec nginx nginx -s reload"

### Backups

`backup.sh` dumps both databases into `~/site-backups` (custom format, 14 days kept). Run it from cron:

    15 3 * * * $HOME/site/backup.sh >> $HOME/site-backup.log 2>&1

Optional settings go into `SERVER_ENV_PROD`, because `.env` is rewritten on each deploy:

| Variable | Purpose |
| --- | --- |
| `BACKUP_RCLONE_REMOTE` | rclone destination such as `b2:bucket/site`, for off-site copies (configure with `rclone config` first) |
| `BACKUP_HEARTBEAT_URL` | Pinged on success and with `/fail` appended on failure (healthchecks.io style), so missed backups raise an alert |
| `BACKUP_DIR`, `BACKUP_KEEP_DAYS` | Local location and retention |

Restore:

    $ docker compose exec -T be-postgres pg_restore -U admin -d site --clean --if-exists < site-<ts>.dump

### Limits

`BACKEND_MEM_LIMIT` (default `768m`) and `KEYCLOAK_MEM_LIMIT` (default `1536m`) cap each container. Both JVMs size their heap from the limit, so one of them running out of memory restarts only that container. The host's OOM killer doesn't get involved.
