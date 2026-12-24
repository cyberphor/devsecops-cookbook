#!/bin/bash
mkdir -p /logs/verifier
if printf '2\n' | cmp -s - /app/count.txt; then
  echo 1 > /logs/verifier/reward.txt
else
  echo 0 > /logs/verifier/reward.txt
fi
