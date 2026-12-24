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

### Build, Deploy, and Start the First Trial

**Step 3.** Build the container image for the first trial using [the provided Dockerfile](tasks/task-01/0.1.0/environment/Dockerfile). A trial is an agent's attempt to complete a task. A task, in this context, includes an instruction, environment to execute the instruction, and verifier to evaluate whether or not the instruction was executed. 

```bash
docker build \
  -f tasks/task-01/0.1.0/Dockerfile \
  -t trial:0.1.0 \
  tasks/task-01/0.1.0/
```

**Step 4.** Create the Zarf package. [Zarf](zarf.yaml) includes both images, the [Secret template](harbor/secret.yaml), the [Deployment](harbor/deployment.yaml) and a UDS Package for each namespace. Zarf applies the Deployment manifest directly.

* The [runner Package](harbor/uds-package.yaml) exposes Harbor Viewer and lets the runner use the Kubernetes API to manage trial Pods.
* The [trial Package](environment/uds-package.yaml) exposes no services. It allows Pods labeled `app: harbor-trial` to reach `api.openai.com` over TLS on port 443 through the UDS egress waypoint. [Harbor](harbor/harbor.yaml) runs these Pods with the [harbor-trial service account](environment/service-account.yaml) and leaves its Kubernetes token unmounted.

```bash
for package in . tasks/task-01/*/; do
  (cd "$package" && uds tools zarf package create . --confirm) || break
done
```

**Step 5.** Create the UDS bundle. The [bundle definition](bundle.uds.hcl) includes the [values template](harbor/values.yaml) that maps `openai_api_key` to `openaiApiKey` at deployment.

```bash
for package in . tasks/task-01/*/; do
  (cd "$package" && uds bundle create . --unsigned) || break
done
```

**Step 6.** Select the bundle you just built. The version comes from [zarf.yaml](zarf.yaml) and must match the version and package filename in [bundle.uds.hcl](bundle.uds.hcl). The current version is `0.1.3`.

```bash
version=$(awk '$1 == "version:" {print $2; exit}' zarf.yaml)
bundle="./uds-bundle-harbor-amd64-${version}.tar.zst"
trial_version=0.1.0
trial="tasks/task-01/$trial_version"
trial_bundle="$trial/uds-bundle-trial-task-01-amd64-${trial_version}.tar.zst"
ls -l "$bundle" "$trial_bundle"
```

**Step 7.** Deploy the bundle with the OpenAI API key. As in [Recipe 28](../recipe-28/README.md), UDS reads the entire file passed to `file()`. Copy only the key from `~/.env` into a temporary file beside `config.uds.hcl`. The subshell removes the file on exit. The `sensitive()` function masks the key in UDS diagnostics but does not encrypt it.

If you are replacing an existing runner, save its results first. The runner reads the `model-keys` Secret when its Pod starts. Redeploying with a new key alone requires a runner restart.

```bash
(
  set -e
  source ~/.env
  umask 077
  set -C
  printf '%s' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" > harbor/api.key
  trap 'rm -f harbor/api.key' EXIT
  uds bundle deploy "$bundle" --config harbor/config.uds.hcl \
    --skip-signature-verification --prompt
  uds bundle deploy "$trial_bundle" --skip-signature-verification --prompt
)
```

**Step 8.** Wait for the runner and viewer to become ready.

```bash
kubectl rollout status deployment/harbor-runner -n harbor --timeout=5m
kubectl exec -n harbor deployment/harbor-runner -- \
  timeout 180 sh -c 'until grep -Fxq "version = \"$1\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done' sh "$trial_version"
```

**Step 9.** Wait for both UDS Packages to report `Ready` before running trials. Only the runner Package should list an endpoint, `harbor.uds.dev`.

```bash
kubectl wait -n harbor --for=jsonpath='{.status.phase}'=Ready package.uds.dev/harbor --timeout=5m
kubectl wait -n harbor-trials --for=jsonpath='{.status.phase}'=Ready package.uds.dev/harbor-trials --timeout=5m
kubectl get packages.uds.dev harbor -n harbor
```

For a browser on the Windows host, add the following line once to `C:\Windows\System32\drivers\etc\hosts` as an administrator. For a browser in WSL, add it to `/etc/hosts` instead.

```text
127.0.0.1 harbor.uds.dev
```

The [viewer container](harbor/deployment.yaml) runs Harbor’s built-in `harbor view` command on port 8080 with a read-only mount of the jobs directory. The [UDS Package](harbor/uds-package.yaml) routes selected GET requests through the [viewer Service](harbor/service.yaml). Anyone who can reach the gateway can read trial results and trajectories without signing in.

Use this configuration only on a trusted network. The native viewer uses `--dangerously-allow-remote` and can launch commands if accessed directly. Keep port 8080 behind the gateway. The viewer receives neither the runner's API key nor its Kubernetes token.

**Step 10.** Check the [job configuration](harbor/harbor.yaml) and confirm the runner received a nonempty API key without printing it. Look for `name: codex`, `model_name: openai/gpt-5.4-mini`, `skills: []` and `import_path: nonroot_ack:NonRootACKEnvironment`.

```bash
kubectl exec -n harbor deployment/harbor-runner -- cat /opt/benchmark/harbor.yaml
kubectl exec -n harbor deployment/harbor-runner -- \
  sh -c 'test -n "$OPENAI_API_KEY" && echo "OPENAI_API_KEY is set"'
```

**Step 11.** Check the verifier with two built-in agents. Each command overrides the configured agent for one job. Neither agent calls OpenAI.

```bash
for agent in oracle nop; do
  kubectl exec -n harbor deployment/harbor-runner -- \
    harbor run --config /opt/benchmark/harbor.yaml --agent "$agent" || break
done
```

Expect a reward of `1` for `oracle`, which runs the [reference solution](task/solution/solve.sh), and `0` for `nop`, which leaves the task untouched. Check that both jobs have zero exceptions before running Codex.

**Step 12.** Run Codex with the smaller model and no skill. Each invocation creates a new job and can incur OpenAI charges.

```bash
model=openai/gpt-5.4-mini
skills=()
kubectl exec -n harbor deployment/harbor-runner -- \
  harbor run --config /opt/benchmark/harbor.yaml \
    --agent codex --model "$model" "${skills[@]}"
```

**Step 13.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job that matches the timestamp in step 12. Under **Rollouts**, select the trial to inspect its reward, timing and trajectory. Check for exceptions before comparing rewards. The native UI shows controls such as **Delete** and **Launch**. The gateway blocks these actions and direct file downloads.

**Step 14.** Repeat steps 12 and 13 for each remaining row. Replace the first two lines in step 12 with the assignments in the table. The model and skill apply to that invocation only. Keep the same deployment, task and verifier for all three runs.

| Run | Model assignment | Skill assignment |
| --- | --- | --- |
| First | `model=openai/gpt-5.4-mini` | `skills=()` |
| Second | `model=openai/gpt-5.4-mini` | `skills=(--skill /opt/benchmark/skills/count-errors)` |
| Third | `model=openai/gpt-5.4` | `skills=(--skill /opt/benchmark/skills/count-errors)` |

Compare the first two jobs to see how the reward changed when the [count-errors skill](skills/count-errors/SKILL.md) became available. Compare the last two to see how it changed with the model. Codex decides whether to use the skill. One run per configuration cannot establish an improvement.

The viewer shows all jobs from the current Pod. Before replacing or deleting it, run [save-results.sh](save-results.sh) to save the jobs, raw logs and configurations in WSL. Each export creates a new directory under `~/harbor-results` and prints the path and rewards.

```bash
./save-results.sh "$version"
```

When you change files copied by the [runner Dockerfile](harbor/Dockerfile), give the runner image a new tag in step 1, both containers in [deployment.yaml](harbor/deployment.yaml) and [zarf.yaml](zarf.yaml). Update the package and bundle versions and the package filename in [bundle.uds.hcl](bundle.uds.hcl). Repeat step 1 and steps 4 through 11. Changing only the model or selecting a skill already in the image requires no rebuild.

## Troubleshooting

**UDS reports an unknown function named `sensitive`.** Check `type -a uds`. If Homebrew's v0.39.0 appears before v0.43.0 in `~/.local/bin`, select the newer installation in this shell and repeat step 3.

```bash
export PATH="$HOME/.local/bin:$PATH"
hash -r
```

**Step 10 shows `oracle` and `nop` instead of Codex.** Check that the bundle selected in step 6 matches the package you built. Check the runner image tag, then repeat step 1 and steps 4 through 10 with the current files. An older `0.1.0` bundle contains the original baseline configuration.

**Codex setup fails with `apt-get` and `Permission denied`.** Harbor installs dependencies when it cannot detect Codex. Check that the image from step 2 prints `codex-cli 0.180.0` and that the image tags in `zarf.yaml` and `task/task.toml` match. Rebuild the package and bundle after changing the image.

```bash
docker run --rm --network none "trial:$trial_version" codex --version
```

The runner uses LiteLLM's bundled model cost map to avoid fetching pricing data from GitHub. Cost estimates reflect the pricing data shipped with the runner.

**Harbor Viewer does not open.** Check that the Service has a ready endpoint. Test the gateway from WSL without relying on the hosts file. If the health check succeeds, check the hostname mapping on the machine running the browser.

```bash
kubectl get endpointslices -n harbor -l kubernetes.io/service-name=harbor-viewer
curl --resolve harbor.uds.dev:443:127.0.0.1 https://harbor.uds.dev/api/health
kubectl logs -n harbor deployment/harbor-runner -c harbor --tail=30
```

**The Harbor runner Pod stays in the Pending state.** Check the events for insufficient CPU or memory.

```bash
kubectl describe pod -n harbor -l app=harbor-runner
```

**Harbor reports a trial error.** Locate the exception file in the job directory. Use the job name from the Harbor CLI output to identify the failed trial.

```bash
kubectl exec -n harbor deployment/harbor-runner -- \
  find /home/harbor/jobs -name exception.txt -print -exec tail -n 10 {} \;
```

**The verifier reports `su: Authentication failure`.** Harbor 0.31.0 requests root to remove old reward files. The [ACK adapter](harbor/nonroot_ack.py) runs those commands as the trial user (UID 1000), who owns the files. Check that step 10 shows `import_path: nonroot_ack:NonRootACKEnvironment`. If it still shows `type: ack`, rebuild the runner image with the adapter in step 1, then repeat steps 4 through 10 with the new tag.

**Harbor cannot start a trial Pod.** Inspect the events in the trial namespace. For an image pull error, compare the tag in `task.toml` with the image in `zarf.yaml`.

```bash
kubectl get events -n harbor-trials --sort-by=.metadata.creationTimestamp
kubectl get secret private-registry -n harbor-trials
```

If Kubernetes reports a permissions error, check the [Role](environment/role.yaml) and [RoleBinding](environment/role-binding.yaml) that grant the runner access to trial Pods.

```bash
kubectl describe rolebinding harbor-trials -n harbor-trials
```

## Cleaning Up

**Step 1.** Remove the UDS bundle. This deletes the Pod and its local results.

```bash
uds bundle remove "$trial_bundle" --skip-signature-verification --prompt
uds bundle remove "$bundle" \
  --skip-signature-verification --prompt
unset CLI_FEATURES
```

**Step 2.** Delete both dedicated namespaces. This removes any trial Pods left by interrupted jobs and the `model-keys` Secret.

```bash
kubectl delete namespace harbor-trials harbor --ignore-not-found
```

**Step 3.** If you created an OpenAI API key for this recipe, revoke it.

Remove the `harbor.uds.dev` entry from any hosts file you edited in step 9.

**Step 4.** Remove the local images and the archives for the selected version. Keep any archives you want to deploy again.

```bash
docker image rm "harbor:$version" "trial:$trial_version"
rm "$trial/zarf-package-trial-task-01-amd64-${trial_version}.tar.zst" "$trial_bundle"
rm "zarf-package-harbor-amd64-${version}.tar.zst" "$bundle"
```
