# Copilot instructions

## Validation and operations

This is a Linux-hosted Docker Compose deployment; it has no application build or automated test suite. From the project directory, after creating `.env` from `.env.example` and setting `OCIS_DOMAIN` and `ADMIN_PASSWORD`:

- Validate the resolved Compose configuration without printing credentials: `docker compose config --quiet`.
- Check all helper scripts: `bash -n start.sh && bash -n stop.sh && bash -n tailserve.sh && bash -n tailrm.sh && bash -n backup/backup.sh && bash -n backup/install.sh && bash -n backup/setup.sh`.
- Start or stop the stack with `bash start.sh` or `bash stop.sh`; inspect it with `docker compose ps` and `docker compose logs --tail=100`.
- Inspect Tailscale routing with `tailscale serve status`. Full runtime validation requires a Linux Docker host and a configured tailnet.

## Architecture

`docker-compose.yml` runs a single ownCloud Infinite Scale (oCIS) container, published only on `127.0.0.1:9200`. The host's named Tailscale service `svc:files` serves HTTPS on port 443 and proxies to that address with `https+insecure`. Tailscale runs on the host, not in Compose.

The container resolves `OCIS_DOMAIN` to `127.0.0.1` and serves TLS on its own port 443, so that oCIS can reach `OCIS_URL` without going through Tailscale. This requires `PROXY_TLS` and `OCIS_INSECURE` to stay `true`.

## Project invariants

- Keep the server loopback-only. Keep the port and service name consistent between Compose, Tailscale helpers and README.
- `.env.example` documents Compose settings; keep it and the README aligned with configuration changes. Never commit `.env` or user data.
- Config lives at `OCIS_CONFIG_DIR` and data at `OCIS_DATA_DIR`, both owned by UID/GID 1000. Preserve persistent data and back up both together.
- `backup/` mirrors config and data with `rsync -aHX`, stopping `ocis` for the final pass. Keep its paths aligned between `backup.conf`, the systemd unit, `.env.example` and README.
- Do not add default passwords, demo users or basic auth.
- Before upgrades, verify a separate backup and review oCIS release and migration notes. Update `OCIS_VERSION` in `.env.example` and the default in `docker-compose.yml` together.
- Keep shell scripts compatible with Bash, use strict mode, and preserve LF line endings (`.gitattributes`).
