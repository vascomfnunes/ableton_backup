# Ableton Live backup script

Bash script to back up and restore Ableton Live 12.x preferences, settings, and
databases on macOS. Single file, no dependencies beyond what ships with macOS
(`bash`, `rsync`, `zip`, `unzip`).

## Install

```sh
git clone <this repo>
cd ableton_backup
chmod +x ableton_backup.sh
```

## Usage

```sh
./ableton_backup.sh backup  [-o OUTFILE] [--no-user-library]
./ableton_backup.sh restore -i INFILE  [--force]
./ableton_backup.sh list    -i INFILE
```

### Backup

```sh
./ableton_backup.sh backup
# → ableton12-backup-YYYYMMDD-HHMMSS.zip in CWD

./ableton_backup.sh -o ~/Dropbox/ableton.zip
./ableton_backup.sh backup --no-user-library   # skip ~/Music/Ableton/User Library
```

If Ableton Live is running the script warns and waits 3 seconds before
proceeding. Quit Live first for a clean snapshot of the SQLite databases.

### Restore

```sh
./ableton_backup.sh restore -i ableton12-backup-20260424-235900.zip
```

Live must not be running. By default the script prints the locations it is
about to overwrite and asks for confirmation. Existing files at each target
path are moved to `<path>.bak-<timestamp>` next to the original — nothing is
deleted. Use `--force` to skip the prompt.

### Inspect an archive

```sh
./ableton_backup.sh list -i ableton12-backup-20260424-235900.zip
```

Prints the metadata (`BACKUP_INFO.txt`) and the source paths recorded in the
manifest.

## What gets backed up

| Location | Purpose |
| --- | --- |
| `~/Library/Preferences/Ableton/Live 12.*` | `Preferences.cfg`, `Library.cfg`, User Remote Scripts, BaseFiles |
| `~/Library/Application Support/Ableton/Live 12.*` | `_autoupdates`, `Unlock` |
| `~/Library/Application Support/Ableton/Live Database` | Plugin and file databases |
| `~/Library/Application Support/Ableton/Cloud Manager` | Cloud Manager state |
| `~/Music/Ableton/User Library` | User library (skip with `--no-user-library`) |

Every `Live 12.*` version directory found is included, so multiple installed
versions are preserved.

### Excluded automatically

Crash dumps, undo history, and noisy logs:
`Crash/`, `Undo/`, `Undo.lock`, `CrashDetection.cfg`, `CrashRecoveryInfo.cfg`,
`Log.txt`, `CpuLoadLog.txt`, `Indexer.txt`, `PluginScanner.txt`,
`WebConnector.txt`, `wc.log`, `.DS_Store`.

## Archive layout

```
ableton12-backup-….zip
├── BACKUP_INFO.txt          # created_at, host, user, macos, include_user_library
├── MANIFEST.tsv             # source<TAB>archive_path, one row per entry
├── Preferences/
│   └── Live 12.x.x/…
├── ApplicationSupport/
│   ├── Live 12.x.x/…
│   ├── Live Database/…
│   └── Cloud Manager/…
└── UserLibrary/…            # only when User Library is included
```

`MANIFEST.tsv` is what restore replays — each row maps an archive path back to
its original absolute source path, so a backup can be restored on a host with
a different home directory layout only after editing the manifest.

## Notes

- macOS only (`uname -s == Darwin`). The script exits otherwise.
- The User Library can be large. The default backup includes it; pass
  `--no-user-library` if you sync it elsewhere already.
- SQLite databases (`Live Database/*.db`) are copied along with their `-wal`
  and `-shm` files. Backing up while Live is running risks an inconsistent
  snapshot — quit Live first.
