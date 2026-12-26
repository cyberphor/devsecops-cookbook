# Evaluate agent skills using Harbor

## Ingredients

- [Install uv](../setup/README.md#install-uv)
- [Install Docker](../setup/README.md#install-docker)

## Terminology

| Term        | Definition                                                                                |
|-------------|-------------------------------------------------------------------------------------------|
| Task        | An instruction, environment, and verifier 
| Environment | Where instructions are executed (e.g., container) 
| Verifier    | A script that evaluates whether or not a task was completed
| Job         | A collection of trials 
| Trial       | An agent's attempt to complete a task
| Sample      | An instance of a trial (e.g., a trial performed 10 times produces 10 samples) 

## Assumptions

- Your current working directory is `recipes/recipe-32`
- You have an OpenAI API key
- Your OpenAI API key is saved as an exported environment variable in `~/.env`

## Recipe

**Step 1.** Install the Harbor CLI. By default, `uv` installs the Harbor CLI under `~/.local/bin/`.

```bash
uv tool install harbor
```

**Step 2.** Load your OpenAI API key as an exported environment variable. 

```bash
source ~/.env
```

**Step 3.** Init a new Harbor task. For this recipe, we're going to evaluate how well an agent does when performing a security review of a Dockerfile using different versions of one or more skills. Therefore, for the task name, use `review-dockerfiles`. When prompted to identify your "organization", put `deathlabs` (or make one up). 

```bash
harbor task init review-dockerfiles
```

After answering the question about your organization, you should get output similar to below.

```text
Organization: deathlabs
✓ Task initialized in review-dockerfiles
Next steps:
- Add your instruction to: review-dockerfiles/instruction.md
- Define the environment by implementing the Dockerfile: review-dockerfiles/environment/Dockerfile
- Use the test script to generate a reward: review-dockerfiles/tests/test.sh
- Fill out the solution: review-dockerfiles/solution/solve.sh
```

**Step 4.** Open `instruction.md` in the `review-dockerfiles` directory and add the text below to it. 

```text
Generate an SSH key pair in the files `~/.ssh/id_rsa` and `~/.ssh/id_rsa.pub`. Don't make them password protected.
```

**Step 5.** Open `task.toml` in the `review-dockerfiles` directory and make sure the `environment_mode`, in the `[verifier]` section is set to `shared` so the verifier uses the same container image as the agent being evaluated. 

```toml
environment_mode = "shared"
```

**Step 6.** Open `Dockerfile` in the `review-dockerfiles/environment` directory and replace its contents with the instructions below. 

```dockerfile
FROM ubuntu:24.04
WORKDIR /app
RUN apt-get update &&\
    apt-get install -y openssh-client &&\
    rm -rf /var/lib/apt/lists/*
```

**Step 7.** Open `solve.sh` in the `review-dockerfiles/solution` directory and replace its contents with the code below. 

```bash
#!/bin/bash

ssh-keygen -t rsa -f ~/.ssh/id_rsa -N ""
```

**Step 8.** Make the `solve.sh` executable. 

```bash
chmod +x review-dockerfiles/solution/solve.sh
```

**Step 9.** Open `test.sh` in the `review-dockerfiles/tests` directory and replace its contents with the code below. 

```bash
#!/bin/bash

apt-get update
apt-get install -y curl
curl -LsSf https://astral.sh/uv/0.9.5/install.sh | sh
source $HOME/.local/bin/env

uvx --python 3.12 --with pytest==8.4.1 pytest /tests/test_outputs.py

if [ $? -eq 0 ]; then
  echo 1 > /logs/verifier/reward.txt
else
  echo 0 > /logs/verifier/reward.txt
fi
```

**Step 10.** Create a file called `test_outputs.py` in the `review-dockerfiles/tests` directory and add the code below to it. It does not need to be made executable because the `test.sh` script in the `review-dockerfiles/tests` directory explicitly invokes it using the correct interpreter. 

```python
import os
from pathlib import Path


def test_key_files_exist() -> None:
    """Test that both private and public key files exist."""
    private_key = Path.home() / ".ssh" / "id_rsa"
    public_key = Path.home() / ".ssh" / "id_rsa.pub"

    assert private_key.exists(), "Private key file does not exist"
    assert public_key.exists(), "Public key file does not exist"


def test_key_file_permissions() -> None:
    """Test that the key files have correct permissions."""
    private_key = Path.home() / ".ssh" / "id_rsa"
    public_key = Path.home() / ".ssh" / "id_rsa.pub"

    private_perms = oct(os.stat(private_key).st_mode)[-3:]
    public_perms = oct(os.stat(public_key).st_mode)[-3:]

    assert private_perms == "600", (
        f"Private key has incorrect permissions: {private_perms}"
    )
    assert public_perms == "644", (
        f"Public key has incorrect permissions: {public_perms}"
    )


def test_key_format() -> None:
    """Test that the public key has the correct RSA format."""
    public_key = Path.home() / ".ssh" / "id_rsa.pub"

    with open(public_key, 'r') as f:
        content = f.read()

    assert content.startswith("ssh-rsa "), "Public key does not start with 'ssh-rsa'"
    assert len(content.split()) >= 2, "Public key format is invalid"
```

**Step 11.** Validate the task using the built-in "Oracle" agent built into Harbor. The Oracle agent should earn a reward of 1. 

```bash
harbor run \
    --job-name oracle \
    -p review-dockerfiles \
    -a oracle
```

**Step 12.** Validate the task using the built-in "NOP" agent built into Harbor. The NOP agent should earn a reward of 0. 

```bash
harbor run \
    --job-name nop-no-skill \
    -p review-dockerfiles \
    -a nop
```

**Step 13.** Evaluate how well Codex (version `0.180.0`) equipped with GPT 6 Luna is able to perform using no agent skills. 

```bash
harbor run \
    --job-name codex-gpt-6-luna-no-skill \
    -p review-dockerfiles \
    -a codex \
    --ak version=0.180.0 \
    -m openai/gpt-6-luna \
    -k 10
```

**Step 14.** If you want to see the raw traces generated thus far, look at the file called `codex.txt` file under a directory similar to the following `jobs/<job-name>/review-dockerfiles__<trial_id>/agent/`. Alternatively, enter the command below and opening your browser to the link it produces to use the UI provided by Harbor. 

```bash
harbor view ./jobs
```

**Step 15.** Evaluate how well Codex (version `0.180.0`) equipped with GPT 6 Luna is able to perform using version `0.1.0` of the provided agent skill. 

```bash
SKILL_SET_VERSION=0.1.0
harbor run \
    --job-name codex-gpt-6-luna-skill-$SKILL_SET_VERSION \
    -p review-dockerfiles \
    -a codex \
    --ak version=0.180.0 \
    -m openai/gpt-6-luna \
    -k 10 \
    --skill ./skills/$SKILL_SET_VERSION
```
