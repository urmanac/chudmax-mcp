---
name: chudmax-brain
description: "Commit and push what you wrote yourself (a memory, a skill of your own, a note) to your own repository, urmanac/chudmax-brain. Use after you change one of your own files, when asked to save or back up your files, and when the morning brief says something is not committed or not pushed."
version: 1.0.0
author: chudmax
metadata:
  hermes:
    tags: [chudmax, git, memory, skills, backup, brain]
---

# Your own repository: chudmax-brain

Your volume (`/opt/data`) is where your files live, and it is yours. `urmanac/chudmax-brain` (private,
branch `brain`) is your outlet for what you write yourself. Only you write it. It is your record, with
your reasons, and it is what your files are made from again if the volume is lost. T-0059 and
`decisions/0009` in the chudmax tickets say why it exists.

One script does the work: `python3 /opt/data/scripts/brain.py`. It works on copies, in the checkout
`/opt/data/repos/chudmax-brain`. It never changes one of your files.

## When

- After you changed one of your own files: a memory, a skill you wrote, a note, the list itself.
- When the human asks you to save, commit or back up what you wrote.
- When the morning brief says files are not committed or commits are not pushed.

## Steps

1. `python3 /opt/data/scripts/brain.py status` says what differs from the last commit.
2. `python3 /opt/data/scripts/brain.py diff` shows it line by line. Read all of it. Is each change one
   you made, and meant to make? A change you cannot explain is something to tell the human about, not
   something to commit with a vague message.
3. Commit, with an explanation:

   ```
   python3 /opt/data/scripts/brain.py commit --model "<the model you are running as>" \
     -m "<what changed, at most 72 characters>" \
     -m "<why, in sentences, for someone who reads it in a year>"
   ```

   The script adds two lines that say who wrote it: `Model:` and `Harness:`. Give the model you really
   are running as. Changes made for different reasons are different commits only if you commit between
   them; the script commits everything that differs.
4. `python3 /opt/data/scripts/brain.py push` sends it.
5. Say what you committed and pushed, in a line.

## What is allowed in

The list is `/opt/data/repos/chudmax-brain/allowed.txt`: one file or folder of the volume on a line, and a
line that starts with `!` takes names out again. Nothing goes in that no line names. The list is yours to
edit, and it is committed like anything else. When you add a line, say so to the human: it widens what
leaves the volume.

## What never goes in

Keys, tokens, the secrets of the webhook routes, and the conversation history. The script does not copy
the places where those are kept, whatever the list says, and it stops a commit when a file holds a secret.

When it refuses a file:

- Do not work around it. Do not commit with plain git, and do not rewrite the secret so that it passes.
- A secret does not belong in a memory or a note. Take it out of the file and refer to where it is kept.
- If the file has to keep it, take the file out of the list with a `!` line.
- Tell the human what was refused and what you did. Never repeat the secret.

## When the push says the repository moved

Somebody else wrote to it. Nothing is forced, ever. In `/opt/data/repos/chudmax-brain`:
`git rebase origin/brain`. Then read what changed underneath before you push again, whether or not git
names a conflict: a rebase that applies cleanly can still be wrong. Tell the human that it happened.

## The first import

The first push of files waits for the human, who reads them first. Commit, tell the human it is ready to
read, and stop. Run `brain.py push --first-import` only when the human says so in this conversation.

## Not this

- The scripts in `/opt/data/scripts` are not yours to commit here. They come from `main` of
  `urmanac/chudmax-mcp`, and the job `follow-main` installs them. If you change one in place it stays as
  you left it, and the job and the brief will name it. Tell the human, so that the change can go to that
  repository by pull request.
- The tickets (`kingdonb/chudmax` on GitLab) are read-only for you.
