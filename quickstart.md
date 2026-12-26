---
title: Quickstart
layout: default
nav_order: 2
---

# Quickstart: adopt Steward in one sitting
{: .fs-8 }

Get an agent co-maintaining your repo, in supervised mode. No autonomy yet —
this is the on-ramp: read the model, wire the config, run one loop by hand, then climb.
{: .fs-5 .fw-300 }

---

## Before you start

- **A coding agent that can load skills** — anything that reads a `SKILL.md`-style procedure or a
  project rules file. Examples below use Claude Code, but nothing here depends on it.
- A **repository and an issue tracker** you maintain.
  The examples use a GitHub repository and the `gh` CLI. Your tracker and host can differ.
  With `gh`, check that it is authenticated (`gh auth status`).
- Ruby, to run `bin/config-lint` from the steward-os checkout.
- **Steward checked out locally** (`git clone https://github.com/nesquena/steward-os`) — you'll copy its skills in, or load them from it, in step 2.
- An open issue or PR you can practice on.

You do **not** need any autonomy, scheduled jobs, or a chat integration to start. Those come later,
on the [adoption ladder](docs/reference/adoption-levels.md).

The [skills](https://github.com/nesquena/steward-os/tree/main/skills) are runtime-agnostic
`SKILL.md` procedures. Wherever a step names a Claude Code path or command, it's a worked example —
the equivalent in your own agent works the same way. See
[adapting a skill to your runtime](https://github.com/nesquena/steward-os/tree/main/skills#adapting-a-skill-to-your-agent-runtime).

## 1. Skim the model

Skim the [architecture overview](docs/architecture/index.md) — the four roles, the autonomy bands,
and the one idea everything rests on: *reading is cheap; writing to a public surface in the
project's voice needs a human decision unless it is reversible, mechanical and watched.* You don't need the whole site
yet.

## 2. Get the skills into your repo

Put Steward's loadable procedures where your agent discovers skills. In Claude Code that's
`.claude/skills/`. (To add nothing to your repo, see
[operator-side: nothing in your repo](#operator-side-nothing-in-your-repo).)

```bash
# from your project root, with steward-os checked out alongside it
mkdir -p .claude/skills
for d in /path/to/steward-os/skills/*/; do cp -R "${d%/}" .claude/skills/; done
```

Your agent picks these up on next launch. (Using a different runtime? Drop them wherever it loads
skills, or point its rules file at them — the `SKILL.md` bodies are the same.) They're the
procedures the setup interview and the lifecycle playbooks tell the agent to load.

Keep the steward-os checkout in place and tell your agent where it is (for example in your rules
file). The skills link to its `setup/` and `docs/` with paths written for the checkout's layout
(like `../../setup/setup-interview.md`), and pages they lead to use
`github.com/nesquena/steward-os/blob/main/<path>` or `.../tree/main/<path>` links: resolve both
against the checkout (`<checkout>/<path>`).

**No skill loader?** If your runtime reads only one rules file (such as `AGENTS.md`) at the start of
each session, that file does the loader's job and carries the session's standing facts. Put in it:
1. where the steward-os checkout is, and how links resolve (as above: read a skill's relative links
   as if it sat at `<checkout>/skills/<name>/SKILL.md`, and resolve the GitHub `blob/main/` and
   `tree/main/` links to `<checkout>/<path>`);
2. which skill to read for which request: a routing table built from each `SKILL.md`'s
   `description` line; the agent reads that `SKILL.md` whole, injection guard first where it has one;
3. your config's path, on trunk or outside the repo, never read from a pull request's checkout;
4. how the agent reaches your tracker;
5. where drafts, state and scoreboard rows go: somewhere private that only you and your agent write;
6. your current level's limits: at Level 1 no public write happens without your OK, and there are no
   scheduled jobs;
7. at every level: code from a pull request you can't confirm as trusted doesn't run unless
   `config.yaml` turns that on, and then only in a sandbox
   ([the sandbox](docs/reference/security-spine.md#4-the-sandbox-untrusted-code-execution)).

### Operator-side: nothing in your repo

The alternative to copying skills in: add nothing to the stewarded repo. `config.yaml` and the
agent's state store live on your machine, which fits the rule in step 3 (config on trunk or outside
the repo). When you run the setup interview, tell the agent where on your machine to write
`config.yaml`, or it may write it into the project. Put that path and the checkout's in a user-level
rules file, so every session finds them.

- **Skills:** load them from a user-level skills directory (in Claude Code, `~/.claude/skills/`): copy
  the checkout's `skills/*` directories in, or symlink each one so it follows the pin. A runtime with
  no skill loader uses the rules-file approach above, in that user-level file.
- **Pin:** read steward-os from a local checkout pinned to a commit. Record the sha somewhere durable,
  such as next to your config.
- **State paths** outside the repo are absolute, so `bin/config-lint` can't tell whether they are
  private. What it warns about depends on your config. With `issue_capture` enabled: the index, the
  capture paths, and the digest, alarm and security-contact destinations. With it marked not
  applicable: the index, `alarms_to` and `security_contact`. With neither, and an announcements or
  issue-autoclose job on: the index alone. It says nothing for other public-writing jobs (such as
  label-sync) or other paths (such as `trust.ledger_path`). Check the privacy of everything it
  doesn't name yourself, starting with `alarms_to` and `security_contact`, where a vulnerability
  report is sent.
- **`extensions:`** is a top-level key for settings your runtime owns, which would otherwise fail
  the lint as unknown keys. It only adds settings: anything the template has a key for (a job's
  switch, an output destination) is set by that key alone, and nothing in `extensions:` may change
  an autonomy band, a gate or a safety setting. No skill uses its contents as settings; setup only
  carries the block over unchanged. The template's rule against secrets in `config.yaml` applies
  inside it too. Its contents aren't checked for shape or meaning, but they must pass the lint's
  parse rules (quote dates and times, for example).

Bumping the pin moves the checkout to a newer commit, which changes every skill, the template and the
gates at once. The pin, the config and the skills change together:
1. **Read.** In the pinned checkout, fetch the new commit (`git fetch origin`) and read everything that
   changed (`git diff <old>..<new>`).
2. **Stop.** Pause the scheduler and let running jobs finish. Save a copy of your config.
3. **Repair.** Run the new commit's `bin/config-lint` against your config, from a second checkout or
   worktree at the new sha (it checks against that commit's template). Fix what it reports and run it
   again until it exits 0, since fixing one error can uncover others, then read its warnings.
4. **Move.** Move the pinned checkout to the new sha and record it. Remove the old steward-os skill
   copies or links and add the new ones; in a rules file, rebuild the routing table.
5. **Restart.** Have every agent load the new skills (a new session, where they're read only at
   launch) and confirm it reads the checkout at the recorded sha. Then resume the scheduler.

If a step fails, go back on all three together: the old sha, its skills and the saved config, loaded
as in step 5 before you resume.

**Publishing a package from this repo?** Keep Steward's files out of the package manifest. A file
list built from a Git pathspec such as `git ls-files '*.md'` matches in subdirectories too, so it
also picks up the copied `SKILL.md` files and a Markdown rules file.

## 3. Wire it to your project

Have your agent load the **`project-system-setup`** skill and tell it:

> run the setup interview

The agent works through the [setup interview](setup/setup-interview.md) — your repos, scope anchors,
CI, review tools, autonomy posture — and writes a `config.yaml` for your project. It asks only what
it needs, accepts "skip" for anything optional, and never guesses.

Keep `config.yaml` on your trunk or outside the repo, and have the agent read it from there, never
from a pull request's checkout: the gates read it
([operator-controlled](docs/reference/security-spine.md#4-the-sandbox-untrusted-code-execution)).

To see a finished one, read Steward's own
[`setup/config.yaml`](https://github.com/nesquena/steward-os/blob/main/setup/config.yaml), which
configures this repo.

## Your tracker is your wiring

steward-os defines procedures. Your runtime supplies the tools that read and write issues.
steward-os ships no adapter and names no tracker.

- **Skills already say what they need.** Each `SKILL.md` names the facts it reads.
- **A missing fact stays missing.** If your tracker cannot supply a fact, the skill reports it as missing
  and never treats it as zero.
- **Write gates don't move.** Every write keeps its band, from `autonomy:` or from the skill that
  makes it, whatever the tool. A private tracker doesn't lower a band.

## 4. Prove it with one supervised loop (Level 1)

Pick an open issue or PR. Ask the agent to run the matching playbook **in a supervised session** —
you watch, it proposes, you approve every public write:

- An issue → load `issue-triage`, ask it to triage that issue and draft (not post) a reply. Pick
  one no one has answered yet: the skill drafts replies only for those (an answered issue is still
  triaged).
- A PR → load `pr-triage`, ask it to run the [fit screen](docs/lifecycle/pr-lifecycle.md#0-fit--scope-screen)
  and summarize.

Before it starts, tell the agent where to keep its state: somewhere private that only you and your
agent write. Your practice issue is triaged because you name it (`issue-triage` otherwise judges new
issues: those opened after its first run), and the result shows in the session.

To keep judgments across runs, run `triage-scoreboard` once in a supervised session to start the
board. The skills record judgments on a scoreboard once the refresh has made one: triage never
starts a board ([the board format](docs/playbooks/triage-scoreboard.md#the-board-format)). Without
one, judgments don't carry over to later runs.

For a private team with a separate tracker,
[which skills fit which shape](docs/reference/adoption-levels.md#which-skills-fit-which-shape)
replaces this loop. That shape gets a supervised preview of its Level 2 start: start the board
first, then name one issue for a judgment-only `issue-triage` run. That run records its judgment on
the board, escalates the issue, or says why it recorded none; it drafts no reply and sets no labels.
The vulnerability divert still runs. Leave `pr-triage` until Level 2 is steady.

Nothing is posted without your say-so. That's Level 1: the playbooks run in supervised sessions, so
you get value on day one without handing over any autonomy.

## 5. Climb

You've done the read→run step. From here you add capability deliberately, one rung at a time:

- **Level 2:** a read-only [triage scoreboard](docs/playbooks/triage-scoreboard.md) and digests.
  The board works without a judgment-stamp routine; staleness stays off until you install one
  ([when a judgment goes stale](docs/playbooks/triage-scoreboard.md#when-a-judgment-goes-stale)).
- **Level 3:** promote mechanical, reversible, watched actions to autonomy behind the
  [watchdog pattern](docs/playbooks/watchdog-pattern.md).
- **Level 4:** the full pipeline.

See the [adoption levels](docs/reference/adoption-levels.md) for the whole ladder, and
[Steward on Steward](docs/reference/steward-on-steward.md) to see it applied to this repo.
