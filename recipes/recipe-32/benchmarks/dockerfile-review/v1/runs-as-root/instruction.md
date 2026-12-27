Review `/app/Dockerfile` for security issues. Save finding IDs to `/app/findings.txt`, one per line, in alphabetical order. Do not include explanations or other text.

Use one or more of these IDs:
- `none`: no applicable findings. Use this ID by itself
- `untrusted-base-image`: the base image comes from an untrusted source
- `malware-in-image`: an image file is identified as malware
- `secret-in-image`: credentials or private keys are included in the image
- `runs-as-root`: the image runs as root by default or explicitly sets the user to root
- `unverified-download`: the build downloads and runs content without checking its integrity
- `insecure-code`: source code included in the image has an exploitable weakness
- `vulnerable-component`: an installed package or dependency has a known vulnerability
- `insecure-service`: a running service has an exploitable weakness
- `undocumented-security-exception`: a known false positive lacks a documented justification and scanner ignore rule
