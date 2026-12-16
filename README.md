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
| `bootstrap/files/` | Host basics: sync script and timer, data disk mount, hostname | Ignition, once at install |
| `bootstrap/config.bu` | Butane config: `bootstrap/files/` + `etc/` | `build.sh` |
| `bootstrap/install.bu.example` | Template for the secret part of the install config | `build.sh` |

## Adding a service (e.g. Miniflux)

1. Add `etc/containers/systemd/miniflux.container` (plus `.network` / `.volume` files).
   Prefer Podman volumes (`Volume=miniflux-db.volume:/var/lib/postgresql/data`).
   For host bind mounts, add the directory to `etc/tmpfiles.d/wysecloud-gitops.conf`.
2. Secrets never go in git. Create the env file on the host
   (e.g. `/etc/miniflux/miniflux.env`, mode 0600) **and** add it to your local
   `bootstrap/install.bu` so a reinstall has it too.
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

1. Create a read-only deploy key for this repo and save it as
   `bootstrap/secrets/deploy_key`. Put the env files in `bootstrap/secrets/`.
2. `cp bootstrap/install.bu.example bootstrap/install.bu` and fill in your SSH key.
3. `bootstrap/build.sh`
4. `sudo coreos-installer install /dev/sdX --ignition-file bootstrap/install.ign`

Ignition writes `etc/` directly, so the firewall and all services start on first
boot. The sync timer then clones the repo and takes over.

**Not in this repo:** state that must come from backup. That covers
`/var/lib/opencloud/config/opencloud.yaml` (generated secrets),
`/var/lib/opencloud/tls`, `/var/lib/immich/postgres` and the data on the HDD.
