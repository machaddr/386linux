# Prepare a kernel update

The project compares each candidate with Linux 3.7.10 for the 386 and
Linux 7.0.14 for the 486. Linux 3.8 dropped `CONFIG_M386`. Linux 7.1
dropped `CONFIG_M486` and `CONFIG_M486SX`. These comparisons use the
last stable patch in each feature series. Older longterm branches can
receive later fixes and still have a legacy CPU option.

Run the updater on a Linux filesystem with Perl 5.16 or later, Git, curl,
GNU tar, xz and gzip. Allow roughly 12 GiB of working space. In WSL2, use
a directory under the Linux home directory.

```sh
perl scripts/kernel-update.pl --version 7.3.0 --work-dir "$HOME/386linux-upstream"
perl scripts/kernel-update.pl --latest --work-dir "$HOME/386linux-upstream"
```

The first command prepares the release from pinned SHA-256 values.
Upstream calls its archive `linux-7.3.tar.xz`. The second reads
kernel.org's latest stable release from `releases.json` and uses
the upstream checksum index when a version is not yet pinned.
Verify the upstream signature before adding a new archive digest to
`kernel/policy/releases.sha256`. See https://www.kernel.org/signature.html.

Use `make latest-kernel` to compile the latest candidate with the SDK.
To choose your own output directory, pass `--build-dir` to the Perl
updater and set `CROSS_COMPILE` to the SDK compiler prefix. The kernel
builder applies patches to a private copy and checks the resolved CPU
settings. The release image uses its own explicit pin.

## Inspect the prepared tree

Under the work directory, the updater publishes `linux-<version>/`
once all its inputs and reports are ready. A lock serializes updates to
one work directory. A failed extraction or comparison leaves earlier
snapshots available. Use a fresh work directory after a policy change
to keep the previous snapshot. If a cached archive fails verification,
remove that archive from `cache/` and rerun the updater.

- `source/` contains the candidate after pruning.
- `baselines/` holds the two unmodified historical trees.
- `reports/*.cpu.patch` shows changes to the x86 CPU choice menu.
- `reports/*.patch.gz` holds complete upstream-to-upstream diffs,
  including binary changes. Open them with `zless`.
- `reports/pruned.txt` lists the paths removed from the candidate.
- `manifest.json` records versions, archive and policy hashes, and the
  number of paths removed.

Start a rebase with the CPU diffs and review early boot, atomics, memory
management and x87 before trying a new kernel on the test image.

## Change the driver selection

`kernel/policy/era.paths` prunes whole device families and non-x86
architectures. The 7.3-specific `kernel/policy/drivers-7.3.keep` then
selects implementation files from mixed directories such as libata.
The pruning step keeps shared headers and build metadata. New upstream
versions use the directory rules until a maintainer adds and enables a
version-specific list.

To refresh the list, build the patched kernel and all its modules in a
disposable complete source tree. Point the input collector at the
resulting Kbuild objects and the matching patched sources.

```sh
perl scripts/driver-inputs.pl /path/to/kbuild-objects /path/to/patched-source > drivers.keep.new &&
    mv drivers.keep.new kernel/policy/drivers-7.3.keep
```

Review the keep list, prepare a fresh snapshot and build from there to
catch any missing source inputs. The standalone pruner modifies the
given tree in place, so use a separate extraction for this check.

```sh
perl scripts/kernel-update.pl --prune-tree /path/to/extracted/linux > removed.txt
prove tests/kernel-update.t
```
