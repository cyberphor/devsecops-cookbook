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

* Your current working directory is `recipes/recipe-32`
* You have administrative access to a Kubernetes cluster
* Your current Kubernetes context points to that cluster
* You have a default Harbor configuration in [harbor.yaml](harbor.yaml) that runs two built-in Harbor agents, one trial at a time
  * `oracle` runs the [reference solution](task/solution/solve.sh) to check that the verifier accepts the correct answer
  * `nop` leaves the task untouched so you can check that the verifier rejects a missing answer

## Recipe

**Step 1.** Build a Harbor container image using the [Dockerfile defined in the Harbor directory](harbor/Dockerfile). It includes the Harbor CLI and the Kubernetes Python client. Use Harbor version pinned in the Dockerfile as the tag.

```bash
docker build -t harbor:0.31.0 harbor
```

**Step 2.** Build the [trial image](environment/Dockerfile) with the tag in [task.toml](task/task.toml). It includes Codex CLI 0.180.0 and ripgrep for Linux AMD64 so Harbor can run the agent as UID 1000 without installing packages during a trial.

```bash
docker build -t environment:0.1.1 environment
```

**Step 3.** Enable NextMode in this shell for the `uds tools` and `uds bundle` commands in UDS CLI v0.43.0. 

```bash
export CLI_FEATURES=NextMode=true
```

**Step 4.** Create the Zarf package. Zarf uses [Kustomize](kustomization.yaml) to generate a ConfigMap from the job configuration, task and skill files. The package includes this ConfigMap, both images, the [network policy](network.yaml), the permissions and the Deployment.

```bash
uds tools zarf package create . --confirm
```

**Step 5.** Create the UDS bundle from the new package. 

```bash
uds bundle create . --unsigned
```

**Step 6.** Set the shell variable `version` to the bundle version. The baseline uses `0.1.0`. 

```bash
version=0.1.0
bundle="./uds-bundle-harbor-benchmark-amd64-${version}.tar.zst"
```

**Step 7.** Deploy the corresponding bundle. Zarf creates the namespaces and installs the packaged resources. Kustomize includes a hash of the test files in the ConfigMap name. When those files change, Kubernetes replaces the runner Pod. Save the previous results before each deployment.

```bash
uds bundle deploy "$bundle" --skip-signature-verification --prompt
```

**Step 8.** Wait for the runner and viewer to become ready.

```bash
kubectl rollout status deployment/harbor-runner -n harbor --timeout=5m
```

**Step 9.**  Confirm that the [UDS Package](uds-package.yaml) reports `Ready` and lists `harbor.uds.dev` as its endpoint.

```bash
kubectl get packages.uds.dev harbor -n harbor
```

For a browser on the Windows host, add the following line once to `C:\Windows\System32\drivers\etc\hosts` as an administrator. For a browser in WSL, add it to `/etc/hosts` instead.

```text
127.0.0.1 harbor.uds.dev
```

The tenant gateway routes HTTPS requests through the [viewer Service](service.yaml) to port 8080. The [viewer](viewer.py) reads the runner's jobs directory through a read-only mount. Anyone who can reach the gateway can view trial results without signing in. Use this configuration only on a trusted network.

**Step 10.** Display the job configuration that the runner received. Confirm that `environment` contains `import_path: nonroot_ack:NonRootACKEnvironment`. If you see `type: ack`, check that you rebuilt the UDS bundle in step 5 after creating the Zarf package in step 4 and deployed that bundle in step 7.

```bash
kubectl exec -n harbor deployment/harbor-runner -- cat /opt/benchmark/harbor.yaml
```

**Step 11.** Run the test. 

```bash
kubectl exec -n harbor deployment/harbor-runner -- \
  harbor run --config /opt/benchmark/harbor.yaml
```

For version `0.1.0`, expect a reward of `1` for `oracle` and `0` for `nop`. A zero for `nop` means the verifier rejected the missing answer. Resolve any trial errors before you compare rewards.

**Step 12.** Open [Harbor Viewer](https://harbor.uds.dev) and select the job that matches the timestamp in step 11. Select a row under **Rollouts** to see the trial's reward and timing. The baseline agents do not produce model trajectories. Some controls, such as **Delete**, remain visible even though the viewer blocks changes.

After the trials finish, run [save-results.sh](save-results.sh) before replacing the runner Pod. Use the bundle version from step 6.

```bash
./save-results.sh "$version"
```

Each run saves all jobs from the current Pod to a new directory under `~/harbor-results` in WSL and prints the directory path and rewards. The directory name includes the version and UTC timestamp. Earlier copies stay intact. Use the saved files to inspect raw logs and configurations after the Pod is gone.

**Step 13.** Repeat steps 4 through 12 for each row in the table. Change the model and skill in [harbor.yaml](harbor.yaml) and keep the task, verifier and image tags unchanged. Model requests can incur charges.

| Version | `model_name`          | `skills`                                     |
| ------- | --------------------- | -------------------------------------------- |
| `0.1.1` | `openai/gpt-5.4-mini` | `[]`                                         |
| `0.1.2` | `openai/gpt-5.4-mini` | `[/opt/benchmark/skills/count-errors]`       |
| `0.1.3` | `openai/gpt-5.4`      | `[/opt/benchmark/skills/count-errors]`       |

Before the first run, [configure the OpenAI API key](codex/README.md#before-the-first-codex-run) and replace the `agents` list in `harbor.yaml` with the following configuration.

```yaml
agents:
  - name: codex
    model_name: openai/gpt-5.4-mini
    skills: []
```

* Before step 4, set `metadata.version` in [zarf.yaml](zarf.yaml) and [bundle.uds.hcl](bundle.uds.hcl) to the row’s version. Update the package filename in `source` to match.
* In step 6, set `version` to the same value.
* In step 7, use the [Codex deployment command](codex/README.md#deploy-each-codex-version) to pass the key through UDS.

Compare `0.1.1` with `0.1.2` to see how the reward changed when the [count-errors skill](skills/count-errors/SKILL.md) became available. Compare `0.1.2` with `0.1.3` to see how it changed with the model. Codex decides whether to use the skill, and one run per configuration cannot establish an improvement.

## Troubleshooting

**Codex setup fails with `apt-get` and `Permission denied`.** Harbor installs dependencies when it cannot detect Codex. Check that the image from step 2 prints `codex-cli 0.180.0` and that the image tags in `zarf.yaml` and `task/task.toml` match. Rebuild the package and bundle after changing the image.

```bash
docker run --rm --network none environment:0.1.1 codex --version
```

The runner uses LiteLLM's bundled model cost map to avoid fetching pricing data from GitHub. Cost estimates reflect the pricing data shipped with the runner.

**Harbor Viewer does not open.** Check that the Service has a ready endpoint. Test the gateway from WSL without relying on the hosts file. If the health check succeeds, check the hostname mapping on the machine running the browser.

```bash
kubectl get endpointslices -n harbor -l kubernetes.io/service-name=harbor-viewer
curl --resolve harbor.uds.dev:443:127.0.0.1 https://harbor.uds.dev/api/health
kubectl logs -n harbor deployment/harbor-runner -c viewer --tail=30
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

**The verifier reports `su: Authentication failure`.** Harbor 0.31.0 requests root to remove old reward files. The [ACK adapter](nonroot_ack.py) runs those commands as the trial user (UID 1000), who owns the files. Check that step 9 shows `import_path: nonroot_ack:NonRootACKEnvironment`. If it still shows `type: ack`, repeat steps 4 through 10 to package and deploy the adapter.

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

Remove the `harbor.uds.dev` entry from any hosts file you edited in step 8.

**Step 4.** Remove the local images and the archives for the selected version. Keep any archives you want to deploy again.

```bash
docker image rm harbor:0.31.0 environment:0.1.1
rm "zarf-package-harbor-benchmark-amd64-${version}.tar.zst" "$bundle"
```
