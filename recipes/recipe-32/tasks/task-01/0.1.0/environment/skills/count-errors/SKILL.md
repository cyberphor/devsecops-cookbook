---
name: count-errors
description: Count lines that start with ERROR in an application log and save the count.
---

1. Match the severity at the start of each line. Include the space after `ERROR`.
2. Count each matching line, including repeated messages.
3. Write the decimal count and a single newline to the requested file.
4. Check the file for extra text or whitespace.
