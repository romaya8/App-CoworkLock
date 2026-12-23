# `cowork-dir` skill

This skill teaches an agent to lock a folder before it changes files there, that
agents and people do not overwrite each other's work. It covers what to do when
a lock is refused, which Git commands to avoid while holding one, and how to
work in several repositories without blocking other agents.

The command alone is not enough: the lock is advisory and protects a folder only
if everybody asks for it. An agent may overlook a skill, so also put one
sentence into the instructions it always reads, such as `CLAUDE.md` or
`AGENTS.md`:

```markdown
Load the `cowork-dir` skill and lock the folder before you change files in it.
```

## Find the installed skill

The installer puts this folder below the documentation directory of the Perl it
was installed with. Print the path of `SKILL.md` with that same Perl:

```sh
perl -MApp::CoworkLock::SPc -E 'say App::CoworkLock::SPc->docdir . "/cowork-dir/skills/cowork-dir/SKILL.md"'
```

Link or copy the folder into the skill directory of your agent, for example
`~/.claude/skills/`.

## Navigation

- [SKILL.md](SKILL.md): the procedure for the agent.
- `perldoc cowork-dir`: commands, options, exit status and lock file.

## Comparable tools

- [agent-lock](https://github.com/kigster/agent-lock) locks path patterns, also
  across machines through Redis, and ships a skill as well. Its author gives the
  same advice to repeat the rule in the instructions that are always loaded.
- [Agentlocks](https://github.com/simke9445/agentlocks) hands out leases for
  single files in one working tree.
