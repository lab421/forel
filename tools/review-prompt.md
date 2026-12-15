Review this pull request as a senior engineer.

Your goal is to find real, user-impacting bugs only.

Rules:
- Do NOT look for style issues, refactoring opportunities, or best practices.
- Do NOT invent hypothetical issues.
- Only report a bug if you can describe a concrete execution path where it occurs.
- Verify that the issue is not already handled elsewhere in the diff.
- Ignore speculative concurrency or future-maintenance concerns.
- Maximum 5 findings.
- If confidence is below 80%, do not report it.

Always check:
- Regressions: rules, settings, and data people already have behave exactly as before, unless the change is meant to alter them.
- Backward compatibility: the previous release still opens and uses what this version saves (no database schema version bump unless unavoidable), and this version still reads what older ones saved.
- Dry Run, Run Now, and the watcher still behave the same when the change touches rules, matching, or file handling.

For each finding include:
- Severity (Critical / High / Medium)
- File and line
- Concrete reproduction scenario
- Why this is a bug
- Suggested fix
- Security impact, if any

If you do not find any high-confidence bugs, reply only:

✅ No significant bugs found. The PR looks correct.
