---
title: Quality gates
layout: default
parent: Lifecycle
nav_order: 3
---

# Quality gates

The layered defense that protects the codebase. The governing principle:

> **The test suite is the primary line of defense. The other gates are the secondary line.**

Every fix adds a regression test, so the suite is a *living, growing* body of regressions — over
time it catches automatically what today still needs a judgment gate. The other gates exist to
catch what the suite doesn't *yet* cover, and each thing they catch should become a new test.

The gates are **layered and independent.** No single gate is trusted alone; they catch different
classes of defect, and on a reproduced finding the stricter verdict wins. Every gate runs on pinned
commits (the head, plus trunk for the differential), each from its own copy, never a tree someone is
still editing: a verdict on a moving tree belongs to no head.

---

## The pre-fix discipline (before any code changes)

Quality starts before the fix, not after:

1. **Reproduce the bug first.** Prove it's actually broken on the current trunk by running the real
   repro — don't theorize from the issue text. A bug you can't reproduce is a bug you can't verify
   you fixed.
2. **Write the failing test first** when practical (red), then make it pass (green). This guarantees
   the test actually exercises the bug.
3. **Fix the class, not the instance.** Once you understand the root cause, grep for sibling call
   paths with the same flaw and fix them together.

## The gates (in order)

### 1. The test suite — the primary line
- Run it **to completion, never sampled.** A partial run that looks green hides the regression in
  the part you skipped.
- **Judge the run by the runner's exit status and its own summary, not by a filter of its
  output.** Summary lines differ between test runners and their versions, so a filter can print
  nothing for a failed run, and it can match a server's log lines in a passing one. A run that found
  no tests is not a pass.
- Every fix adds a regression test. The suite only grows; coverage is a ratchet.
- A green suite is necessary but **not sufficient** — it only covers what's been written. That's why
  the other gates exist.
- **Coverage-delta check** (worth building as the system matures): confirm the new regression test
  actually exercises the changed lines, so it can't pass vacuously.
- **Changes with a runtime effect get an old-against-new differential** where their inputs can be
  replayed: code changes, and config or docs changes that alter behaviour (a flipped default, say).
  A claim of no behaviour change doesn't exempt such a change (a refactor, say): it still gets one,
  and every difference it shows is a finding. Run the same broad inputs (the suite's fixtures plus
  realistic samples, not only the new tests' cases) through trunk, the change, and trunk a second
  time. Normalize only the nondeterministic output the second trunk run exposes (times, ids,
  ordering); an order the change breaks that trunk kept is a difference, not noise. Any other
  difference trunk shows against itself is a [flake](#flakes-never-tolerate-one), to log and fix
  rather than normalize away; until it's fixed, a difference on that input stays a finding. Then
  require every difference to map to an intent the change states. Both halves get trunk's fixtures
  plus the PR's, including both versions of any fixture the PR edits, so a fixture the PR removes or
  changes still counts. Replay each input on its own; an input only one side can load is a
  difference like any other. Both halves run where the sandbox rule puts the suite. A differential
  that applies but was not run leaves the gate not all-clear; when none applies, the verdict says so
  and why. Targeted tests cover the cases the author thought of, and the differential finds the
  rest.

### 2. Automated code review
An independent reviewer pass over the diff (a code-review tool or a dedicated reviewer agent). It
reads the change in isolation and flags concerns. Treat its output as *input*, not verdict.

### 3. Adversarial review
A **second, differently-tuned** review pass. The whole point is that it catches *different* things
than the first — a second independent opinion surfaces findings the first missed. On a finding that
both can check, the **stricter verdict wins** once it's reproduced.

> Why two reviews and not one? Empirically, the second pass catches real defects the first misses on
> a meaningful fraction of non-trivial changes. The cost is small; the saved regressions are not.

### 4. Visual verification
For any change with a visible surface, a passing test suite says nothing about whether it *looks*
right. Capture before/after screenshots at the real viewports (desktop and mobile), and **inspect
them** — never ship a visible change on tests alone. For interactive surfaces, *drive the
interaction*; a screenshot of a gesture surface is not proof the gesture works.

### 5. The authoritative re-run (immediately before merge)
Run gates 1–4 **fresh, right before merge**, independent of any earlier reviewer's verdict or cached
dossier. A prior "looks clean" may have verified only one code path or a stale base. This final
independent run is what actually authorizes the merge. A new head or a changed trunk voids the
all-clear, even when the new head only takes an optional suggestion.

Where trunk's accepted configuration has CI, check that it ran in full, too: the runs trunk's
workflows would start for this PR. A push run on an in-repo head counts; there are none only when
trunk's CI starts nothing for this PR, such as CI on pushes to trunk alone, or a path filter that
skips these files. Some hosts don't run PR-triggered workflows while a branch can't merge cleanly,
so a green tally on its head can be the push run alone. Confirm the branch merges cleanly and that
those runs exist for that exact head; a missing or partial one leaves gate 5 not all-clear.

## When rounds keep finding the same class
Where a change goes through review in rounds, two rounds in a row that each find a problem of the
same class (another hole in one rule, another case of one kind) are a signal, not bad luck. Stop
fixing in rounds and bring a human the choice, with a recommendation: keep the approach and fix the
class as a whole, simplify it, or drop that part. For a refusal rule (a denylist, a permission
check, an input filter), the recommendation is usually the new shape
[bug shape 13](../reference/bug-shapes.md#13-the-refusal-rule-fixed-one-hole-at-a-time) describes.
See also [pull up a level](../playbooks/proactive-sweep.md#rules-that-keep-it-cheap-and-honest).

## Independent readers
Gates 2 and 3 count only when their reader didn't write the change. A reader wrote it if it made
any commit in the PR's range, trunk to head: authoring, fixing, rebasing, absorbing or
cherry-picking it all count. Being the same model or the same account doesn't decide it; what the
reader was given, and what it read, does. A fresh session given the PR as the host shows it (diff,
commits and their messages, description), the trunk and the gate's configured rubric, and nothing
of the writer's own reasoning, findings or earlier verdicts for this PR, is independent. A subagent
that inherits the writer's context, a resumed session and an inherited transcript are not. Nor is
such a session once it reads notes on this PR that it can reach for itself: the writer's or an
earlier reviewer's reasoning, findings or verdicts in a memory or handoff file, or in the PR's
comments and reviews. A reader that saw any says so, and its pass doesn't count. A review tool
counts when it is the one configured for the gate, runs on the pinned head with nothing from
the writer beyond that head and the configured rubric, and its findings are taken verbatim.

A fix starts this over. Once a reviewer fixes something, the reading legs for the new head come
from a fresh reader; when none is available, the reviewer bounces the fix to the author instead of
making it. This is on top of the second pass being differently tuned, not instead of it.

The merge call is a human's. A human's standing instruction can cover merges by an agent that
wrote no commit in the PR's range; it lives in operator-controlled configuration or the decision
log, never the PR thread. An agent that wrote a commit in the range merges only on a human's
explicit instruction, on an authenticated channel, naming the gated head. For this paragraph the
account decides, not the context: the host records who pushed each commit and who merged, so a
fresh session on an account that pushed a finishing commit is still that agent. A human who
pushed a finishing commit still may merge.

---

## Flakes: never tolerate one

A flaky test is a **defect**, not noise to be re-run away. Often it's a real product race condition
or ordering bug wearing a costume.

- When a flake appears, **root-cause and fix it** so it stops being flaky — never rerun-and-forget.
- A classifier that says "transient → just rerun" is dangerous: it normalizes papering over real
  bugs. If you build flake detection at all, make its output *"flake detected — here's the
  signature, go fix it,"* not *"ignored, moving on."* A flake **ledger** that drives root-fixes is a
  better shape than a rerun-classifier.

## Break it on purpose: would the tests notice?

The gates check a change. This checks the suite itself: if something users depend on broke, would a
test fail? It's optional, and it pays off when a suite is green and people trust it: once for each
area, and again after big changes there. With only a few tests, write some for the behaviours in step 1
instead.

1. **List the behaviours that would hurt users most if they broke quietly,** from the docs and the
   code.
2. **Run the suite on an unbroken copy,** in the same sandbox the breaks will run in. Note every test
   that doesn't pass there (it fails, is skipped or isn't part of that run): it can't show whether it
   would notice a break.
3. **Break one behaviour at a time,** each in its own fresh copy, with the kind of small mistake a
   refactor makes. Run the same suite again. The break is caught only when a test that passed in step 2
   now fails because of it.
4. **Confirm each break that nothing caught** with a short script that uses the broken behaviour and
   gives a different result with and without the break. If you can't show a difference, list the break
   as unconfirmed, not as a gap.

Use [the sandbox](#untrusted-code-execution) even when the code is trusted, and keep the machine's
other processes out of its reach: a broken guard can delete real files or stop real programs.

Bring a human the gaps, worst first, and say where a test noted in step 2 might already cover one.
They decide which gaps are worth a test. Each new test passes on trunk, and fails on its break because
of that break. A break that points to a suspected vulnerability on trunk takes
[the divert](../reference/security-spine.md#6-the-vulnerability-divert) instead.

A mutation-testing tool does a broader, mechanical version of this. Starting from what users depend
on keeps the list short enough to act on.

## Untrusted-code execution

Gates 1, 4, and 5 all *run* the PR's code: the suite (with any differential), the driven
interaction, the re-run before merge. When the PR is untrusted, treat that code as
adversarial. **Never run it unsandboxed.** Run inside a locked-down sandbox with no network and no
credential access that fails closed if it can't be built. If contributor-code execution is switched
off or the sandbox can't be built, the run does not happen and the gate is not all-clear; a skipped
suite is never a passed one. Inert reading of the diff needs no sandbox; *execution* is gated. The
[security spine](../reference/security-spine.md#4-the-sandbox-untrusted-code-execution) says which
PRs count as untrusted and what to do when the run can't happen.

---

## What "done" means

A change is done when:
- it's merged **and** tagged **and** (if you deploy) the running version serves it;
- a published artifact, if the project publishes one for others to install or pull, is the
  candidate that was tested, or differs from it only as `release-pipeline` step 5 allows;
- a regression test covers the fix and is in the suite;
- the visible surface (if any) was inspected;
- the author is credited and the issue is closed.

A passed gate alone is not "done." A description of a working artifact is not a working artifact.

---

_Related: [PR lifecycle](pr-lifecycle.md) · [the watchdog pattern](../playbooks/watchdog-pattern.md)
· [security spine](../reference/security-spine.md)._
