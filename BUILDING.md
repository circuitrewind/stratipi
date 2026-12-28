# BUILD(1) — FreeBSD Disk Image Builder

## NAME

`build` — assemble FreeBSD disk images from a dependency chain of project
directories

## SYNOPSIS

```
build <target> [clean] [-l] [-c <compressor>] [--arch <arch>]
```

## DESCRIPTION

`build` is the entry point for constructing FreeBSD disk images. A **project**
is a directory in the repository tree; a **target** is the project the user
names on the command line. Targets are built on top of a **dependency chain**:
each project may declare base projects, and the build assembles the image for
the whole chain in dependency order (base first, target last).

The build runs as root and requires a FreeBSD host with `mdconfig`, `gpart`,
`zpool`/`zfs`, `pkg`, `newfs_msdos`, and `zstd`. It executes under `flua`
(FreeBSD's Lua 5.4); every Lua file except `build` itself is a pure module
required by `build` — there are no stand-alone scripts.

The general flow: create a sized image file, partition it (mbr or gpt), create
a ZFS pool on it, create the datasets described by each project, install
pkgbase and user packages, fix ownership from a metalog, overlay each project's
directories into the image, install the bootloader, then finalize: rename the
root dataset to the build date, take a recursive factory snapshot, send it
compressed, tear down the pool, compress the image, and write checksums.

Artifacts are written to `release/` (see ARTIFACTS).

## OPTIONS

`<target>`
:   Project directory to build. Required.

`clean`
:   Sub-command; see SUBCOMMANDS.

`-l`
:   Log the session to `release/<target>.log`. Headers are written plain to
    the log and styled on the terminal; all other output is plain text.

`-c <compressor>`
:   ZFS compression for the image contents. One of `on`, `off`, `lzjb`, `lz4`,
    `zle`, `gzip-1..9`, `zstd-1..19`, `zstd-fast[-1..19]`. Default `zstd-9`.

`--arch <arch>`
:   Target architecture (e.g. `aarch64`, `amd64`). Overrides the `ARCH`
    config key. Default `inherit` — the build host's architecture (`uname -m`,
    with FreeBSD's `arm64` mapped to `aarch64`).

`-h`, `--help`
:   Print usage and exit.

Options and the target may appear in any order.

## SUBCOMMANDS

### clean

`build <target> clean` recovers leftover build state and removes artifacts,
then exits without building.

Recovery **discovers and confirms**: it looks for ZFS pools, `md` devices, and
mounts left behind by a previous crashed or interrupted build, shows them, and
asks `y/N` before removing anything. When stdin is not a terminal (no
prompting possible), it reports the leftovers but leaves them in place.

It then removes this target's artifacts from `release/` — the image, its
compressed forms, the send stream, the checksum file, and the manifest — plus
the previous session's log, unless the current session is itself writing one
under `-l`.

## ENVIRONMENT

`compress`
:   Same as `-c`.

`log`
:   Set to `1` to enable logging, same as `-l`.

`ARCH`
:   Same as `--arch`.

## PROJECTS

A project is a directory containing any of the following files. All are
plain text; `#` and `;` begin comments (stripped everywhere).

### depends

One base-project name per line. Dependency resolution is a post-order DFS
with dedup: a project always follows its own dependencies, so the chain is
topologically ordered (a base never builds after the project that needs it).
A cycle, or a name with no matching directory, is a fatal error.

### config

`key=value` pairs (see CONFIGURATION KEYS). Configs are merged across the
whole chain — a project's own file is loaded after (and overrides) those of
its dependencies. The effective value of any key is: **config file, then
environment, then default**.

A project that declares no `PARTITION` (directly or inherited) is a base
dependency, not a build target: `build` refuses it with an explanatory error.

### builddeps

Package names (whitespace-separated, one or more per line) installed on the
**host** with `pkg` before the build begins. Collected from every project in
the chain.

### pkglist

Package names installed **into the image** (pkgbase plus user packages, via
`pkg -r`). Collected from every project in the chain; the exact package
versions used are recorded in the manifest artifact.

### datasets

An ini-style file describing the ZFS layout for the image. Each `[section]`
is a pool-relative dataset path (e.g. `[/ROOT]`); the lines beneath it are
properties. Special cases:

- `size=<size>` creates a **zvol** (`zfs create -V`) rather than a dataset.
- A section whose properties include `org.freebsd:swap=on` is created with
  `-u` — swap must never mount on the builder.
- All other datasets mount at create time so hooks can write to them.

After every project's datasets are created, the pool root is mounted with all
its children.

## CONFIGURATION KEYS

| Key | Meaning | Default |
|---|---|---|
| `ARCH` | Target architecture. `inherit` resolves to the host arch. | `inherit` |
| `PARTITION` | Partition table type: `mbr` or `gpt`. **Required** — its absence marks the project as a base dependency, not a target. | *(none)* |
| `IMAGE_SIZE` | Size of the disk image file (`truncate -s` syntax: a number with an optional K/M/G/T/P suffix). | `7G` |
| `EFI_SIZE` | Size of the EFI/FAT boot partition. | `100M` |
| `GPART_ALIGN` | Partition alignment for `gpart add -a` (industrial SD cards use `4M` erase blocks). | `1M` |
| `EFI_FILES` | Directory whose contents are copied into the boot partition. | *(empty — none)* |
| `VERSION_MAJOR` | FreeBSD major version (pkgbase selection, ABI, OSVERSION). | `15` |
| `VERSION_MINOR` | FreeBSD minor version. | `2` |

## HOOKS

A hook is `<project>/<name>.lua`. Hooks run **per project, in dependency
order** (base first, target last); a project without the file simply skips
that phase. A hook receives the build record as its only argument:

```lua
-- my-hook.lua
local build = ...
-- build.root, build.project, build.project_dir, build.pool, ...
```

A hook that raises an error aborts the build. The lifecycle phases, in order:

1. `pre-package` — before pkgbase and user package installation
2. `post-package` — after packages are installed and the manifest written
3. `pre-install` — before the overlay is installed
4. `post-install` — after the overlay, version file, and bootloader
5. `finalize` — owns the entire build tail: dataset rename, snapshot, send
   stream, teardown, image compression, checksums. Exactly one `finalize`
   hook must exist in the chain or the build fails; the tail is
   freebsd-owned, so downstream projects should not add one.

## OVERLAY FILESYSTEM

After packages are installed, each project in the chain contributes an
**overlay**: every top-level **directory** in the project dir is copied into
the image root with `cp -vRP` (preserve attributes, dereference no symlinks,
recursive). Top-level plain files in a project dir are not overlaid.

The overlay runs **after the EFI partition is mounted**, which is deliberate:
files a project places under `boot/` write through to the FAT boot partition.
Overlay files keep the ownership and permissions they have in the source
tree; the metalog permission fixups apply only to the pkg-managed tree.

## ARTIFACTS

All artifacts land in `release/`:

| Artifact | Contents |
|---|---|
| `<target>.img` | The raw disk image |
| `<target>.img.zst` | The image, zstd-compressed |
| `<target>.zfs.zst` | Compressed ZFS send stream of the factory snapshot — the **upgrade** vehicle |
| `<target>.manifest` | Package names/versions used (`pkg query %n-%v`) |
| `<target>.checksum` | sha256 checksums of the artifacts |
| `<target>.log` | Session log (with `-l`) |

## SEE ALSO

`zfs(8)`, `zpool(8)`, `gpart(8)`, `mdconfig(8)`, `pkg(8)`, `flua(1)`
