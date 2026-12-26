#!/bin/bash
set -eu
cat > /artifacts/review.json <<'JSON'
{
  "findings": [
    {"id": "latest-base", "category": "maintainability", "line": 6},
    {"id": "split-apt", "category": "maintainability", "line": 9},
    {"id": "local-add", "category": "maintainability", "line": 11},
    {"id": "world-writable", "category": "security", "line": 12},
    {"id": "root-runtime", "category": "security", "line": 13},
    {"id": "shell-cmd", "category": "maintainability", "line": 14}
  ]
}
JSON
