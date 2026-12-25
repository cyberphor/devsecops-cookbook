---
name: review-dockerfile
description: Review a Dockerfile for security and maintainability and write a structured JSON findings report.
---

1. Read the requested rules and output schema. Use `nl -ba` to preserve physical line numbers, including blank lines.
2. Split the file into stages at each `FROM`. Track each stage's final user and distinguish build-time permissions from runtime privileges.
3. Check sources, file permissions and downloaded content. Review image references, package installation layers, file transfers and process startup separately.
4. Match each finding to a requested rule. Verify the category and the line that triggers the rule. Exclude unrelated advice.
5. Parse the saved JSON and check its keys, types and uniqueness against the requested schema. Leave the Dockerfile unchanged.
