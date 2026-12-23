---
name: cowork-dir
description: >-
  Use before changing files in a repository or folder that other agents or
  people may work in, when `cowork-dir` or a `.cowork-dir.lock` file comes up,
  and when a plan needs steps that lock and release folders. Not for reading
  without a following change.
---

# Locking a Folder With `cowork-dir`

One worker at a time, a person or an agent, changes a folder. The lock is
advisory: it works only because everybody asks for it. `perldoc cowork-dir` has
all options.

```sh
cowork-dir acquire --git [DIR] --task "SHORT TASK"
cowork-dir release --git [DIR]
```

Always pass `--git`, also to `release` and `status`: it finds the root of the
repository from any subfolder, and uses `DIR` itself outside of git.

## Procedure

1. Acquire the lock before you read the files you will change. If you have read
   them earlier, read them again.
1. **Write only after exit 0.** Otherwise change nothing in that folder:
   - Exit 1: another worker holds it. Do the work that does not need this
      folder first. Then try once more with `--wait 60`. If that is refused too,
      stop and tell the user who holds the lock, since when and for what.
   - Exit 2: the lock does not work here, for example in a sandbox. Tell the
      user the message.
1. Look at the uncommitted changes that `acquire` lists. They are someone
   else's, maybe unfinished. Leave them alone and mention them to the user.
1. Commit by path: `git commit -m "..." -- FILE...`, after `git add FILE...`
   for new files.
1. Release after the commit, or when you hand uncommitted changes to the user.
   Keep the lock while you wait for an answer in the middle of the task.

## Several Folders

Keep the main folder of the task locked for the whole task. Lock any other one
only for the step that changes it: acquire, read, edit, commit, release. Do
these steps last, after you released the main folder. If one is needed earlier,
acquire it without `--wait`: never wait for one lock while you hold another.

## Rules

- While you hold a lock, do not run `git add -A`, `git add .`, `git stash -u` or
  `git clean`: they commit or remove the lock file.
- Never delete, edit or ignore `.cowork-dir.lock`. A lock of a dead process
  needs no help, `acquire` takes it over.
- `release --force` only when the user says so. Do not use `--pid` to get around
  a missing agent process.
- Release as often as you acquired. A subagent and its main session count as one
  holder, and only the last `release` frees the folder. So the lock does not
  keep subagents of one session apart: give them different files.
- For parallel work in one repository use `git worktree`. Every worktree has its
  own lock.
