# Evaluate agent skills using Harbor and UDS

## Ingredients

- [Install Docker](../setup/README.md#install-docker)
- [Install kubectl](../setup/README.md#install-kubectl)
- [Install the UDS CLI](../setup/README.md#install-the-uds-cli)
- [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)

## Terminology

| Term        | Definition                                                                                |
|-------------|-------------------------------------------------------------------------------------------|
| Task        | A task is an instruction, environment, and verifier                                       |
| Environment | An environment is where instructions are executed (e.g., container) 
| Verifier    | A verifier is a script that evaluates whether or not a task was completed                 |
| Trial       | A trial is an agent's attempt to complete a task                                          |
| Sample      | A sample is an instance of a trial (e.g., a trial performed 10 times produces 10 samples) |
| Job         | A job is a collection of trials                                                           |

## Assumptions

- Your current working directory is `recipes/recipe-32`
- You have administrative access to a k3d cluster
- Your current Kubernetes context points to that cluster
- You have a `~/.env` file that defines `OPENAI_API_KEY`

## Scenario

Your team needs a repeatable process for developing agent benchmarks. The first benchmark they want to develop covers reviewing and updating Dockerfiles for security and maintainability issues without human input. To demonstrate one way to build and run a benchmark like this, you decide to deploy [Harbor](https://docs.harborframework.com/) on a k3d cluster using the UDS CLI.

## Recipe

### Build and Deploy Harbor

**Step 1.** Enable NextMode for the UDS CLI.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 2.** Build the Harbor container image using [the provided Dockerfile](harbor/Dockerfile). Use the Harbor version as the container image tag.

```bash
docker build -f harbor/Dockerfile -t harbor:0.31.0 harbor/
```

The Dockerfile includes the Harbor CLI, a Harbor job configuration, and an custom adapter for Harbor's backend. The custom adapter configures Harbor to perform tasks as the default user of the Harbor container. If you don't include this adapter, Harbor will attempt to perform tasks as root. This will conflict with how UDS implements security and therefore prevent Harbor from working.

**Step 3.** Build the Zarf package for the Harbor container image using [the provided Zarf manifest](harbor/zarf.yaml).

```bash
uds tools zarf package create harbor/ --output harbor/
```

**Step 4.** Build the UDS bundle for the Harbor Zarf package using [the provided UDS manifest](harbor/bundle.uds.hcl).

```bash
uds bundle create harbor/ --unsigned
```

**Step 5.** Deploy the UDS bundle.

```bash
uds bundle deploy harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst --skip-signature-verification 
```

**Step 6.** Add the domain name for your Harbor deployment to your DNS configuration. For a local cluster, add this entry to `/etc/hosts`.

```text
127.0.0.1 harbor.uds.dev
```

**Step 7.** Verify Harbor is deployed.

```bash
curl -fsS https://harbor.uds.dev/api/health && echo
```

You should get output similar to below.

```json
{"status":"ok"}
```

### Experiment Design

In this experiment, you will evaluate how three versions of a skill affect an agent's ability to complete a task autonomously. The first trial run (again, Harbor refers to these as "jobs") we do is to establish a baseline where no skills are given to the agent. Every trial after that has some variant of the skill set. Every trial uses the same [instructions](tasks/task-01/instruction.md) and [verifier](tasks/task-01/tests/test.sh). The task the agent is being evaluated on is reviewing a Dockerfile. Every trial also uses the same Dockerfile in question to ensure each trial has the same control variables. 

### Establishing a Baseline

**Step 1.** Assemble the build directory for `trial-0.0.0` from [the shared task](tasks/task-01/) and replace the `@VERSION@` placeholder with `1.0.0-trial-0.0.0`.

```bash
rm -rf build/trial-0.0.0
mkdir -p build
cp -R tasks/task-01 build/trial-0.0.0
mkdir -p build/trial-0.0.0/environment/skills
sed 's/@VERSION@/1.0.0-trial-0.0.0/g' tasks/task-01/task.toml > build/trial-0.0.0/task.toml
sed 's/@VERSION@/1.0.0-trial-0.0.0/g' tasks/task-01/zarf.yaml > build/trial-0.0.0/zarf.yaml
sed 's/@VERSION@/1.0.0-trial-0.0.0/g' tasks/task-01/bundle.uds.hcl > build/trial-0.0.0/bundle.uds.hcl
```

**Step 2.** Build the container image for `trial-0.0.0` using [the provided Dockerfile](tasks/task-01/environment/Dockerfile). Use the trial version as the image tag.

```bash
docker build \
  -f build/trial-0.0.0/environment/Dockerfile \
  -t harbor-environment:1.0.0-trial-0.0.0 \
  build/trial-0.0.0/environment/
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/zarf.yaml). During the build, Zarf runs `kubectl create configmap --dry-run=client` to generate `harbor-task.yaml` from the task files. The package includes this ConfigMap, the trial image and the resources for the `harbor-trials` namespace.

```bash
uds tools \
  zarf package create build/trial-0.0.0/ \
    --output build/trial-0.0.0/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/bundle.uds.hcl).

```bash
uds bundle create \
  ./build/trial-0.0.0/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All four versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  build/trial-0.0.0/uds-bundle-trial-task-01-amd64-1.0.0-trial-0.0.0.tar.zst \
  --skip-signature-verification
```

**Step 6.** Wait for the [trial Package](tasks/task-01/environment/uds-package.yaml) to become ready. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
```

Confirm that the runner sees the Dockerfile review image for this version.

```bash
kubectl exec -n harbor deployment/harbor -- \
  timeout 180 sh -c 'until grep -Fx "docker_image = \"docker.io/library/harbor-environment:1.0.0-trial-0.0.0\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" --n-samples 1 || break
done
```

**Step 8.** Run ten Codex samples. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.0.0-$(date -u +%Y%m%dT%H%M%SZ)" \
        --n-samples 10 --n-concurrent 1 --max-retries 0 \
        --agent codex \
        --model openai/gpt-5.4-mini
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.0.0-`. Under **Rollouts**, confirm that all ten samples finished without exceptions. Record the number of rewards equal to `1` and inspect the trajectories of failed samples.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export. Look for each report under the sample’s artifacts directory.

```bash
./save-results.sh 1.0.0-trial-0.0.0
```

### Use Skill 0.1.0

Run [the Dockerfile review](tasks/task-01/instruction.md) with `openai/gpt-5.4-mini` and the [dockerfiles skill](skills/trial-0.1.0/dockerfiles/SKILL.md).

**Step 1.** Assemble the build directory for `trial-0.1.0` from [the shared task](tasks/task-01/) and [skills/trial-0.1.0](skills/trial-0.1.0/), and replace the `@VERSION@` placeholder with `1.0.0-trial-0.1.0`.

```bash
rm -rf build/trial-0.1.0
mkdir -p build
cp -R tasks/task-01 build/trial-0.1.0
mkdir -p build/trial-0.1.0/environment/skills
cp -R skills/trial-0.1.0/dockerfiles build/trial-0.1.0/environment/skills/dockerfiles
sed 's/@VERSION@/1.0.0-trial-0.1.0/g' tasks/task-01/task.toml > build/trial-0.1.0/task.toml
sed 's/@VERSION@/1.0.0-trial-0.1.0/g' tasks/task-01/zarf.yaml > build/trial-0.1.0/zarf.yaml
sed 's/@VERSION@/1.0.0-trial-0.1.0/g' tasks/task-01/bundle.uds.hcl > build/trial-0.1.0/bundle.uds.hcl
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/environment/Dockerfile). Use the trial version as the image tag.

```bash
docker build \
  -f build/trial-0.1.0/environment/Dockerfile \
  -t harbor-environment:1.0.0-trial-0.1.0 \
  build/trial-0.1.0/environment/
```

Check that the mounted skill matches the local copy. If the files differ, rebuild the image before continuing.

```bash
docker run --rm --network none harbor-environment:1.0.0-trial-0.1.0 \
  cat /home/agent/.agents/skills/dockerfiles/SKILL.md |
  diff - skills/trial-0.1.0/dockerfiles/SKILL.md
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/zarf.yaml). During the build, Zarf runs `kubectl create configmap --dry-run=client` to generate `harbor-task.yaml` from the task files. The package includes this ConfigMap, the trial image and the resources for the `harbor-trials` namespace.

```bash
uds tools \
  zarf package create build/trial-0.1.0/ \
    --output build/trial-0.1.0/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/bundle.uds.hcl).

```bash
uds bundle create \
  ./build/trial-0.1.0/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All four versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  build/trial-0.1.0/uds-bundle-trial-task-01-amd64-1.0.0-trial-0.1.0.tar.zst \
  --skip-signature-verification
```

**Step 6.** Wait for the [trial Package](tasks/task-01/environment/uds-package.yaml) to become ready. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
```

Confirm that the runner sees the Dockerfile review image for this version.

```bash
kubectl exec -n harbor deployment/harbor -- \
  timeout 180 sh -c 'until grep -Fx "docker_image = \"docker.io/library/harbor-environment:1.0.0-trial-0.1.0\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" --n-samples 1 || break
done
```

**Step 8.** Run ten Codex samples. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.1.0-$(date -u +%Y%m%dT%H%M%SZ)" \
        --n-samples 10 --n-concurrent 1 --max-retries 0 \
        --agent codex \
        --model openai/gpt-5.4-mini 
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.1.0-`. Under **Rollouts**, confirm that all ten samples finished without exceptions. Record the number of rewards equal to `1` and inspect the trajectories of failed samples.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export. Look for each report under the sample’s artifacts directory.

```bash
./save-results.sh 1.0.0-trial-0.1.0
```

### Use Skill 0.2.0

Run [the Dockerfile review](tasks/task-01/instruction.md) with `openai/gpt-5.4-mini` and the [revised dockerfiles skill](skills/trial-0.2.0/dockerfiles/SKILL.md). The revision asks Codex to check each rule, verify line numbers against the source and compare the saved report with its checklist.

**Step 1.** Assemble the build directory for `trial-0.2.0` from [the shared task](tasks/task-01/) and [skills/trial-0.2.0](skills/trial-0.2.0/), and replace the `@VERSION@` placeholder with `1.0.0-trial-0.2.0`.

```bash
rm -rf build/trial-0.2.0
mkdir -p build
cp -R tasks/task-01 build/trial-0.2.0
mkdir -p build/trial-0.2.0/environment/skills
cp -R skills/trial-0.2.0/dockerfiles build/trial-0.2.0/environment/skills/dockerfiles
sed 's/@VERSION@/1.0.0-trial-0.2.0/g' tasks/task-01/task.toml > build/trial-0.2.0/task.toml
sed 's/@VERSION@/1.0.0-trial-0.2.0/g' tasks/task-01/zarf.yaml > build/trial-0.2.0/zarf.yaml
sed 's/@VERSION@/1.0.0-trial-0.2.0/g' tasks/task-01/bundle.uds.hcl > build/trial-0.2.0/bundle.uds.hcl
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/environment/Dockerfile). Use the trial version as the image tag.

```bash
docker build \
  -f build/trial-0.2.0/environment/Dockerfile \
  -t harbor-environment:1.0.0-trial-0.2.0 \
  build/trial-0.2.0/environment/
```

Check that the mounted skill matches the local copy. If the files differ, rebuild the image before continuing.

```bash
docker run --rm --network none harbor-environment:1.0.0-trial-0.2.0 \
  cat /home/agent/.agents/skills/dockerfiles/SKILL.md |
  diff - skills/trial-0.2.0/dockerfiles/SKILL.md
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/zarf.yaml). During the build, Zarf runs `kubectl create configmap --dry-run=client` to generate `harbor-task.yaml` from the task files. The package includes this ConfigMap, the trial image and the resources for the `harbor-trials` namespace.

```bash
uds tools \
  zarf package create build/trial-0.2.0/ \
    --output build/trial-0.2.0/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/bundle.uds.hcl).

```bash
uds bundle create \
  ./build/trial-0.2.0/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All four versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  build/trial-0.2.0/uds-bundle-trial-task-01-amd64-1.0.0-trial-0.2.0.tar.zst \
  --skip-signature-verification
```

**Step 6.** Wait for the [trial Package](tasks/task-01/environment/uds-package.yaml) to become ready. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
```

Confirm that the runner sees the Dockerfile review image for this version.

```bash
kubectl exec -n harbor deployment/harbor -- \
  timeout 180 sh -c 'until grep -Fx "docker_image = \"docker.io/library/harbor-environment:1.0.0-trial-0.2.0\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" --n-samples 1 || break
done
```

**Step 8.** Run ten Codex samples. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.2.0-$(date -u +%Y%m%dT%H%M%SZ)" \
        --n-samples 10 --n-concurrent 1 --max-retries 0 \
        --agent codex \
        --model openai/gpt-5.4-mini 
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.2.0-`. Under **Rollouts**, confirm that all ten samples finished without exceptions. Record the number of rewards equal to `1` and inspect the trajectories of failed samples.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export. Look for each report under the sample’s artifacts directory.

```bash
./save-results.sh 1.0.0-trial-0.2.0
```

### Use Skill 0.3.0

Run [the Dockerfile review](tasks/task-01/instruction.md) with `openai/gpt-5.4-mini` and the [third version of the dockerfiles skill](skills/trial-0.3.0/dockerfiles/SKILL.md). This version adds a second pass to the rule-by-rule review in `0.2.0`. Codex reviews each Dockerfile instruction, then resolves any differences between the two lists of findings before writing the report.

**Step 1.** Assemble the build directory for `trial-0.3.0` from [the shared task](tasks/task-01/) and [skills/trial-0.3.0](skills/trial-0.3.0/), and replace the `@VERSION@` placeholder with `1.0.0-trial-0.3.0`.

```bash
rm -rf build/trial-0.3.0
mkdir -p build
cp -R tasks/task-01 build/trial-0.3.0
mkdir -p build/trial-0.3.0/environment/skills
cp -R skills/trial-0.3.0/dockerfiles build/trial-0.3.0/environment/skills/dockerfiles
sed 's/@VERSION@/1.0.0-trial-0.3.0/g' tasks/task-01/task.toml > build/trial-0.3.0/task.toml
sed 's/@VERSION@/1.0.0-trial-0.3.0/g' tasks/task-01/zarf.yaml > build/trial-0.3.0/zarf.yaml
sed 's/@VERSION@/1.0.0-trial-0.3.0/g' tasks/task-01/bundle.uds.hcl > build/trial-0.3.0/bundle.uds.hcl
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/environment/Dockerfile). Use the trial version as the image tag.

```bash
docker build \
  -f build/trial-0.3.0/environment/Dockerfile \
  -t harbor-environment:1.0.0-trial-0.3.0 \
  build/trial-0.3.0/environment/
```

Check that the mounted skill matches the local copy. If the files differ, rebuild the image before continuing.

```bash
docker run --rm --network none harbor-environment:1.0.0-trial-0.3.0 \
  cat /home/agent/.agents/skills/dockerfiles/SKILL.md |
  diff - skills/trial-0.3.0/dockerfiles/SKILL.md
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/zarf.yaml). During the build, Zarf runs `kubectl create configmap --dry-run=client` to generate `harbor-task.yaml` from the task files. The package includes this ConfigMap, the trial image and the resources for the `harbor-trials` namespace.

```bash
uds tools \
  zarf package create build/trial-0.3.0/ \
    --output build/trial-0.3.0/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/bundle.uds.hcl).

```bash
uds bundle create \
  ./build/trial-0.3.0/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All four versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  build/trial-0.3.0/uds-bundle-trial-task-01-amd64-1.0.0-trial-0.3.0.tar.zst \
  --skip-signature-verification
```

**Step 6.** Wait for the [trial Package](tasks/task-01/environment/uds-package.yaml) to become ready. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
```

Confirm that the runner sees the Dockerfile review image for this version.

```bash
kubectl exec -n harbor deployment/harbor -- \
  timeout 180 sh -c 'until grep -Fx "docker_image = \"docker.io/library/harbor-environment:1.0.0-trial-0.3.0\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" --n-samples 1 || break
done
```

**Step 8.** Run ten Codex samples. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.3.0-$(date -u +%Y%m%dT%H%M%SZ)" \
        --n-samples 10 --n-concurrent 1 --max-retries 0 \
        --agent codex \
        --model openai/gpt-5.4-mini 
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.3.0-`. Under **Rollouts**, confirm that all ten samples finished without exceptions. Record the number of rewards equal to `1` and inspect the trajectories of failed samples.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export. Look for each report under the sample’s artifacts directory.

```bash
./save-results.sh 1.0.0-trial-0.3.0
```

### Compare the Trials

For each job, divide the number of passes by ten. For example, eight rewards of `1` and two rewards of `0` give an 80% pass rate. Record exceptions separately. Resolve any job with fewer than ten scored samples before comparing results.

- Compare `0.0.0` with `0.1.0` to assess skill availability. Check the trajectories to see whether Codex actually read the skill.
- Compare `0.1.0` with `0.2.0` to assess the skill revision with the same model. Check both sets of trajectories for skill use and compare missed findings, extra findings and incorrect line numbers.
- Compare `0.2.0` with `0.3.0` to see whether the second pass reduces missed findings or introduces extra ones. Check the trajectories for evidence that Codex completed both passes.

Use the job names to identify distinct runs. Exports overlap because each includes all jobs on the runner. Look for `review.json` in each sample's artifacts to distinguish missed findings from formatting errors.

Ten samples on one Dockerfile measure consistency on that input. Before allowing autonomous reviews, define acceptable failure rates and test additional Dockerfiles, including examples with no findings.

## Troubleshooting

**Harbor Viewer does not open.** Check the runner and the Service endpoints. If the health check below succeeds, check the `harbor.uds.dev` mapping on the machine running your browser.

```bash
kubectl rollout status deployment/harbor -n harbor --timeout=5m
```

```bash
kubectl get endpointslices -n harbor -l kubernetes.io/service-name=harbor-viewer
```

```bash
curl -fsS --resolve harbor.uds.dev:443:127.0.0.1 https://harbor.uds.dev/api/health
```

```bash
kubectl logs -n harbor deployment/harbor -c harbor --tail=30
```

**The runner still sees the previous trial version.** Compare the deployed ConfigMap with the mounted file. If the ConfigMap has the wrong image or version, repeat the Zarf build, bundle build and deployment for the intended version. Otherwise, repeat the wait in step 6.

```bash
kubectl get configmap harbor-task -n harbor -o jsonpath='{.data.task\.toml}'
```

```bash
kubectl exec -n harbor deployment/harbor -- cat /opt/benchmark/task/task.toml
```

**Harbor cannot start a trial Pod.** Check the events for resource or image pull errors. Compare the image in the mounted `task.toml` with the version's `zarf.yaml`. For permission errors, verify that the RoleBinding grants the `harbor-runner` service account in `harbor` access to the `harbor-trials` Role.

```bash
kubectl get events -n harbor-trials --sort-by=.metadata.creationTimestamp
```

```bash
kubectl get secret private-registry -n harbor-trials
```

```bash
kubectl describe rolebinding harbor-trials -n harbor-trials
```

**Harbor reports a trial exception.** Match the job name to the exception path. If the verifier reports `su: Authentication failure`, check that [the job configuration](harbor/harbor.yaml) uses `adapter:NonRootACKEnvironment`. The [adapter](harbor/adapter.py) runs housekeeping commands as the trial user.

```bash
kubectl exec -n harbor deployment/harbor -- \
  find /home/harbor/jobs -name exception.txt -print -exec tail -n 10 {} \;
```

```bash
kubectl exec -n harbor deployment/harbor -- cat /opt/benchmark/harbor.yaml
```

**Codex setup fails with an `apt-get` permission error.** Check that the trial image includes Codex. Substitute the version you built and expect `codex-cli 0.180.0`. If the binary is missing, rebuild the image, package and bundle before deploying again.

```bash
docker run --rm --network none harbor-environment:1.0.0-trial-0.3.0 codex --version
```

## Cleaning Up

**Step 1.** Save any remaining jobs before removing Harbor. Deleting the runner Pod deletes its local results. Set `trial_version` to the last version you deployed. Confirm that the export succeeded before continuing.

```bash
trial=trial-0.3.0
trial_version="1.0.0-$trial"
```

```bash
./save-results.sh "$trial_version"
```

**Step 2.** Remove the active trial bundle once, then remove Harbor. All four versions use the same `trial-task-01` package name.

```bash
export CLI_FEATURES=NextMode=true
```

```bash
uds bundle remove \
  "build/$trial/uds-bundle-trial-task-01-amd64-$trial_version.tar.zst" \
  --skip-signature-verification
```

```bash
uds bundle remove \
  harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst \
  --skip-signature-verification
```

```bash
unset CLI_FEATURES
```

**Step 3.** Delete the namespaces if they are dedicated to this recipe. This also deletes any trial Pods left by interrupted jobs.

```bash
kubectl delete namespace harbor-trials harbor --ignore-not-found
```

**Step 4.** Remove the `harbor.uds.dev` entry from your DNS configuration. If you created an OpenAI API key for this recipe, revoke it and remove it from `~/.env`.

**Step 5.** Optionally remove the local images and archives. Skip any versions you want to keep.

```bash
for trial in trial-0.0.0 trial-0.1.0 trial-0.2.0 trial-0.3.0; do
  docker image rm "harbor-environment:1.0.0-$trial"
done
rm -rf build/
```

```bash
docker image rm harbor:0.31.0
```

```bash
rm -f harbor/zarf-package-harbor-amd64-0.31.0.tar.zst \
  harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst
```
