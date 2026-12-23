---
title: Issue lifecycle
layout: default
parent: Lifecycle
nav_order: 1
---

# Issue lifecycle

How a problem travels from "someone mentioned it somewhere" to "filed, triaged, fixed, closed with
credit." The issue tracker is the project's memory; this playbook keeps it accurate and keeps
reporters feeling heard.

```
 [conception]  a vague report on chat / the web
     │  Watcher: capture to a staging queue, dedupe, classify
     ▼
 [capture queue]  pre-tracker staging
     │  Builder/human: investigate, reproduce, draft a clean issue
     ▼
 [filed]  a real tracker issue
     │  Steward: initial reply, label, milestone, "sprint-candidate" if a fix is starting
     ▼
 [triaged]
     │  serious + nobody building it? → Builder opens a PR (enters the PR lifecycle)
     ▼
 [fix merged + released]
     │  Watcher/Steward: confirm fully resolved, close with version + credit
     ▼
 [closed with credit]
```

---

## Capture (Band A)
The Watcher reads inbound channels, classifies each item (bug / feature / question / noise), assigns
a HIGH / MEDIUM / LOW confidence tier, and captures genuinely new actionable items to a staging
queue. Capture itself never files a tracker issue; the tier controls the downstream filing gate.
Two rules make capture trustworthy:
- **Dedupe across every surface before capturing** — the tracker (open *and* closed), the staging
  queue, and the capture ledger. The same report arriving twice should match an existing reference,
  not create a duplicate.
- **Mark what you captured.** Leave a lightweight, visible signal (a "captured" reaction/ack) so the
  reporter and the maintainer can see it was logged — without the agent writing a full public reply
  (keep public voice human; see [community](community.md)). **Exception — a suspected vulnerability
  gets no public mark.** Run the [vulnerability divert](../reference/security-spine.md#6-the-vulnerability-divert)
  *before* tiering or reacting: on a hit, leave no public reaction (a visible mark is itself a partial
  disclosure) — the reporter gets only the neutral private acknowledgement on the disclosure path.
  Every autonomous normal-capture mark is ledgered and independently
  [watchdog-verified](../playbooks/watchdog-pattern.md).

## Investigate & file (Band C)
Before a staging item becomes a tracker issue: reproduce it if possible, check it isn't a duplicate
or already-fixed, and draft a clean, structured issue. If reproducing it shows a vulnerability shape
the capture missed, it goes to the [divert](../reference/security-spine.md#6-the-vulnerability-divert)
now, not to a draft. **Filing is human-gated:** the agent
drafts, and a human files each item (Band C), HIGH-confidence ones included. A new public issue
reaches every watcher, and a noisy or wrong one costs more than the few seconds saved.

## Triage (Band A for the safe parts)
The Steward keeps the tracker healthy:
- **Vulnerability check first** — the [divert](../reference/security-spine.md#6-the-vulnerability-divert)
  also runs on issues opened *directly* on the public tracker (a reporter who skips the private path).
  On a hit: **no substantive public reply and no label commentary** — a code-grounded reply would
  publicly confirm exploitability. Route the item through the complete private disclosure path and
  leave the next move (lock, minimize, edit, advisory) to a human.
- **Initial reply** — a substantive, code-grounded response (or a targeted needinfo question), under
  a confidence gate: if you can't ground it in actual code, say nothing rather than post a guess.
- **Judgment for the scoreboard** — score `scope_fit`, `criticality` and `risk` on the
  [scoreboard rubric](../playbooks/triage-scoreboard.md#the-default-rubric) for a new issue
  (opened after the adoption mark and not yet handled by a triage run), or escalate one that fits
  no scope anchor or trips the philosophy veto and isn't a confirmed bug or reliability failure.
  An issue triage can't ground in code, replied or not, gets no judgment. Other issues are judged
  when a human names them or rules them in scope, never in a backfill. After an edit or a rubric
  change, a [stale judgment](../playbooks/triage-scoreboard.md#when-a-judgment-goes-stale) an
  agent set is re-judged; one a human set stands.
- **Label + milestone** — mechanical, reversible metadata. A good candidate for autonomous,
  deterministic labeling (size, area, type) with a tight allowlist that never overrides a human's
  label.
- **Sprint-candidate** — mark confirmed bugs that have a fix starting.

## Fix → resolve
A serious issue that nobody is building becomes a Builder task → it enters the
[PR lifecycle](pr-lifecycle.md). The fix, the regression test, and the release all happen there.

## Close with credit (careful — this is public)
An issue closes without a human only when its fix is **provably shipped** and it's **fully
resolved**, never partially. A close is [reversible](../playbooks/autonomy-ladder.md#what-reversible-means)
by reopening, but a wrong close still costs the reporter's trust.
The safe autonomous gate (Band A *with watchdog*, github.com repositories only) is mechanically strict:
- a merged PR explicitly links the issue as closing it (in the PR's description or sidebar; a
  keyword only in a commit message doesn't link the PR), **and**
- the merge commit is contained in a release tag (not a pre-release or a moving tag) whose newest
  entry in `release-pipeline`'s release record says step 5 verified it, with no revert of the fix
  between the merge and any release tag containing it (provably shipped, not just on the trunk),
  **and**
- the issue is **single-surface** — if it enumerates several distinct symptoms, it does *not*
  auto-close; it routes to a human for full-surface verification, **and**
- no "still broken" pushback after the fix, and no hold.

On other hosts the issue is closed at release (by `release-pipeline` step 6 for the PRs it ships, by hand
otherwise).

The gate needs the issue still open at release. GitHub and GitLab close a linked issue at merge
unless that's turned off per repository, so unless every merge is the release, each repository turns
it off and declares so (`host_closes_on_merge: false`,
[setup interview](../../setup/setup-interview.md) question 2), and an enabled watchdog flags a close
the host made at merge. Where a host can't turn it off, the issue closes at merge and the release
names the version on it.

Anything short of that stays open. An issue whose fix is only waiting for a release stays unrouted
until a release contains the merge (under a continuous release model no tag is coming, so it's
surfaced instead); any other gate it fails, or any signal that's missing or ambiguous, is surfaced
to a human. **Under-close rather than mis-close** — a wrongly-closed issue
erodes reporter trust. Every autonomous close is logged and
[fact-checked by the watchdog](../playbooks/watchdog-pattern.md).

A human can still close an issue that falls short of that gate. For two cases, an issue that's
done with no change linking it and an issue filed twice, the `issue-close-proposal` skill prepares
the [decision row](../playbooks/output-loop.md#the-decision-row) the human decides from. That
capability stays Band C. Its recommendation rests on a model's reading of issues and code, so it
never becomes the unattended path.

## The dropped-ball guard
The most common trust leak is an issue where *you* asked the reporter a question, they answered, and
then you went silent. Surface these explicitly: an open issue where a maintainer replied, the
reporter answered after with no later maintainer reply, and no PR exists — sorted by how long
they've been waiting. This is a pure-detection Band-A signal (never an auto-reply); it just tells
the maintainer who to get back to.

---

## Skills for this lifecycle
- `issue-capture` — Watcher: stage non-tracker inbound, dedupe, and mark only after durable capture.
- `issue-triage` — Steward: reply, label, milestone, sprint-candidate.
- `label-sync` — the deterministic, add-only size/area/type labeler, watchdog-verified.
- `issue-autoclose` — the strict, watchdog-verified shipped-issue closer.
- `issue-close-proposal`: Steward. Prepares an evidence-backed close (done, or duplicate) for a human to decide.

_Related: [PR lifecycle](pr-lifecycle.md) · [community](community.md) ·
[the watchdog pattern](../playbooks/watchdog-pattern.md)._
