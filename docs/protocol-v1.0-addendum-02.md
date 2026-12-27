# Protocol v1.0 · Addendum 02

**27 December 2026 UTC · Stage 1 · Critic input integrity and recovery**

We adopted this amendment after seven of the 360 scheduled trials had
received a grade and before collecting any further observations. The
[original protocol](protocol-v1.0.md) remains at the annotated tag
`protocol-v1.0`, commit `8b346583a72908424d72647cbbf4e5fe1ee9a797`.
The [registration](protocol-v1.0-addendum-02.json) identifies the two
executions, the unchanged schedule and the private evidence inventory.
The amended runner is recorded at
`7ed422ebdf4690dc610de224e17a80de39632e09`.

## What was known at the decision

The first seven trials had valid grades. The eighth was ungraded and the
remaining 352 had no attempts. We inspected the counts, session metadata,
the affected input and character differences. We checked the earlier
grades for integrity and did not use their values, a comparison of modes,
the merits of the patch or the reviewer's opinion to decide on recovery.

At 05:03:45 UTC the runner stopped on repetition 1 of
`ft-i18n-support` in mode 6. The solver completed and the critic returned
five responses. The recorded inputs differed from the expected five
parts by exactly eight omitted occurrences of U+F8FF. The first two parts
matched. Parts three through five lacked six, one and one occurrences
respectively. We cannot tell whether the loss occurred before inference
or only in the CLI log. The runner rejected the review before revision
or grading. No verifier result exists for this attempt.

U+F8FF was the only Unicode Private Use character found in the pinned
Fizzy text files, the 20 tickets and reference patches, and the eight
main submissions examined. The reference patch for this ticket also
contains it. Future submissions can include other private-use characters.

## Transmission rule for subsequent critic requests

When a request contains Unicode General Category `Co`, the runner represents
each such code point in ASCII before splitting the request. This covers
U+E000–U+F8FF, U+F0000–U+FFFFD and U+100000–U+10FFFD. The default notation
for U+F8FF is `[[U+F8FF]]`. If the prefix already occurs in the request,
the runner chooses the first unused numbered prefix, starting with
`[[1:U+`. A one-line legend explains the notation to the critic.
Requests without these characters keep the original text.

Each payload contains at most 128,000 UTF-8 bytes. Neither a character nor
an escape can straddle a boundary. The runner checks the number, order
and complete contents of the recorded user messages, including whitespace.
It recognizes the CLI's request envelope and excludes the CLI context
outside it. Missing, altered or extra payloads invalidate the review.
The runner never normalizes away a discrepancy. The archived patch, solver
workspace and verifier input retain their original bytes. A textual
representation can affect interpretation and token use. We retain actual
usage and make no claim of identical model behavior.

## One exception to the critic failure rule

We authorize one fresh attempt for the recorded transmission failure in
`r1__ft-i18n-support__mode6-critic`. The exception requires the exact
registered schedule, both execution identities, the private inventory
and its files, and the ungraded first attempt with this diagnostic.

1. Preserve the first seven grades, all eight original attempts, their
   patches, usage, sessions and receipts. Leave attempt 001 ungraded.
2. After the usual quota and identity checks, reserve attempt 002 with
   action `critic_transport` and a link to the first trial. Start the
   solver in a clean environment with a new 90-minute budget, the same
   75-minute handoff cap, a fresh critic and at most one revision. Reuse
   no answer, critique or session from the failed attempt.
3. Count this retry toward the existing limit of three retries for this
   cell. A second incomplete review stops collection. The original quota,
   verifier recovery and timeout rules continue to apply. The first valid
   grade is final, including a partial score or zero.
4. Proceed in the original order. Report the transmission failure and its
   duration and token use separately. Keep one primary observation per
   scheduled cell. Report any missing grade under the original rule.

The exception applies only to the archived incident. Independent
replications use the corrected transport from the outset. No other
critic failure receives an automatic retry under this amendment.

## Provenance and checks

The schedule and controls retain seed 295. The first eight attempts keep
the original execution identifier. New attempts record the amended one.
In the primary CSV, `series` identifies the frozen schedule. The
`execution_series` column in both exports identifies the harness that
produced each recorded attempt or selected result. The runner rejects an
unexpected transition. The storage sensitivity analysis checks the same
transition. Its eligibility and scoring rules are unchanged.

We keep the model `gemini-helium-high`, CLI 1.6.1, tasks, environments,
tools, scoring, comparisons, control selection and denominators fixed.
We tested all 137,468 private-use code points, replayed the archived input
through a simulated CLI, and exercised the stop and recovery on disposable
copies. A simulation cannot validate the live service. The original
transcript remains invalid under the amended check.

The annotated tag `protocol-v1.0-addendum-02` records the digest of the
[amended checksum list](protocol-v1.0-addendum-02.sha256). The original tag
retains its own list. The private inventory and all raw observations stay
outside Git.
