# Agent Instructions

This Perl distribution provides `cowork-dir`, an advisory lock for folders, used
by people and agents alike. It uses Module::Build::SysPath through `Build.PL`.
Load the `perl-module-build-syspath` skill for packaging, installed paths and
releases.

- `lib/App/CoworkLock.pm`: all logic and the version.
- `bin/cowork-dir`: thin script with the command POD, the authoritative
  description of behavior.
- `docs/cowork-dir/skills/cowork-dir/`: agent skill, installed with the
  documentation. Change `SKILL.md` only after a failing exam in `exams/`.
- `docs/cowork-dir/development.md`: build commands and how the lock works; read
  it before you change locking or packaging.

## Skill model suitability

Haiku and Opus follow the skill, see the
[exam results](docs/cowork-dir/skills/cowork-dir/exams/01_corrections.results.md).
Without it, Haiku edited a locked folder or waited for the lock without end.

## Rules

- Runtime code uses core modules only and stays compatible with Perl 5.14.
- When it is uncertain whether a holder lives, the lock counts as held. Never
  loosen this.
- Do not add `.cowork-dir.lock` to `.gitignore`: people rely on seeing it.
- When options, output or exit codes change, update the POD, the skill and the
  README together.
- Run `prove -lr t` for source tests and `./Build disttest` for the files as
  shipped. After adding or moving a file, update `MANIFEST`.
- Check POD with `podchecker` and Markdown with `mdtidy`.
