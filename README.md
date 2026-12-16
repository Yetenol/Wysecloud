# wysecloud-gitops

Declarative config for the `wysecloud` home server (Fedora CoreOS): OpenCloud,
Immich and anything else run as Podman quadlets.

Pushing to `main` changes the running system within 5 minutes. The same repo
rebuilds the machine from scratch.

```mermaid
flowchart LR
  A[git push] --> B[GitHub]
  B -->|every 5 min| C[wysecloud-gitops-sync.timer]
  C --> D{quadlet -dryrun ok?}
  D -->|no| E[service fails, nothing applied]
  D -->|yes| F[install changed files under /etc]
  F --> G[daemon-reload + tmpfiles]
  G --> H[restart affected containers]
```

## Layout

| Path | Purpose | Applied by |
|---|---|---|
| `etc/` | Mirrored to `/etc` (quadlets, app config, tmpfiles, firewall, Zincati) | Ignition at install, then sync timer live |
| `bootstrap/files/` | Host basics: sync and restore scripts and units, data disk mount, hostname | Ignition, once at install |
| `bootstrap/config.bu` | Complete install config: SSH key + `bootstrap/files/` + `etc/` | `build.sh` |
| `bootstrap/config.ign` | Built from `config.bu`, committed. The installer fetches it from GitHub. | `coreos-installer` |

This repo is meant to be public: it contains no secrets. They are restored from
the backup on the data disk on first boot.

## Adding a service (e.g. Miniflux)

1. Add `etc/containers/systemd/miniflux.container` (plus `.network` / `.volume` files).
   Prefer Podman volumes (`Volume=miniflux-db.volume:/var/lib/postgresql/data`).
   For host bind mounts, add the directory to `etc/tmpfiles.d/wysecloud-gitops.conf`.
2. Secrets never go in git. Create the env file on the host
   (e.g. `/etc/miniflux/miniflux.env`, mode 0600). Backup and restore currently
   cover only `/etc/immich`, `/var/lib/immich` and `/var/lib/opencloud`: extend
   `wysecloud-backup` (host only) and `wysecloud-restore` for the new service's
   secrets and data, or a reinstall loses them.
3. Check locally: `QUADLET_UNIT_DIRS=etc/containers/systemd /usr/libexec/podman/quadlet -dryrun`
4. Push. To deploy immediately: `sudo systemctl start wysecloud-gitops-sync`.
   Logs: `journalctl -u wysecloud-gitops-sync`.

Removing a file from `etc/` stops its service and deletes it from `/etc`.
Files in `/etc` that the repo never contained are not touched.

## Sync rules

- A changed `.container` file restarts its service.
- A changed `.network` / `.volume` file starts its service. It does not recreate an
  existing network or volume.
- Any other changed file restarts every `.container` that mentions its path
  (e.g. `/etc/immich/immich-config.json` → `immich-server`).
- `etc/sysconfig/nftables.conf` is loaded with `nft -f` (only replaces the `wysecloud`
  table; Podman's tables stay). Opening a port for a new service = add a rule here.
- A changed file in `etc/zincati/` restarts Zincati.
- If any quadlet fails `quadlet -dryrun` or the firewall fails `nft -c`, nothing is
  applied and the service fails.
- Hand edits to managed files are reverted on the next run.


## Reinstalling

1. Run `sudo systemctl start wysecloud-backup` for a fresh backup on the data disk.
2. Boot the Fedora CoreOS live ISO and run:
   ```sh
   sudo coreos-installer install /dev/sda \
     --ignition-url https://raw.githubusercontent.com/Yetenol/wysecloud-gitops/main/bootstrap/config.ign
   ```
   `/dev/sda` is the internal SSD. The USB data disk (`sdb`) must stay untouched.
3. Reboot. On first boot:
   - Ignition writes `etc/`, so the firewall and quadlets are in place immediately.
   - `wysecloud-restore-files` copies `/etc/immich` (secrets), `/var/lib/opencloud`
     and `/var/lib/immich/data` back from `@ssd-state` on the data disk.
   - `wysecloud-restore-db` loads the newest Immich DB dump into the fresh
     Postgres before `immich-server` starts (about 1–2 minutes).
   - The sync timer clones this repo and takes over.

Each restore step only runs if its target is missing or empty, so on normal
boots they do nothing. Logs: `journalctl -u 'wysecloud-restore-*'`.

After changing `bootstrap/` or `etc/`, run `bootstrap/build.sh` and commit
`bootstrap/config.ign`. A stale `config.ign` is corrected by the first sync,
but files deleted from the repo since the last build would linger.

**Not in this repo:** `wysecloud-backup`/`wysecloud-offsite` (host-only for now),
so a reinstalled system has no nightly backup until they are reinstalled by hand
or added here. They are not in `@ssd-state` either.
