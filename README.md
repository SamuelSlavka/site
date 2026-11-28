# site

Infrastructure for [samsla.org](https://samsla.org): nginx reverse proxy, Keycloak, and the Postgres databases. It is also the entry point for local development of [site-backend](https://github.com/SamuelSlavka/site-backend) and [site-frontend](https://github.com/SamuelSlavka/site-frontend).

| Path | Purpose |
| --- | --- |
| `docker-compose.yml` | Production stack: nginx, Keycloak, backend and Keycloak Postgres |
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

Pushing to `main` runs the GitHub Actions workflow, which pulls this repo on the server, writes `.env` from the `SERVER_ENV_PROD` secret, and restarts the stack with `docker-compose up -d`. The backend and frontend deploy from their own repos.

nginx expects Let's Encrypt certificates on the host. Create them once per domain:

    $ certbot certonly --standalone -d keycloak.samsla.org
    $ certbot certonly --standalone -d api.samsla.org
    $ certbot certonly --standalone -d samsla.org -d www.samsla.org

The certificate files are bind-mounted individually, because symlinked directories do not work as Docker bind mounts.
