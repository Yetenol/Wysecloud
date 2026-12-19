# wysecloud-gitops

Declarative config for the `wysecloud` home server (Fedora CoreOS): OpenCloud,
Immich and anything else run as Podman quadlets.

Pushing to `main` changes the running system within 5 minutes. The same repo
rebuilds the machine from scratch.

How a push reaches the server:

1. You push to GitHub.
2. Every 5 minutes `wysecloud-gitops-sync.timer` pulls the repo.
3. It checks the quadlets with `quadlet -dryrun` and the firewall with `nft -c`.
   If either fails, the service fails and nothing is applied.
4. Otherwise it installs the changed files under `/etc`,
5. runs `systemctl daemon-reload` and tmpfiles,
6. and restarts the affected containers.

## Layout

| Path | Purpose | Applied by |
|---|---|---|
| `etc/` | Mirrored to `/etc` (quadlets, app config, tmpfiles, firewall, Zincati, rpm-ostree layering lock) | Ignition at install, then sync timer live |
| `bootstrap/files/` | Host basics: sync, init and backup scripts and units, data disk mount, hostname | Ignition, once at install |
| `bootstrap/config.bu` | Complete install config: user `anton` with SSH key, time zone, `bootstrap/files/`, `etc/` | `build.sh` |
| `bootstrap/config.ign` | Built from `config.bu`, committed. The installer fetches it from GitHub. | `coreos-installer` |

This repo is meant to be public: it contains no secrets.

## What lives where

The SSD holds only the OS, this repo and re-downloadable caches. Everything
else lives on the USB data disk, which the services use directly, so the SSD
can be reinstalled without any backup or restore.

| Kind | Where | Backed up |
|---|---|---|
| Config written by hand (quadlets, `immich-config.json`, firewall) | this repo | git |
| Data and the generated config/secrets that belong to it | data disk: `@opencloud`, `@immich` | nightly snapshots + offsite |
| Regenerable cache (Immich thumbnails, encoded videos) | data disk: `@immich-cache` | no |
| Re-downloadable (container images, ML models) | SSD | no |

- `/var/mnt/data`
  - `@opencloud`: OpenCloud data, mounted as `/var/lib/opencloud`
    - `config/`: `opencloud.yaml`, `init-output.txt` (admin password)
    - `tls/`: self-signed certificate
  - `@immich`
    - `secrets/`: `db.env`, `album-creator.env`
    - `postgres/`: Immich database (nodatacow)
    - `data/`: library, upload, profile, backups (Immich DB dumps)
  - `@immich-cache`: thumbs, encoded-video (not backed up)
  - `@snapshots`: written by `wysecloud-backup`

Generated config such as `opencloud.yaml` or the DB password is treated as data:
it only works with the data next to it, so it lives and is backed up with it.

`wysecloud-init` runs before the containers. On an existing disk it only checks
the layout. On a brand-new disk it creates the subvolumes and generates the
secrets, the OpenCloud config and a certificate. It refuses to generate a secret
next to existing data it would not match (e.g. a DB without `db.env`).
`album-creator.env` (`API_KEY=…`) has to be created by hand in the Immich web UI;
until then `immich-folder-albums` stays off.

## Adding a service (e.g. Miniflux)

1. Add `etc/containers/systemd/miniflux.container` (plus `.network` / `.volume` files).
   Put its data and secrets on the data disk, e.g. a `@miniflux` subvolume
   (`Volume=/var/mnt/data/@miniflux/db:/var/lib/postgresql/data:Z`,
   `EnvironmentFile=/var/mnt/data/@miniflux/secrets/miniflux.env`,
   `RequiresMountsFor=/var/mnt/data`). Pure caches can go to the SSD; add those
   directories to `etc/tmpfiles.d/wysecloud-gitops.conf`.
2. Secrets never go in git. Extend `wysecloud-init` to create the directories
   and generate the secrets on a brand-new disk, and add the subvolume to
   `SUBVOLS` in `wysecloud-backup` and `wysecloud-offsite`.
3. Check locally: `QUADLET_UNIT_DIRS=etc/containers/systemd /usr/libexec/podman/quadlet -dryrun`
4. Push. To deploy immediately: `sudo systemctl start wysecloud-gitops-sync`.
   Logs: `journalctl -u wysecloud-gitops-sync`. Changes to `bootstrap/` are
   not synced: install them on the host by hand.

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

## Backups

`wysecloud-backup.timer` (03:00) takes read-only snapshots of `@opencloud` and
`@immich` in `@snapshots` (14 daily + 6 monthly). Snapshots are atomic, so the
live Postgres directory is crash-consistent; Immich's own nightly DB dump in
`@immich/data/backups` is included as well. On success `wysecloud-offsite`
uploads the newest snapshots with restic.

`wysecloud-offsite` does nothing until `/etc/wysecloud/offsite.env` exists. Its
config and credentials (`systemd-creds --with-key=host`) live on the SSD, so
after a reinstall they have to be set up again.

## Reinstalling

1. Boot the Fedora CoreOS live ISO. Find the internal SSD: it is the disk with
   `TRAN` = `sata` in `lsblk -o NAME,SIZE,TRAN,MODEL`. Install to its
   `/dev/disk/by-id/ata-…` path, not to `/dev/sdX`: with the USB disk plugged in,
   `sda` and `sdb` can swap, and the installer wipes the whole target disk.
   ```sh
   ls -l /dev/disk/by-id/ | grep ata-
   sudo coreos-installer install /dev/disk/by-id/ata-<model>_<serial> \
     --ignition-url https://raw.githubusercontent.com/Yetenol/wysecloud-gitops/main/bootstrap/config.ign
   ```
2. Reboot. On first boot Ignition writes `etc/` and `bootstrap/files/`, the
   data disk is mounted, `wysecloud-init` finds the existing layout, and the
   containers start on the existing data. The sync timer clones this repo and
   takes over. Nothing is restored. Container images and ML models are
   downloaded again.

Unattended alternative: `bootstrap/build-installer.sh <work-dir>` builds
`wysecloud-installer.iso` (live ISO with `config.ign` embedded). Write it to a
USB stick and boot wysecloud from it: it installs to the only SATA disk after a
30 s countdown (it refuses if there is not exactly one) and powers off. Remove
the stick before powering on again, or it reinstalls. Rebuild the stick after
changing `config.ign`.

If the data disk is missing, `wysecloud-init` and every container that needs it
fail instead of starting empty. Logs: `journalctl -u wysecloud-init`.

## The data disk

The data disk is found by its filesystem label `wysecloud-data`, not by UUID
or device name, so it can be replaced by any btrfs filesystem with that label.
Keep the label unique: with two filesystems labelled `wysecloud-data` attached,
either one may be mounted.

- New disk: `sudo mkfs.btrfs -L wysecloud-data /dev/disk/by-id/<disk>-part1`.
  On the next boot `wysecloud-init` creates the subvolumes and secrets.
- Moving to a bigger disk: copy the subvolumes over with `btrfs send`/`receive`
  (or `btrfs replace` in place), then make sure only the new disk carries the label.
- Relabel an existing disk (works while mounted):
  `sudo btrfs filesystem label /var/mnt/data wysecloud-data`.

After changing `bootstrap/` or `etc/`, run `bootstrap/build.sh` and commit
`bootstrap/config.ign`. A stale `config.ign` is corrected by the first sync,
but files deleted from the repo since the last build would linger.

A file in `bootstrap/files/` or `etc/` whose path already exists in the FCOS
image (e.g. `/etc/rpm-ostreed.conf`) must be listed under `storage.files` in
`config.bu` with `overwrite: true`, otherwise Ignition fails on first boot.

## TODO

- CI-validate the Ignition config on every push: rebuild `config.ign` from
  `config.bu`, fail if it differs from the committed file, run
  `ignition-validate`, and boot it in a FCOS VM to catch runtime errors such as
  writing over existing files.
