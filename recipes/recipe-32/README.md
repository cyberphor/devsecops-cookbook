# Deploy Harbor on k3d in WSL using UDS

## Scenario

Your team needs a repeatable process for developing benchmarks for agents. They are currently focused on developing a benchmark that would justify allowing an agent to complete a specific task autonomously (i.e., without a human in the loop). To demonstrate one way of doing this, you decide to deploy Harbor onto a k3d cluster in WSL using the UDS CLI. 

## Ingredients

* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)
* [Install Docker](../setup/README.md#install-docker)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install the UDS CLI](../setup/README.md#install-the-uds-cli)

## Assumptions

This recipe assumes the following:

* You have administrative access to a Kubernetes cluster
* Your current Kubernetes context points to that cluster

## Recipe

**Step 1.** Build the [trial image](task/environment/Dockerfile) from the `recipes/recipe-32` directory. The image contains the sample log. Its tag must match the tag in `docker_image` in the [task configuration](task/task.toml).

```bash
docker buildx build --platform linux/amd64 --load -t count-errors:1.0.0 task/environment
```

**Step 2.** Build the [runner image](image/Dockerfile) from the same directory. The image includes the Harbor CLI and the Kubernetes Python client.

```bash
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

**Step 5.** Enable NextMode in this shell for the `uds tools` and `uds bundle` commands in UDS CLI v0.43.0. Create the Zarf package. Zarf uses [Kustomize](kustomization.yaml) to generate a ConfigMap from the job configuration, task and skill files. The package includes this ConfigMap, both images, the [network policy](network.yaml), the permissions and the Deployment.

```bash
export CLI_FEATURES=NextMode=true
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

### Example. Change the model and skill in Codex

**Step 11.** Store the OpenAI API key in the runner namespace before you deploy the first Codex test. Keep the API key outside the package. Model requests can incur charges.

```bash
key=OPENAI_API_KEY
read -rsp "Enter $key: " token
printf '\n'
printf '%s' "$token" | kubectl create secret generic model-keys -n harbor \
  --from-file="$key=/dev/stdin" --dry-run=client -o yaml |
  kubectl apply --server-side -f -
unset token
```

The runner reads the Secret when its Pod starts.

**Step 12.** Replace only the `agents` list in [harbor.yaml](harbor.yaml). This test uses Codex without a skill.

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
unset CLI_FEATURES
```

**Step 2.** Delete both dedicated namespaces. This removes any trial Pods left by interrupted jobs and the optional `model-keys` Secret.

```bash
kubectl delete namespace harbor-trials harbor --ignore-not-found
```

**Step 3.** If you created an OpenAI API key for this recipe, revoke it.

**Step 4.** Remove the local images and the archives for the selected version. Keep any archives you want to deploy again.

```bash
docker image rm harbor-benchmark:1.0.0 count-errors:1.0.0
rm "zarf-package-harbor-benchmark-amd64-${version}.tar.zst" "$bundle"
```
