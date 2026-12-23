# Building and testing

This distribution builds with Module::Build::SysPath. `Build.PL` declares the
dependencies and `MANIFEST` lists the files in the release.

```sh
prove -lr t
perl Build.PL
./Build
./Build disttest
prove xt/author
./Build dist
```

`xt/author` holds the author tests: POD, metadata and a staged install. They
need the modules listed under `develop` in `Build.PL`, a finished `./Build` and
a generated `META.yml` (`./Build distmeta`).

After you add or remove a file, update `MANIFEST` and run `perl Build.PL` again.
Files that are not listed are neither shipped nor installed.

## How the lock works

- `App::CoworkLock` holds all logic. `bin/cowork-dir` only calls it and carries
  the manual.
- Reading the lock file and changing it is one step under `flock` on the folder
  itself. The kernel drops that `flock` when the process ends, so nothing is
  left behind.
- The lock file is replaced by a rename. This also works when another user owns
  the old file, as long as the folder is writable.
- A holder is identified by PID, process start time, boot ID, PID namespace and
  Codex thread. The host name only decides whether a different boot ID means a
  restart or another machine.
- The same holder may acquire a lock several times, and only its last release
  removes the file. Subagents run in the process of their main session and get
  the same instructions, so they lock and release too, even when told not to.
- When in doubt the lock counts as held. Taking over the lock of somebody at
  work does more harm than a refused call.

## Tests

`t/01_lock.t` runs the command on temporary folders with real processes as
holders. Nothing is mocked. The race test holds the `flock` itself until ten
processes wait for it, so that they compete.

The skill has an exam in `docs/cowork-dir/skills/cowork-dir/exams/`. It is not
part of the release. Run it as separate `claude -p` processes: subagents share
the process, and so the lock, of the session that started them.
