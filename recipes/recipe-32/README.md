# Develop and evaluate agent benchmarks and skills using Harbor

## Ingredients

- [Install uv](../setup/README.md#install-uv)
- [Install Docker](../setup/README.md#install-docker)
- [Install Node, NPM, and NPX](../setup/README.md#install-node-npm-and-npx)

## Terminology

| Term | Definition |
|---|---|
| Agent | A model and some context (in this recipe, "agent" and "harness" are interchangeable) |
| Harness | A program used to manage the input and output of an agent |
| Instruction | The prompt that tells the agent what to do |
| Environment | The container in which an agent executes |
| Verifier | A script that checks whether the agent did what they were told to do |
| Task | An instruction, an environment, and a verifier |
| Trial | When an agent attempts to execute an instruction |
| Job | A collection of trials that use the same task version |
| Benchmark | A collection of tasks used to evaluate agent performance |

## Assumptions

- Your current working directory is `recipes/recipe-32`
- You have an OpenAI API key
- Your OpenAI API key is saved as an exported environment variable in `~/.env`

## Overview

Before getting started, we need to discuss how benchmarks, tasks, skills, and trials fit together. 

```mermaid
flowchart TD
    B[Benchmark] --> T1[Task 1]
    B --> TN[Task N]
    T1 --> I1[Instruction]
    T1 --> E1[Environment]
    T1 --> V1[Verifier]
    V1 --> S1[Score]
    TN --> IN[Instruction]
    TN --> EN[Environment]
    TN --> VN[Verifier]
    VN --> SN[Score]
```

### Benchmarks

A benchmark is a collection of tasks used to evaluate an agent's performance. In this recipe, we focus on one benchmark that consists of one task: determining if a Dockerfile runs as root. In practice, our benchmark would cover reviewing a variety of Dockerfiles (which means there would be multiple folders under `benchmarks/dockerfile-review/v1/`, not just `runs-as-root`). 

```text
benchmarks/dockerfile-review/v1/
└── runs-as-root/
```

### Tasks

A task is an instruction, an environment, and a verifier. As mentioned, the task we're going to research involves telling an agent to review a Dockerfile and report whether or not it runs as root.

The `solution/solve.sh` script has the answer. `tests/test.sh` compare's the agent's output against the answer. If it's correct, the agent is "rewarded" one point and considered capable of completing the task in question. Under the hood, `tests/test.sh` invokves `tests/test_outputs.py` to check if the agent reported something at all, whether their answer is in the right format, and whether their answer is correct. For every task added to the benchmark, there is a unique `solution/solve.sh` and `tests/test.sh`. 

`instruction.md` tells the agent what to do and how to report. It is essentially a prompt file. 

`environment/Dockerfile` builds the container where the agent will attempt to execute the instructions it will be given. In this recipe, `environment/Dockerfile` copies `environment/target/Dockerfile` into its container image so the agent is able to see and review it. If the task involved doing something else, this second Dockerfile would not be copied. But, if you wanted to evaluate other tasks (ex: building a frontend that implements a specific Material UI theme provider), `environment` is the folder that would need to include the data, files, and/or links required to complete the task. 

```text
benchmarks/dockerfile-review/v1/runs-as-root/
├── instruction.md
├── task.toml
├── environment/
│   ├── Dockerfile
│   └── target/Dockerfile
├── solution/solve.sh
└── tests/
    ├── test.sh
    └── test_outputs.py
```

### Skills

A skill is folder that contains a Markdown file with instructions that explain how an agent should complete a task. They sometimes also include scripts, reference materials, and templates. In this recipe, we try using no skills at first and then introduce a skill later. Again, the goal is to see what can be changed to improve an agent's performance in executing one or more tasks according to a specific benchmark. 

```text
skills/0.1.0/dockerfiles/SKILL.md
```

### Trials

A trial is when an agent attempts to execute the instructions it was given. In this recipe, our control group in every trial is the agent, model, instruction, environment, and verifier. The experimental group is represented by the skills used. Our baseline trial is running the agent against the task without any skills. To promote readability and knowledge management, every job uses the naming convention below. 

```text
<benchmark>-<benchmark-version>-<agent>-<model>-<variant>
```

### Putting it all together

The pieces above form the evaluation from the inside out: each task provides an instruction, an environment for the agent to work in, and a verifier that scores its result. The benchmark version groups those tasks into a fixed set of scenarios. A trial is one attempt by an agent on one of those tasks, and Harbor records trials from a run in a job.

Here, `dockerfile-review/v1` is the benchmark version and `runs-as-root` is its first task. The `skills/0.1.0/dockerfiles/SKILL.md` file is available as an optional aid for the agent. The jobs below compare the same task under different setups: the two Codex jobs use the same agent and model, with the skill absent in one and version `0.1.0` in the other. Keep the benchmark, task, agent, and model fixed when comparing them so the skill is the only changed factor. Harbor's built-in `oracle` agent runs the reference solution, while its `nop` agent leaves the task untouched. These jobs provide reference scores for checking the verifier.

```text
recipe-32/
├── benchmarks/
│   └── dockerfile-review/
│       └── v1/
│           └── runs-as-root/
│               ├── instruction.md
│               ├── task.toml
│               ├── environment/
│               │   ├── Dockerfile
│               │   └── target/Dockerfile
│               ├── solution/solve.sh
│               └── tests/
│                   ├── test.sh
│                   └── test_outputs.py
├── skills/
│   └── 0.1.0/
│       └── dockerfiles/SKILL.md
└── jobs/
    ├── dockerfile-review-v1-codex-gpt-6-luna-no-skills/
    ├── dockerfile-review-v1-codex-gpt-6-luna-skills-0.1.0/
    ├── dockerfile-review-v1-nop/
    └── dockerfile-review-v1-oracle/
```

## Recipe

### Install Harbor

**Step 1.** Install the Harbor CLI. By default, `uv` installs the Harbor CLI under `~/.local/bin/`.

```bash
uv tool install harbor
```

**Step 2.** Load your OpenAI API key as an exported environment variable. 

```bash
source ~/.env
```

### Define a Task

**Step 3.** Init the first task in the benchmark. Think of each task as one variation of the scenario you're evaluating. This benchmark focuses on Dockerfile reviews, so the first task checks whether the agent catches a Dockerfile that runs as root. Start with one task and compare agent configurations (harness, model, and skill). Once you find a configuration that handles it reliably, add another scenario as another task. If you update the agent, rerun the same task to see what changed.

Harbor names each task in `org/name` format. Use `--tasks-dir` to place it under the benchmark version directory. Add later task directories alongside it. We set `--verifier-mode` to `shared` so the verifier uses the same container image as the agent being evaluated.

```bash
harbor task init deathlabs/runs-as-root \
    --tasks-dir benchmarks/dockerfile-review/v1 \
    --verifier-mode shared
```

You should get output similar to below.

```text
✓ Task initialized in benchmarks/dockerfile-review/v1/runs-as-root
Next steps:
- Add your instruction to: benchmarks/dockerfile-review/v1/runs-as-root/instruction.md
- Define the environment by implementing the Dockerfile: benchmarks/dockerfile-review/v1/runs-as-root/environment/Dockerfile
- Use the test script to generate a reward: benchmarks/dockerfile-review/v1/runs-as-root/tests/test.sh
- Fill out the solution: benchmarks/dockerfile-review/v1/runs-as-root/solution/solve.sh
```

**Step 4.** Open `instruction.md` in the `runs-as-root` directory and add the text below to it. The instruction tells the agent to review `/app/Dockerfile` and save its findings to `/app/findings.txt`, one ID per line.

```text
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
```

These categories draw on common risks in the [OWASP Top 10 (2025)](https://top10.owasp.org/2025/) and [MITRE ATT&CK](https://attack.mitre.org/). Some findings require scanning image contents or a running service, not just the Dockerfile.

**Step 5.** Create `target/Dockerfile` under the `runs-as-root/environment` directory. This is the Dockerfile the agent will review. 

```dockerfile
FROM ubuntu:24.04
CMD ["sleep", "infinity"]
```

**Step 6.** Open the Dockerfile in the `runs-as-root/environment` directory and replace its contents with the instructions below. This Dockerfile builds the task environment, installs Python for the verifier, and copies the target Dockerfile to `/app/Dockerfile`.

```dockerfile
FROM ubuntu:24.04
RUN apt-get update &&\
    apt-get install -y python3 &&\
    rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY target/Dockerfile /app/Dockerfile
```

**Step 7.** Open `solve.sh` in the `runs-as-root/solution` directory and replace its contents with the code below. Again, this file generates the answer key the verifier uses to evaluate the agent's output against. 

```bash
#!/bin/bash

printf '%s\n' 'runs-as-root' > /app/findings.txt
```

**Step 8.** Make the `solve.sh` executable. 

```bash
chmod +x benchmarks/dockerfile-review/v1/runs-as-root/solution/solve.sh
```

**Step 9.** Open `test.sh` in the `runs-as-root/tests` directory and replace its contents with the code below.

```bash
#!/bin/bash

if python3 /tests/test_outputs.py
then
  echo 1 > /logs/verifier/reward.txt
else
  echo 0 > /logs/verifier/reward.txt
fi
```

**Step 10.** Create a file called `test_outputs.py` in the `runs-as-root/tests` directory and add the code below to it. It does not need to be made executable because the `test.sh` script in the `runs-as-root/tests` directory explicitly invokes it using the correct interpreter.

```python
from pathlib import Path


def read_findings() -> list[str]:
    findings_file = Path("/app/findings.txt")
    return [line.strip() for line in findings_file.read_text().splitlines() if line.strip()]


def test_findings_file_exists() -> None:
    """Test that the agent created a findings file."""
    assert Path("/app/findings.txt").is_file(), "Findings file does not exist"


def test_finding_ids_are_sorted_and_unique() -> None:
    """Test that findings use the required line format."""
    findings = read_findings()
    assert findings == sorted(set(findings)), "Findings must be unique and alphabetical"


def test_expected_findings_are_reported() -> None:
    """Test that the report matches the expected findings."""
    assert read_findings() == ["runs-as-root"]


if __name__ == "__main__":
    test_findings_file_exists()
    test_finding_ids_are_sorted_and_unique()
    test_expected_findings_are_reported()
```

### Validate the Task

**Step 11.** Validate the task by running the built-in Oracle agent for one trial (`-k 1`) at a time (`-n 1`). The Oracle agent should earn a reward of 1 because it runs the solution script before the verifier is invoked.

```bash
harbor run \
    --job-name dockerfile-review-v1-oracle \
    -p benchmarks/dockerfile-review/v1 \
    -a oracle \
    -k 1 \
    -n 1
```

**Step 12.** Validate the task by running the built-in NOP agent for one trial at a time. The NOP agent should earn a reward of 0 because it does nothing before the verifier is invoked.

```bash
harbor run \
    --job-name dockerfile-review-v1-nop \
    -p benchmarks/dockerfile-review/v1 \
    -a nop \
    -k 1 \
    -n 1
```

### Establish a Baseline for the Benchmark

**Step 13.** Run 10 trials, one at a time, to evaluate how well Codex is able to complete the task with no agent skills. Use the same benchmark, harness, and model version so we can compare the skill versions fairly.

```bash
harbor run \
    --job-name dockerfile-review-v1-codex-gpt-6-luna-no-skills \
    -p benchmarks/dockerfile-review/v1 \
    -a codex \
    --ak version=0.180.0 \
    -m openai/gpt-6-luna \
    -k 10 \
    -n 1
```

If you want to see the raw traces generated thus far, look at the file called `codex.txt` under a directory similar to `jobs/<job-name>/runs-as-root__<trial_id>/agent/`. Alternatively, run the command below and open the link it produces to use the UI provided by Harbor. Results stay in `jobs/`. Use the task name in each trial directory to inspect results per scenario.

```bash
harbor view ./jobs
```

### Evaluate a New Skill Version

**Step 14.** Create the first version of the Dockerfiles skill with the [Skills CLI](https://github.com/vercel-labs/skills). First create the version directory.

```bash
mkdir -p skills/0.1.0
```

Change to the new directory.

```bash
cd skills/0.1.0
```

Initialize the skill. The CLI creates a starter `SKILL.md` for you to edit.

```bash
npx skills init dockerfiles
```

Return to the `recipe-32` directory.

```bash
cd ../..
```

Replace the text in `skills/0.1.0/dockerfiles/SKILL.md` with the text below.

```markdown
---
name: dockerfiles
description: Creates, reviews, and updates Dockerfiles. Use when creating, reviewing, or updating Dockerfiles.
metadata:
  author: Victor Fernandez III
---

## Creating Dockerfiles

* Lint the Dockerfile using Hadolint

## Reviewing Dockerfiles

* If the Dockerfile does not follow the guidance in the [Creating Dockerfiles](#creating-dockerfiles) section, flag what is wrong and propose the changes required to make it acceptable
```

This first skill version is intentionally vague. Use it as a baseline and refine the review guidance in later versions to measure whether the changes improve benchmark results.

Edit `skills/0.1.0/dockerfiles/SKILL.md` with the review instructions. For each later edit, copy the previous skill version to a new version and edit that copy. For example:

```bash
cp -r skills/0.1.0 skills/0.2.0
```

Evaluate each skill version against the same benchmark and compare results per task. Keep the benchmark version fixed while comparing skills. Set `SKILL_SET_VERSION` to the version you want to run.

```bash
SKILL_SET_VERSION=0.1.0
harbor run \
    --job-name dockerfile-review-v1-codex-gpt-6-luna-skills-$SKILL_SET_VERSION \
    -p benchmarks/dockerfile-review/v1 \
    -a codex \
    --ak version=0.180.0 \
    -m openai/gpt-6-luna \
    -k 10 \
    -n 1 \
    --skill ./skills/$SKILL_SET_VERSION
```

### Create a New Benchmark Version

**Step 15.** When you add a task or change its expected findings, copy the current benchmark version to a new version, such as `v2`, and add the task there. Rerun Step 13 and the skill versions you want to compare with `-p benchmarks/dockerfile-review/v2` and `v2` in each job name.
