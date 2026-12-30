# Docker

The server can run as a hardened container. The shell hooks stay on your computer and report to it at the same address, <http://127.0.0.1:8765>.

## Start

You need Docker (Windows: Docker Desktop) and a free Docker account: the base images are [Docker Hardened Images](https://docs.docker.com/dhi/) from `dhi.io`, which need a login.

```powershell
docker login dhi.io                 # once
.\start-docker.ps1                  # Windows
```

```bash
bash start-docker.sh                # Linux / macOS
```

Stop a server started with `start.ps1` / `start.sh` first; both use port 8765. The script

1. takes the access token from `~/.shellsniffer/token` (or creates it) and writes it to `.env`, so the container and the hooks share it,
2. builds and starts the container and waits until it answers,
3. opens the web UI and signs the browser in.

The container starts again together with Docker. `docker compose down` stops it, `docker compose up -d` starts it again, `docker compose logs app` shows errors.

If the hooks are not installed yet: `.\install.ps1` / `bash install.sh`, then open new shells. Shells that were open before the token existed have to be reopened, too.

## Take over existing data

The container has its own database in the Docker volume `shellsniffer_data`. To copy your existing one once:

```powershell
.\start-docker.ps1 -ImportData      # Linux / macOS: bash start-docker.sh --import-data
```

Stop the old server before. The files in `~/.shellsniffer` stay untouched. If the volume already contains commands, nothing is imported.

## Differences to start.ps1 / start.sh

- **Everyone needs the token**, the browser on your own computer included, because the container cannot tell your computer from others. Another browser signs in with `http://127.0.0.1:8765/?token=<token>`.
- **Atuin is not read.** The container has no access to your files or to WSL. The hooks report commands and output themselves, which works in shells with and without Atuin. Leave the Atuin switch in ⚙ Settings off.
- **WSL:** the port is open for this computer only. If commands from WSL do not arrive, run `.\start-docker.ps1 -Wsl`. The port then listens on all interfaces, so other computers in your network may reach it, too; they need the token.
- **Honeypot logs** are in the volume. Copy them out with `docker compose cp app:/data/honeypot ./honeypot`.

## Ollama

By default the container uses the Ollama on your computer (`host.docker.internal:11434`). With Docker Desktop this works without further settings. On Linux, Ollama must listen on the Docker network, e.g. `OLLAMA_HOST=0.0.0.0` in its service (protect the port with your firewall).

Without Ollama on the computer, run it as a container (CPU only). In `.env`:

```ini
COMPOSE_PROFILES=ollama
SHELLSNIFFER_OLLAMA_URL=http://ollama:11434
SHELLSNIFFER_OLLAMA_MODEL=llama3.1
```

The model is downloaded on the first start (several GB). For the hybrid search also run `docker compose exec ollama ollama pull nomic-embed-text`.

All other settings (language, port, time zone) are explained in [`.env.example`](../.env.example).

## What is hardened

| | |
|---|---|
| Base image | Docker Hardened Image `dhi.io/python:3.12-debian13`: no shell, no package manager |
| User | `nonroot` (65532); the program code belongs to root and cannot be changed by the app |
| File system | read-only; only the volume `/data` and a small `/tmp` (`noexec`) are writable |
| Rights | all Linux capabilities dropped, `no-new-privileges`, limits for memory and processes |
| Network | published on `127.0.0.1` only, token required for every request |
| Contents | SBOM of the Python packages: [`sbom/shellsniffer.cdx.json`](../sbom/shellsniffer.cdx.json) |

If you start the image with `docker run` instead of Compose, pass these restrictions yourself; the image alone brings only the first two.

The token is stored in `.env` (ignored by git) and is visible to everyone who may use Docker on this computer.

## Test and publish

```bash
docker build -t shellsniffer . && python tests/docker_test.py shellsniffer
```

The GitHub Actions workflow *Docker image* does the same for pull requests. Started by hand on `main` (**Actions → Docker image → Run workflow**) it also pushes `schiggyldk/shellsniffer:<version>` and `latest` to Docker Hub. The version comes from `shellsniffer/__init__.py`. It needs the repository secret `DOCKERHUB_TOKEN` (Docker Hub access token with write access), which is also the login for `dhi.io`. Update the SBOM with every release: `sh scripts/sbom.sh`.
