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

The `backup/` folder provides a nightly rsync mirror of `/mnt/storage1/owncloud/` (the `config` and `data` directories) to `/mnt/wdred/owncloud-backup/current`, run by a systemd timer at 03:30 America/New_York. Replaced or deleted files are kept in `/mnt/wdred/owncloud-backup/_deleted/<date>_<time>` for 30 days.

Each run copies while oCIS is running, then stops it for a short final pass so that config, data and extended attributes are consistent, and starts it again. oCIS is unavailable during that final pass. It is also restarted if the final pass fails, and is left stopped if it was not running.

After the stack has started at least once, run these on the Ubuntu host as the non-root user (with Docker access) that will own the backup:

```bash
bash backup/setup.sh              # install tools, check paths, create the destination (uses sudo)
bash backup/install.sh            # install and enable the timer (uses sudo; service runs as you)
sudo systemctl start myfiles-backup.service   # run now; check the result before relying on the timer
systemctl list-timers myfiles-backup.timer
journalctl -u myfiles-backup.service
bash backup/install.sh --uninstall
```

The service runs as your user with the `CAP_DAC_READ_SEARCH` capability, which lets it read the UID 1000 files without changing their permissions. It also lets the service read any file on the host. The copies in the backup are owned by your user. To preview a run, grant the same capability:

```bash
sudo systemd-run --pipe --wait -p User="$(id -un)" -p AmbientCapabilities=CAP_DAC_READ_SEARCH \
  bash "$PWD/backup/backup.sh" --dry-run
```

Edit `backup/backup.conf` to change paths or retention. `SRC` must contain the `config` and `data` directories named in `.env`; run `bash backup/setup.sh` again to check this. If changing paths, also update the mount and write paths in `backup/systemd/myfiles-backup.service` and reinstall the units.

### Restore

Stop the stack, mirror the backup to the source, restore ownership, and start again. This **replaces** the current config and data with the backup:

```bash
bash stop.sh
mountpoint /mnt/storage1 && mountpoint /mnt/wdred &&
  sudo rsync -aHX --numeric-ids --delete /mnt/wdred/owncloud-backup/current/ /mnt/storage1/owncloud/ &&
  sudo chown -R 1000:1000 /mnt/storage1/owncloud &&
  bash start.sh
```

Individual older files are under `_deleted/<date>_<time>/`, in `live` or `final` depending on which pass replaced them. oCIS stores files with internal metadata, so copying single files back is not a supported way to recover a user's file; restore config and data as a matching set.

**This mirror alone is not a complete strategy.** It is on the same host, so keep another copy elsewhere. `.env` is not included; keep a secure copy of it. Verify a restore on a separate test system. See the [oCIS backup guide](https://doc.owncloud.com/ocis/8.2/admin/maintenance/b-r/backup.html).

## Updates

The image is pinned to 8.2.4. Before changing `OCIS_VERSION`, make and verify a backup and read the release notes. For a new minor or major release (including 9.x), follow the [upgrade guide](https://doc.owncloud.com/ocis/8.2/admin/migration/upgrading-ocis.html) and the target version's documentation, and compare its example deployment against this Compose file. Then update the version in `.env`, `.env.example` and `docker-compose.yml`, and run:

```bash
docker compose pull
docker compose up -d
docker compose ps
```

Do not assume downgrading is supported.
