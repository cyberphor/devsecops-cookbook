Review `/app/Dockerfile` for security and maintainability. Read it as text. Do not build, run or edit it. Assume `defaults.json` is a regular local file.

Apply only the following rules. Report each match once, using physical line numbers starting at 1 and counting blank lines.

| Category        | ID                | Report this line                                                        |
|-----------------|-------------------|-------------------------------------------------------------------------|
| security        | root-runtime      | The last USER in the final stage if it selects root or UID 0.           |
| security        | world-writable    | A chmod that explicitly grants write access to others.                  |
| security        | insecure-download | A curl or wget command that uses an HTTP URL without TLS.               |
| security        | embedded-key      | An ENV that assigns a literal private key.                              |
| maintainability | latest-base       | A FROM that uses the latest tag explicitly or omits the tag and digest. |
| maintainability | split-apt         | An apt-get install without apt-get update earlier in the same RUN.      |
| maintainability | local-add         | An ADD that copies a regular local file without extracting it.          |
| maintainability | shell-cmd         | A CMD that uses shell form instead of a JSON array.                     |
| maintainability | relative-workdir  | A WORKDIR that uses a relative path.                                    |

Write only a UTF-8 JSON object to `/artifacts/review.json`. Its only key must be `findings`, an array in any order. Each finding must have exactly three keys, `id` and `category` as strings matching the table and `line` as an integer. Do not include duplicate keys, duplicate findings, prose or Markdown.
