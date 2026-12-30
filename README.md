# My Files

A personal file cloud using [ownCloud Infinite Scale (oCIS)](https://doc.owncloud.com/ocis/8.2/), Docker Compose, and a named [Tailscale Service](https://tailscale.com/docs/features/tailscale-services). The project follows the manual helper-script approach of [myphotos](https://github.com/chlandori/myphotos). oCIS listens on the host's loopback interface; Tailscale Serve provides HTTPS access within the tailnet.

The Compose file is adapted from the [oCIS v8.2.4 `ocis_full` example](https://github.com/owncloud/ocis/tree/v8.2.4/deployments/examples/ocis_full), used by the [server installation guide](https://doc.owncloud.com/ocis/8.2/admin/depl-examples/ubuntu-compose/ubuntu-compose-prod.html). It runs oCIS only: Traefik and Let's Encrypt are replaced by Tailscale, and Tika (full-text search) and Collabora (web office) are not included.

## Prerequisites

- A Linux host with [Docker Engine and Docker Compose](https://docs.docker.com/engine/install/), and the `docker compose` command available to your user.
- A local Linux filesystem with extended attribute support (such as ext4 or XFS) for the data directory.
- Tailscale installed and connected on the host and client devices. Named Tailscale Services require a compatible client (v1.86.0 or later on the host), a **tagged host identity**, an admin-defined service, and either host approval or an auto-approval policy.
- MagicDNS and HTTPS enabled, and tailnet access rules allowing your devices to reach the service.

## First-time setup

1. Copy the project to the Docker host. In its directory, create the configuration:

   ```bash
   cp .env.example .env
   chmod 600 .env
   ```

2. Edit `.env`:

   - Set `OCIS_DOMAIN` to the service's hostname, such as `files.<tailnet-name>.ts.net`, without `https://`.
   - Set `ADMIN_PASSWORD` to a unique random alphanumeric password. For example, generate one with:

     ```bash
     python3 -c 'import secrets, string; print("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32)))'
     ```

   - Set `OCIS_CONFIG_DIR`, `OCIS_DATA_DIR` and `TZ` as needed.

3. Create the storage directories, owned by the container's user (UID/GID 1000). Check that the disk is mounted first, and adjust the paths if you changed them:

   ```bash
   sudo mkdir -p /mnt/storage1/owncloud/{config,data}
   sudo chown -R 1000:1000 /mnt/storage1/owncloud
   sudo chmod 700 /mnt/storage1/owncloud/{config,data}
   ```

   The stack refuses to start if either directory is missing.

4. Start the stack and inspect its status:

   ```bash
   bash start.sh
   docker compose ps
   docker compose logs --tail=100
   ```

   The server is published only on `127.0.0.1:9200`, not on the host's LAN interfaces.

5. In the Tailscale admin console, define the service `files` with endpoint `tcp:443`, ensure this host has a tag-based identity, and configure the required access policies. On the host run:

   ```bash
   bash tailserve.sh
   tailscale serve status
   ```

   Approve the host advertisement in the admin console if it is not auto-approved.

6. From a device connected to your tailnet, open `https://files.<tailnet-name>.ts.net` and sign in as `admin` with your `ADMIN_PASSWORD`. Use the same URL in the ownCloud desktop and mobile apps.

## How HTTPS works

Tailscale Serve terminates the trusted HTTPS connection, then connects to oCIS over loopback using oCIS's self-signed certificate (`https+insecure`).

oCIS also has to reach its own public URL to validate logins. Compose resolves `OCIS_DOMAIN` to the container itself, so this does not depend on Docker DNS or on the host reaching its own Tailscale Service. Because that connection sees the self-signed certificate, `OCIS_INSECURE=true` is set, which disables certificate verification for oCIS's internal connections. Do not reuse this configuration for an internet-facing server.

## Operations

Run helpers with `bash` from any working directory:

```bash
bash /path/to/myfiles/start.sh       # Start
bash /path/to/myfiles/stop.sh        # Stop; preserve persistent data
bash /path/to/myfiles/tailserve.sh   # Advertise HTTPS to the tailnet
bash /path/to/myfiles/tailrm.sh      # Drain and remove only svc:files on this host
```

Stopping the Compose stack does not remove its data or the Tailscale configuration. `tailrm.sh` drains the service, then prompts before clearing its host configuration. It does not remove the service definition in the admin console.

`ADMIN_PASSWORD` sets the initial password. Change it later in the web interface; for a forgotten password, see [password reset for IDM users](https://doc.owncloud.com/ocis/8.2/admin/deployment/general/general-info.html).

Email notifications are optional. Set the `SMTP_*` values in `.env`, then run `bash start.sh` again.

## Backups and recovery

**This project does not automate backups.** Back up `OCIS_CONFIG_DIR` and `OCIS_DATA_DIR` together, to separate storage. The config directory holds generated secrets that the data depends on, and the data directory relies on extended attributes, so use a tool that preserves them. Stop the stack for a consistent copy:

```bash
bash stop.sh
sudo rsync -aHAX /mnt/storage1/owncloud/ /path/to/backup/owncloud/
bash start.sh
```

Keep a secure copy of `.env` as well, and verify a restore on a separate test system. See the [oCIS backup guide](https://doc.owncloud.com/ocis/8.2/admin/maintenance/b-r/backup.html).

## Updates

The image is pinned to 8.2.4. Before changing `OCIS_VERSION`, make and verify a backup and read the release notes. For a new minor or major release (including 9.x), follow the [upgrade guide](https://doc.owncloud.com/ocis/8.2/admin/migration/upgrading-ocis.html) and the target version's documentation, and compare its example deployment against this Compose file. Then update the version in `.env`, `.env.example` and `docker-compose.yml`, and run:

```bash
docker compose pull
docker compose up -d
docker compose ps
```

Do not assume downgrading is supported.
