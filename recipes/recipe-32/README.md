# Deploy Harbor on k3d in WSL using UDS

## Ingredients

* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)
* [Install Docker](../setup/README.md#install-docker)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install UDS CLI v0.43.0](https://github.com/defenseunicorns/uds-cli/releases/tag/v0.43.0)
* For the optional example, get an [OpenAI API key](https://platform.openai.com/api-keys) or an [Anthropic API key](https://console.anthropic.com/settings/keys) for the selected harness

## Assumptions

This recipe assumes the following:

* You run the commands in the same Bash shell from the cookbook’s `recipes/recipe-32` directory in WSL 2
* You have administrative access to the Linux AMD64 k3d cluster from [Recipe 23](../recipe-23/README.md)
* Your current Kubernetes context points to that cluster
* The cluster has at least two available CPUs, 4 GiB of available memory and 10 GiB of available ephemeral storage
* You can reserve the `harbor` and `harbor-trials` namespaces for this recipe
* Docker and Zarf use the same Docker daemon in WSL
* For the optional example, the trial Pods can download the selected harness and reach its model provider

## Scenario

A team wants to benchmark an agent that counts errors in a log. Before you evaluate the agent, how do you know the benchmark can detect a missing answer?

Run the same [Harbor](https://docs.harborframework.com/getting-started/quick-start) task twice with different agents. Both trials use the same [instructions](task/instruction.md) and [sample log](task/environment/Dockerfile).

* The `oracle` agent runs the [reference solution](task/solution/solve.sh). It counts both occurrences of `ERROR timeout`.
* The `nop` agent takes no action. It leaves the answer file absent.

The [verifier](task/tests/test.sh) awards one point for a file that contains `2` followed by a newline. It awards zero points for an incorrect or missing file. Neither agent requires a model API key.

The [Deployment](deployment.yaml) keeps a runner Pod available for Harbor CLI commands. Harbor’s [`ack` backend](https://github.com/harbor-framework/harbor/blob/main/src/harbor/environments/ack.py) uses the Kubernetes API to create a separate Pod on k3d for each trial. You need no cloud sandbox account or Docker socket in the Pod.

The [runner service account](runner.yaml) can create, inspect and delete Pods and execute commands in [`harbor-trials`](trials.yaml). The [Harbor job configuration](harbor.yaml) runs the trial containers as a non-root user without privileged mode or a mounted service account token. Use trusted tasks on a dedicated test cluster. Trial Pods can still make outbound network connections.

## Recipe

**Step 1.** Verify that your current Kubernetes context points to the cluster from Recipe 23.

```bash
kubectl config current-context
kubectl get nodes
```

**Step 2.** Build both images in WSL. The [runner image](image/Dockerfile) includes the Harbor CLI and the Kubernetes Python client. The [trial image](task/environment/Dockerfile) contains the sample log. Its image tag must match `docker_image` in the [task configuration](task/task.toml).

```bash
docker buildx build --platform linux/amd64 --load -t count-errors:1.0.0 task/environment
docker buildx build --platform linux/amd64 --load -t harbor-benchmark:1.0.0 image
```

**Step 3.** Select the test in [harbor.yaml](harbor.yaml). For the first package, keep the two baseline agents. Harbor runs one trial at a time.

```yaml
agents:
  - name: oracle
  - name: nop
n_concurrent_trials: 1
```

**Step 4.** Assign a version to the test. The first test uses `1.0.0`. For each new test, update these three fields together.

| File | Field | First test |
| --- | --- | --- |
| [zarf.yaml](zarf.yaml) | `metadata.version` | `1.0.0` |
| [bundle.uds.hcl](bundle.uds.hcl) | `metadata.version` | `"1.0.0"` |
| [bundle.uds.hcl](bundle.uds.hcl) | Package `source` | `"./zarf-package-harbor-benchmark-amd64-1.0.0.tar.zst"` |

Keep the image tags when only the test changes. If you change a Dockerfile, rebuild that image with a new tag. Update its tag in `zarf.yaml` and either `deployment.yaml` or `task/task.toml`.

**Step 5.** Create the Zarf package. Zarf uses [Kustomize](kustomization.yaml) to generate a ConfigMap from the job configuration, task and skill files. The package includes this ConfigMap, both images, the [network policy](network.yaml), the permissions and the Deployment.

```bash
uds tools zarf package create . --confirm
```

**Step 6.** Create the UDS bundle from the new package. This recipe uses unsigned bundles on the test cluster.

```bash
uds bundle create . --unsigned
```

**Step 7.** Set `version` to the version from step 4. Deploy the corresponding bundle.

```bash
version=1.0.0
bundle="./uds-bundle-harbor-benchmark-amd64-${version}.tar.zst"
uds bundle deploy "$bundle" --skip-signature-verification --prompt
```

Zarf creates the namespaces and installs the packaged resources. Kustomize includes a hash of the test files in the ConfigMap name. When those files change, Kubernetes replaces the runner Pod. Save the previous results before each deployment.

**Step 8.** Wait for the Harbor runner Pod to become ready. Display the job configuration that the runner received.

```bash
kubectl rollout status deployment/harbor-runner -n harbor --timeout=5m
kubectl exec -n harbor deployment/harbor-runner -- cat /opt/benchmark/harbor.yaml
```

**Step 9.** Run the packaged test. Deployment alone does not start a model session.

```bash
kubectl exec -n harbor deployment/harbor-runner -- \
  harbor run --config /opt/benchmark/harbor.yaml
```

For version `1.0.0`, expect a reward of `1` for `oracle` and `0` for `nop`. A zero for `nop` means the verifier rejected the missing answer. Resolve any trial errors before you compare rewards.

**Step 10.** Copy the results to a versioned directory in WSL before you deploy the next package.

```bash
results=$(mktemp -d -t "harbor-${version}.XXXXXX")
kubectl exec -n harbor deployment/harbor-runner -- tar -C /home/harbor -cf - jobs |
  tar xf - -C "$results"
printf '%s\n' "$results"
find "$results" -name reward.txt -print -exec cat {} \;
```

### Example. Change the model, harness and skill

**Step 11.** Store the OpenAI API key in the runner namespace before you deploy the first Codex test. Keep provider keys outside the package. Model requests can incur charges.

```bash
key=OPENAI_API_KEY
read -rsp "Enter $key: " token
printf '\n'
printf '%s' "$token" | kubectl create secret generic model-keys -n harbor \
  --from-file="$key=/dev/stdin" --dry-run=client -o yaml |
  kubectl apply --server-side -f -
unset token
```

The runner reads the Secret when its Pod starts. If you change providers, update the Secret before deploying the new test.

**Step 12.** Replace only the `agents` list in [harbor.yaml](harbor.yaml). Harbor calls the harness an agent. This test uses Codex without a skill.

```yaml
agents:
  - name: codex
    model_name: openai/gpt-5.4-mini
    skills: []
```

Repeat steps 4 through 10 with version `1.0.1`. Keep the task and verifier unchanged.

**Step 13.** Enable the [count-errors skill](skills/count-errors/SKILL.md). Replace `skills: []` with the following entry under the same agent.

```yaml
    skills:
      - /opt/benchmark/skills/count-errors
```

Repeat steps 4 through 10 with version `1.0.2`. Compare the reward with version `1.0.1`. Harbor [makes the skill available](https://docs.harborframework.com/jobs/skills) to the agent. The agent decides whether to use it. One pair of trials cannot establish whether the skill improves performance.

**Step 14.** Change only `model_name` to `openai/gpt-5.4`. Keep the skill enabled. Repeat steps 4 through 10 with version `1.0.3`.

**Step 15.** To try Claude Code, repeat step 11 with `key=ANTHROPIC_API_KEY` and your Anthropic key. Replace the `agents` list with the following configuration.

```yaml
agents:
  - name: claude-code
    model_name: anthropic/claude-sonnet-4-6
    skills:
      - /opt/benchmark/skills/count-errors
```

Repeat steps 4 through 10 with version `1.0.4`. This test changes both the harness and model. You cannot attribute a change in reward to the harness alone.

## Troubleshooting

**The Harbor runner Pod stays in the Pending state.** Check the events for insufficient CPU or memory.

```bash
kubectl describe pod -n harbor -l app=harbor-runner
```

**Harbor reports a trial error.** Locate the exception file in the job directory. Use the job name from the Harbor CLI output to identify the failed trial.

```bash
kubectl exec -n harbor deployment/harbor-runner -- find /home/harbor/jobs -name exception.txt
```

**Harbor cannot start a trial Pod.** Inspect the events in the trial namespace. For an image pull error, compare the tag in `task.toml` with the image in `zarf.yaml`.

```bash
kubectl get events -n harbor-trials --sort-by=.metadata.creationTimestamp
kubectl get secret private-registry -n harbor-trials
```

If Kubernetes reports a permissions error, inspect the RoleBinding for the runner.

```bash
kubectl describe rolebinding harbor-trials -n harbor-trials
```

## Cleaning Up

**Step 1.** Remove the UDS bundle. This deletes the Pod and its local results.

```bash
uds bundle remove "$bundle" \
  --skip-signature-verification --prompt
```

**Step 2.** Delete both dedicated namespaces. This removes any trial Pods left by interrupted jobs and the optional model provider Secret.

```bash
kubectl delete namespace harbor-trials harbor --ignore-not-found
```

**Step 3.** Revoke any model provider keys you created for this recipe.

**Step 4.** Remove the local images and the archives for the selected version. Keep any archives you want to deploy again.

```bash
docker image rm harbor-benchmark:1.0.0 count-errors:1.0.0
rm "zarf-package-harbor-benchmark-amd64-${version}.tar.zst" "$bundle"
```
