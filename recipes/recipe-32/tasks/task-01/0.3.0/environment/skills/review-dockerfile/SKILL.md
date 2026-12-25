---
name: review-dockerfile
description: Review a Dockerfile for security and maintainability and write a structured JSON findings report.
---

## Review the Dockerfile

1. Read the Dockerfile as text. Number physical lines from 1, including blank lines. Mark stage boundaries and group continuation lines into instructions.
2. Make a private checklist with one row per requested rule. Copy each rule's ID and category exactly.
3. For each rule, examine every applicable instruction. Record all matching line numbers or mark the rule as checked with no matches. Respect the rule's scope, including which stage or instruction it applies to.
4. Recheck every proposed finding against the numbered source. Confirm that the cited line triggers the rule and that no exception applies.

For example, consider a rule that flags relative working directories.

```dockerfile
FROM debian:stable-slim

WORKDIR build
WORKDIR /opt/app
```

Only line 3 uses a relative path. The blank line counts toward the line number.

## Cross-Check by Instruction

1. Set the rule checklist aside. Read the numbered Dockerfile again from top to bottom, one instruction at a time.
2. For each instruction, identify every rule that applies and record any matches in a separate list. Check the surrounding stage and earlier instructions where a rule depends on context.
3. Compare the two lists by rule ID and line number. For each disagreement, reread the rule and the source before accepting or rejecting the finding. Update the checklist with the verified matches.

## Review the Report

1. Write only matching findings to the requested JSON file. Keep the checklist out of the report.
2. Parse the saved file. Check the exact keys, value types and uniqueness of each finding.
3. Compare the report with the checklist in both directions. Every recorded match must appear once, and every reported finding must have supporting evidence in the Dockerfile.
