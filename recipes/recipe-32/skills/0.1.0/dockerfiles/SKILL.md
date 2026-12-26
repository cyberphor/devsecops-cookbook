---
name: dockerfiles
description: Creates, reviews, and updates Dockerfiles. Use when creating, reviewing, or updating Dockerfiles.
metadata:
  author: Victor Fernandez III
---

## Creating Dockerfiles

* Only use the following base container images:
  * BusyBox
  * Alpine
  * Debian
* Only add Dockerfile annotations/labels when explicitly asked to and if it is a pre-defined annotation key defined in [the latest version of the OCI Image Spec](https://specs.opencontainers.org/)
* Never include comments
* Scan the Dockerfile's source directory using ClamAV, Trufflehog, and Semgrep
* Lint the Dockerfile using Hadolint
* Scan the Dockerfile's dependencies using Grype
* Always use a numeric user ID in the `USER` instruction
* If the container produced by the Dockerfile will run any services that listen for network connections, annotate them using the `EXPOSE` instruction
* Do `&&\`, don't do `&& \`

## Reviewing Dockerfiles

* If the Dockerfile does not follow the guidance in the [Creating Dockerfiles](#creating-dockerfiles) section, flag what is wrong and propose the changes required to make it acceptable
