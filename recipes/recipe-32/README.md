# Deploy Harbor on k3d using UDS

## Scenario

Your team needs a repeatable process for developing agent benchmarks. They are currently focused on developing a benchmark justifies allowing an agent to complete a specific task autonomously (i.e., without a human in the loop). To demonstrate one way of implementing such a process, you decide to deploy [Harbor](https://docs.harborframework.com/) onto a k3d cluster using the UDS CLI. 

## Ingredients

* [Install Docker](../setup/README.md#install-docker)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install the UDS CLI](../setup/README.md#install-the-uds-cli)
* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)

## Assumptions

This recipe assumes the following:

* Your current working directory is `recipes/recipe-32`
* You have administrative access to a Kubernetes cluster
* Your current Kubernetes context points to that cluster
* You have a `~/.env` file defines `OPENAI_API_KEY` 

## Recipe

### Build and Deploy Harbor

**Step 1.** Enable NextMode for the UDS CLI. 
```bash
export CLI_FEATURES=NextMode=true
```

**Step 2.** Build the Harbor container image using [the provided Dockerfile](harbor/Dockerfile). 
Use the Harbor version as the container image tag. 

```bash
docker build \
  -f harbor/Dockerfile \
  -t harbor:0.31.0 \
  harbor/
```

The Dockerfile includes the Harbor CLI, a Harbor job configuration, and an custom adapter for Harbor's backend. In the context of Harbor:
* A task is an instruction, environment, and verifier
* An environment is where to execute instruction
* A verifier is a script that evaluates whether or not a task was completed
* A trial is an agent's attempt to complete a task
* A sample is an instance of a trial (e.g., a trial performed 10 times produces 10 samples)
* A job is a collection of trials

The custom adapter configures Harbor to perform tasks as the default user of the Harbor container. If we don't include this adapter, Harbor will attempt to perform tasks as root. This will conflict with how UDS implements security and therefore prevent Harbor from working. 

**Step 3.** Build the Zarf package for the Harbor container image using [the provided Zarf manifest](harbor/zarf.yaml).

```bash
uds tools \
  zarf package create harbor/ \
    --output harbor/ \
    --confirm
```

**Step 4.** Build the UDS bundle for the Harbor Zarf package using [the provided UDS manifest](harbor/zarf.yaml).

```bash
uds bundle create \
  harbor/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle.

```bash
uds bundle deploy \
  harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst \
  --skip-signature-verification \
  --prompt
```

**Step 6.** Add the domain name for your Harbor deployment to your DNS configuration. Below is an example of what it may need to look like. 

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

### Build, Deploy, and Run Trial 0.1.0

Use `openai/gpt-5.4-mini` without a skill to establish a baseline. The [task](tasks/task-01/0.1.0/instruction.md) asks Codex to count lines that start with `ERROR ` in `/app/events.log` and write the count to `/app/count.txt`.

**Step 1.** Enable NextMode for the UDS CLI.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/0.1.0/environment/Dockerfile). Use the version in [task.toml](tasks/task-01/0.1.0/task.toml) as the image tag.

```bash
docker build \
  -f tasks/task-01/0.1.0/environment/Dockerfile \
  -t trial:0.1.0 \
  tasks/task-01/0.1.0/environment/
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/0.1.0/zarf.yaml). It includes the trial image, the resources for the `harbor-trials` namespace and the [task ConfigMap](tasks/task-01/0.1.0/kustomization.yaml) for the Harbor runner.

```bash
uds tools \
  zarf package create tasks/task-01/0.1.0/ \
    --output tasks/task-01/0.1.0/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/0.1.0/bundle.uds.hcl).

```bash
uds bundle create \
  ./tasks/task-01/0.1.0/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All three versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  tasks/task-01/0.1.0/uds-bundle-trial-task-01-amd64-0.1.0.tar.zst \
  --skip-signature-verification \
  --prompt
```

**Step 6.** Wait for the [trial Package](tasks/task-01/0.1.0/environment/uds-package.yaml) to become ready and confirm the runner sees version `0.1.0`. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
kubectl exec -n harbor deployment/harbor-runner -- \
  timeout 180 sh -c 'until grep -Fx "version = \"0.1.0\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/0.1.0/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/0.1.0/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor-runner -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" || break
done
```

**Step 8.** Run Codex. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor-runner -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.1.0-$(date -u +%Y%m%dT%H%M%SZ)" \
        --agent codex \
        --model openai/gpt-5.4-mini
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.1.0-`. Under **Rollouts**, open the trial and check for exceptions. Review the reward, elapsed time and trajectory. The verifier awards `1` only if the file contains exactly `2` followed by a newline.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export.

```bash
./save-results.sh 0.1.0
```

### Build, Deploy, and Run Trial 0.1.1

Keep `openai/gpt-5.4-mini` and give Codex access to the [count-errors skill](tasks/task-01/0.1.1/environment/skills/count-errors/SKILL.md). The [task](tasks/task-01/0.1.1/instruction.md) asks Codex to count lines that start with `ERROR ` in `/app/events.log` and write the count to `/app/count.txt`.

**Step 1.** Enable NextMode for the UDS CLI.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/0.1.1/environment/Dockerfile). Use the version in [task.toml](tasks/task-01/0.1.1/task.toml) as the image tag.

```bash
docker build \
  -f tasks/task-01/0.1.1/environment/Dockerfile \
  -t trial:0.1.1 \
  tasks/task-01/0.1.1/environment/
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/0.1.1/zarf.yaml). It includes the trial image, the resources for the `harbor-trials` namespace and the [task ConfigMap](tasks/task-01/0.1.1/kustomization.yaml) for the Harbor runner.

```bash
uds tools \
  zarf package create tasks/task-01/0.1.1/ \
    --output tasks/task-01/0.1.1/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/0.1.1/bundle.uds.hcl).

```bash
uds bundle create \
  ./tasks/task-01/0.1.1/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All three versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  tasks/task-01/0.1.1/uds-bundle-trial-task-01-amd64-0.1.1.tar.zst \
  --skip-signature-verification \
  --prompt
```

**Step 6.** Wait for the [trial Package](tasks/task-01/0.1.1/environment/uds-package.yaml) to become ready and confirm the runner sees version `0.1.1`. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
kubectl exec -n harbor deployment/harbor-runner -- \
  timeout 180 sh -c 'until grep -Fx "version = \"0.1.1\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/0.1.1/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/0.1.1/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor-runner -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" || break
done
```

**Step 8.** Run Codex. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor-runner -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.1.1-$(date -u +%Y%m%dT%H%M%SZ)" \
        --agent codex \
        --model openai/gpt-5.4-mini \
        --skill /opt/benchmark/skills/count-errors
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.1.1-`. Under **Rollouts**, open the trial and check for exceptions. Review the reward, elapsed time and trajectory. The verifier awards `1` only if the file contains exactly `2` followed by a newline.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export.

```bash
./save-results.sh 0.1.1
```

### Build, Deploy, and Run Trial 0.1.2

Use `openai/gpt-5.4-mini` and keep the [count-errors skill](tasks/task-01/0.1.2/environment/skills/count-errors/SKILL.md) available. The [task](tasks/task-01/0.1.2/instruction.md) asks Codex to count lines that start with `ERROR ` in `/app/events.log` and write the count to `/app/count.txt`.

**Step 1.** Enable NextMode for the UDS CLI.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 2.** Build the trial container image using [the provided Dockerfile](tasks/task-01/0.1.2/environment/Dockerfile). Use the version in [task.toml](tasks/task-01/0.1.2/task.toml) as the image tag.

```bash
docker build \
  -f tasks/task-01/0.1.2/environment/Dockerfile \
  -t trial:0.1.2 \
  tasks/task-01/0.1.2/environment/
```

**Step 3.** Build the Zarf package using [the provided Zarf manifest](tasks/task-01/0.1.2/zarf.yaml). It includes the trial image, the resources for the `harbor-trials` namespace and the [task ConfigMap](tasks/task-01/0.1.2/kustomization.yaml) for the Harbor runner.

```bash
uds tools \
  zarf package create tasks/task-01/0.1.2/ \
    --output tasks/task-01/0.1.2/ \
    --confirm
```

**Step 4.** Build the UDS bundle using [the provided bundle definition](tasks/task-01/0.1.2/bundle.uds.hcl).

```bash
uds bundle create \
  ./tasks/task-01/0.1.2/ \
  --unsigned
```

**Step 5.** Deploy the UDS bundle. Wait for any running jobs to finish first. All three versions update the same `harbor-task` ConfigMap.

```bash
uds bundle deploy \
  tasks/task-01/0.1.2/uds-bundle-trial-task-01-amd64-0.1.2.tar.zst \
  --skip-signature-verification \
  --prompt
```

**Step 6.** Wait for the [trial Package](tasks/task-01/0.1.2/environment/uds-package.yaml) to become ready and confirm the runner sees version `0.1.2`. Kubernetes can take a few minutes to refresh the mounted files.

```bash
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready \
  package.uds.dev/harbor-trials --timeout=5m
kubectl exec -n harbor deployment/harbor-runner -- \
  timeout 180 sh -c 'until grep -Fx "version = \"0.1.2\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'
```

**Step 7.** Check the [verifier](tasks/task-01/0.1.2/tests/test.sh) with two built-in agents. Neither calls OpenAI. Expect a reward of `1` for `oracle`, which runs the [reference solution](tasks/task-01/0.1.2/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs finish without exceptions before continuing.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor-runner -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" || break
done
```

**Step 8.** Run Codex. The local shell reads the API key from `~/.env` and passes it to the runner over standard input for this job. This run can incur OpenAI charges.

```bash
(
  source ~/.env || exit 1
  printf '%s\n' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" |
    kubectl exec -i -n harbor deployment/harbor-runner -- sh -c '
      IFS= read -r OPENAI_API_KEY || exit 1
      export OPENAI_API_KEY
      exec harbor run --config /opt/benchmark/harbor.yaml \
        --job-name "trial-0.1.2-$(date -u +%Y%m%dT%H%M%SZ)" \
        --agent codex \
        --model openai/gpt-5.4-mini \
        --skill /opt/benchmark/skills/count-errors
    '
)
```

**Step 9.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job whose name starts with `trial-0.1.2-`. Under **Rollouts**, open the trial and check for exceptions. Review the reward, elapsed time and trajectory. The verifier awards `1` only if the file contains exactly `2` followed by a newline.

**Step 10.** Save the results with [save-results.sh](save-results.sh). Each export copies all jobs in the current runner Pod to a new directory under `~/harbor-results`. The version labels the export.

```bash
./save-results.sh 0.1.2
```

### Compare the Trials

Compare the Codex jobs for `0.1.0` and `0.1.1` to see what changed when the skill became available. Check the trajectory for evidence that Codex read the skill. Compare `0.1.1` and `0.1.2` to see what changed with the model. The task, input log and verifier are identical across versions.

One run per configuration cannot establish reliability. Repeat step 8 while each version is deployed to collect more observations. Save the additional results before replacing the runner Pod.

Keep the viewer on a trusted network. Anyone who can reach the [gateway routes](harbor/uds-package.yaml) can read job results and trajectories. The gateway allows selected GET requests. Keep port 8080 private because the [viewer](harbor/deployment.yaml) runs in the runner container with access to its Kubernetes credentials and writable jobs directory.

## Troubleshooting

**Harbor Viewer does not open.** Check the runner and the Service endpoints. If the health check below succeeds, check the `harbor.uds.dev` mapping on the machine running your browser.

```bash
kubectl rollout status deployment/harbor-runner -n harbor --timeout=5m
kubectl get endpointslices -n harbor -l kubernetes.io/service-name=harbor-viewer
curl -fsS --resolve harbor.uds.dev:443:127.0.0.1 https://harbor.uds.dev/api/health
kubectl logs -n harbor deployment/harbor-runner -c harbor --tail=30
```

**The runner still sees the previous trial version.** Compare the deployed ConfigMap with the mounted file. If the ConfigMap has the wrong version, repeat the Zarf build, bundle build and deployment for the intended version. Otherwise, repeat the wait in step 6.

```bash
kubectl get configmap harbor-task -n harbor -o jsonpath='{.data.task\.toml}'
kubectl exec -n harbor deployment/harbor-runner -- cat /opt/benchmark/task/task.toml
```

**Harbor cannot start a trial Pod.** Check the events for resource or image pull errors. Compare the image in the mounted `task.toml` with the version's `zarf.yaml`. For permission errors, verify that the RoleBinding grants the `harbor-runner` service account in `harbor` access to the `harbor-trials` Role.

```bash
kubectl get events -n harbor-trials --sort-by=.metadata.creationTimestamp
kubectl get secret private-registry -n harbor-trials
kubectl describe rolebinding harbor-trials -n harbor-trials
```

**Harbor reports a trial exception.** Match the job name to the exception path. If the verifier reports `su: Authentication failure`, check that [the job configuration](harbor/harbor.yaml) uses `adapter:NonRootACKEnvironment`. The [adapter](harbor/adapter.py) runs housekeeping commands as the trial user.

```bash
kubectl exec -n harbor deployment/harbor-runner -- \
  find /home/harbor/jobs -name exception.txt -print -exec tail -n 10 {} \;
kubectl exec -n harbor deployment/harbor-runner -- cat /opt/benchmark/harbor.yaml
```

**Codex setup fails with an `apt-get` permission error.** Check that the trial image includes Codex. Substitute the version you built and expect `codex-cli 0.180.0`. If the binary is missing, rebuild the image, package and bundle before deploying again.

```bash
docker run --rm --network none trial:0.1.2 codex --version
```

## Cleaning Up

**Step 1.** Save any remaining jobs before removing Harbor. Deleting the runner Pod deletes its local results. Set `trial_version` to the last version you deployed.

```bash
trial_version=0.1.2
./save-results.sh "$trial_version"
```

**Step 2.** Remove the active trial bundle once, then remove Harbor. All three versions use the same `trial-task-01` package name.

```bash
export CLI_FEATURES=NextMode=true
uds bundle remove \
  "tasks/task-01/$trial_version/uds-bundle-trial-task-01-amd64-$trial_version.tar.zst" \
  --skip-signature-verification \
  --prompt
uds bundle remove \
  harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst \
  --skip-signature-verification \
  --prompt
unset CLI_FEATURES
```

**Step 3.** Delete the namespaces if they are dedicated to this recipe. This also deletes any trial Pods left by interrupted jobs.

```bash
kubectl delete namespace harbor-trials harbor --ignore-not-found
```

**Step 4.** Remove the `harbor.uds.dev` entry from your DNS configuration. If you created an OpenAI API key for this recipe, revoke it and remove it from `~/.env`.

**Step 5.** Optionally remove the local images and archives. Skip any versions you want to keep.

```bash
for version in 0.1.0 0.1.1 0.1.2; do
  trial="tasks/task-01/$version"
  docker image rm "trial:$version"
  rm -f "$trial/zarf-package-trial-task-01-amd64-$version.tar.zst" \
    "$trial/uds-bundle-trial-task-01-amd64-$version.tar.zst"
done
docker image rm harbor:0.31.0
rm -f harbor/zarf-package-harbor-amd64-0.31.0.tar.zst \
  harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst
```
