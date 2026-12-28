---
name: project-system-setup
description: Run the setup interview to wire Steward to a specific project. Use when first installing the system, or when the project's repos/platforms/CI change. Produces config.yaml.
---

# project-system-setup

**When to load:** first install of the system into a project, or when something structural changes
(new repo, new chat platform, new CI, new review tool).

**What it does:** works through the [setup interview](../../setup/setup-interview.md) conversationally
and produces the project's `config.yaml` from the
[template](../../setup/config.template.yaml).

## Steps

1. **Read** `setup/setup-interview.md` and `setup/config.template.yaml`. The interview is the
   question script; the template is the output shape.
2. **Interview the human, section by section.** Ask only what's needed; explain *why* each section
   matters (cite the playbook it feeds). Accept "skip / not yet" for any optional section.
   - Required: project shape (Section 0), identity & repos, scope anchors, CI/tests, autonomy
     posture, secrets & safety (questions 19 and 20 always; 18 if any autonomous public write), and
     the alarms route (question 22).
   - Optional: chat/community, mentions, the rest of scheduled jobs, labels & contributor trust
     (Section 8), and a recurring consolidation pass (Section 9).
3. **Confirm each answer** before writing it. Never guess — an unanswered question becomes a
   documented TODO in the output, not an assumption.
4. **Write `config.yaml`** from the template with the collected answers. If the project already
   has a config, first have the human confirm its path: on trunk or outside the repo, never a file
   you only came across in a pull request's checkout or another working tree. Save a copy of that
   file outside the repo, where only you and the human can read it, before you write. Work from the
   existing config, not a fresh copy of the template, so comments and hand edits stay. Show the
   human everything that would differ from the saved copy, including any value a skipped question
   would blank or turn off, and write only what they agree to. Keep the top-level `extensions:`
   block exactly as it is. Validate that the new file parses, then run `bin/config-lint` on it from
   the steward-os checkout (the quickstart copies only `skills/`, so name the checkout path). A lint
   error inside the `extensions:` block is the human's to fix, not an edit. An error there can stop
   the lint before it checks the rest of the file, so show the human the whole lint output and
   re-run once they fix the block. The lint needs Ruby. A lint that can't run becomes a TODO, never
   a pass.
5. **Emit a TODO list** of skipped sections and a **recommended starting job set** based on the
   autonomy posture (conservative default: scoreboard + digests at Level 2; nothing public-writing
   until a watchdog exists). If Section 0 left `scoreboard-refresh` disabled for want of a location,
   keep it disabled and carry the TODO. If Section 9 opted into a consolidation pass, include its
   cadence and pause rules in the recommended starting job set with a TODO to schedule it (since no
   `config.yaml` key holds it — don't add it to `scheduled_jobs`, as no skill ships for it); if the
   human declined it, leave no TODO.
6. **Point the human to** [adoption levels](../../docs/reference/adoption-levels.md) so they pick a
   starting level and know how to climb.

## Pitfalls
- **Don't put secrets in config.** Record the *path* to the locked credentials file, never a token.
  If the human pastes a token, refuse it and explain the
  [secret-isolating helper](../../docs/reference/security-spine.md#2-secret-isolating-helper-scripts)
  pattern.
- **Don't over-automate at setup.** Default new actions to Band B/C; autonomy is *earned* via the
  [autonomy ladder](../../docs/playbooks/autonomy-ladder.md), not granted at install.
- **Scope anchors are the highest-value answer** — if the human is vague here, push for specifics,
  because the whole fit screen depends on them.

## Verification
- `config.yaml` exists and parses.
- `bin/config-lint` exits 0 on it, or its failure to run is a TODO. A lint that ran and stopped
  (`could not read`, or `semantic invariants NOT evaluated`) did not run the remaining checks: that
  is not a pass, wherever the error sits, including inside a kept `extensions:` block.
- An `extensions:` block that was there before is still there and unchanged, apart from fixes the
  human made: compare it with the saved copy, and report only whether it matches, never its
  values.
- Where there was a config before, the human agreed to every other difference from the saved copy.
- Every block the human confirmed as not applicable is listed under `not_applicable` and is deleted
  or `{}`.
- Every required section is filled or explicitly marked TODO.
- The human knows their starting adoption level and the next rung.
- If you saved a copy of an earlier config, delete it only once every check above holds for the file
  as last written: after another write, compare the `extensions:` block again.
