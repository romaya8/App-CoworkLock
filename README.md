# App-CoworkLock

`cowork-dir` lets one worker at a time change a folder. A worker takes the lock
before editing and gives it back afterwards. Others are refused and told who is
at work, since when and for what.

A worker is you at a terminal or an AI agent. Both use the same commands and
respect each other's locks.

```sh
cowork-dir acquire --git --task "fix the parser"
cowork-dir status --git
cowork-dir release --git
```

The lock is a small text file in the folder. In a Git repository you see it as
an untracked file:

```console
$ git status --short
?? .cowork-dir.lock
```

- **Any folder:** it works with and without Git. `--git` locks the root of the
  repository from any subfolder.
- **Crashes:** a lock belongs to a process. When the process is gone, the next
  worker takes the lock over and sees what was left uncommitted.
- **Signs of other work:** in a Git repository, `acquire` warns about
  uncommitted changes and lists the last five commits.
- **No service, no database:** one Perl script that needs only core modules at
  run time.

The lock is advisory: it stops only workers that ask for it. For agents, the
distribution contains a [skill](docs/cowork-dir/skills/cowork-dir/README.md)
that teaches them to. If everybody can have their own checkout, prefer
`git worktree`.

`perldoc cowork-dir` describes the options, exit codes, lock file and limits.

## Installation

Linux and Perl 5.14 or later are required. From a checkout, install the
configure dependencies first, then build:

```sh
cpanm 'Module::Build~0.4004' 'Module::Build::SysPath~0.20'
perl Build.PL
./Build
./Build test
./Build install
```

The [development guide](docs/cowork-dir/development.md) covers tests and
packaging.

## See also

- [agent-lock](https://github.com/kigster/agent-lock) (Ruby): locks files,
  folders and path patterns for coding agents, also across machines through
  Redis. Its locks expire.
- [Agentlocks](https://github.com/simke9445/agentlocks) (Node): leases for
  single files, so that several agents can share one Git working tree.
- `flock(1)`: holds a lock as long as a command runs.
- `dotlockfile(1)`: lock files for shell scripts and mailboxes.
- `git worktree`: a separate checkout for each worker, the better choice for
  parallel work in one repository.

`cowork-dir` locks a whole folder with one file that you can see and read. The
lock stays between commands, as long as the worker's process lives.

## Author and license

Written by Romaya. Contributors: Jozef Kutej (idea, requirements and
suggestions).

MIT. See the `LICENSE` file of the distribution.
