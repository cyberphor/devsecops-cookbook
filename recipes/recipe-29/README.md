# Deploy an agent using kagent and UDS

## Ingredients

* [Deploy kagent on k3d in WSL using UDS](../recipe-28/README.md)
* [Install UDS CLI v0.43.0](https://github.com/defenseunicorns/uds-cli/releases/tag/v0.43.0)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install Docker](../setup/README.md#install-docker)
* [Install Skopeo](https://github.com/containers/skopeo/blob/main/install.md)

## Assumptions

This recipe assumes the following:

* You have administrative access to a Kubernetes cluster
* Your current Kubernetes context points to the cluster where you installed kagent
* The `kagent` namespace contains the kagent controller and a UDS Package called `kagent`
* Agent Substrate runs in the `ate-system` namespace
* The `kagent-default` worker pool has at least one ready replica on a Linux AMD64 node
* The worker sandbox and its cache share a filesystem that supports OverlayFS and hard links
* The worker runs outside the Istio ambient mesh
* The `atenet-egress` gateway can retrieve the agent’s startup configuration from the kagent controller
* You can push images to an OCI registry with Skopeo
* The worker nodes can pull the agent image from the registry
* You know the URL of the kagent UI
* You use Bash to run the commands in this recipe
* Docker has internet access to download the base image and packages
* The cluster allows HTTPS connections to OpenAI
* Your `~/.env` file defines `OPENAI_API_KEY` with access to `gpt-5.3-codex` through the Responses API

## Recipe

**Step 1.** Create a directory called `image`. The `deployment-engineer` agent you are preparing to deploy will use a custom Codex image to review Helm charts without deploying them. Save the Dockerfile in `image` and the YAML and HCL files in your current directory.

```bash
mkdir -p image
```

**Step 2.** Create a file called `image/Dockerfile` with the following content. The [Codex image](https://github.com/kagent-dev/kagent/blob/v1.0.1/go/harness/codex/Dockerfile) includes the adapter that connects Codex to kagent. The first stage installs Helm, jq and yq. The second stage copies the complete filesystem into an empty image. This removes the layer deletion markers that prevent the worker from preparing the image.

```dockerfile
FROM ghcr.io/kagent-dev/kagent/codex-harness:1.0.1 AS harness
USER root
RUN apk add --no-cache helm jq yq-go

FROM scratch
COPY --from=harness / /
USER 65532:65532
WORKDIR /data
EXPOSE 80 8081
ENTRYPOINT ["/usr/local/bin/kagent-codex"]
```

**Step 3.** Build the `deployment-engineer` image. Docker uses only the files in `image` for the build.

```bash
docker buildx build --platform linux/amd64 --load -t deployment-engineer:1.0.1 image
```

**Step 4.** If you use k3d and need a registry, follow [Deploy a Local Container Registry Using Docker](../recipe-19/README.md). If you use that registry, go to step 5.

For an existing registry, replace `registry.example.com/team/deployment-engineer` with the repository your worker nodes can access. Omit the protocol, tag and digest.

```bash
IMAGE_REPOSITORY=registry.example.com/team/deployment-engineer
PUSH_REPOSITORY="$IMAGE_REPOSITORY"
SKOPEO_OPTIONS=()
```

Continue with step 11.

**Step 5.** Connect the local registry to the [k3d network](../recipe-21/README.md#connect-a-local-registry-to-k3d). For the cluster from Recipe 28, use `k3d-uds`. Copy the registry’s IP address.

**Step 6.** Create a file called [`registry-patch.yaml`](registry-patch.yaml) with the following content. Replace `REGISTRY_IP` with the address from step 5. The patch maps `deployment-registry.test` to this address and mounts the registry certificate for `atelet`.

```yaml
---
spec:
  template:
    spec:
      hostAliases:
        - ip: "REGISTRY_IP"
          hostnames: ["deployment-registry.test"]
      volumes:
        - name: deployment-registry-ca
          configMap:
            name: deployment-registry-ca
      containers:
        - name: atelet
          volumeMounts:
            - name: deployment-registry-ca
              mountPath: /etc/ssl/certs/deployment-registry.crt
              subPath: ca.crt
              readOnly: true
```

**Step 7.** Create a ConfigMap for the registry certificate. Run this command from the `recipe-29` directory.

```bash
kubectl create configmap deployment-registry-ca -n ate-system --from-file=../recipe-19/certs/ca.crt
```

**Step 8.** Apply the patch from step 6 to the `atelet` DaemonSet.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file registry-patch.yaml
```

**Step 9.** Wait for `atelet` to restart on each node.

```bash
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
```

**Step 10.** Set the repository addresses. Skopeo pushes the image through the host port. Agent Substrate pulls it over the Docker network.

```bash
IMAGE_REPOSITORY=deployment-registry.test:5000/deployment-engineer
PUSH_REPOSITORY=localhost:5001/deployment-engineer
SKOPEO_OPTIONS=(--dest-cert-dir ../recipe-19/certs)
```

**Step 11.** Push the image to the registry with [Skopeo](https://github.com/containers/skopeo/blob/main/docs/skopeo-copy.1.md). Skopeo saves the image digest in `digest.txt`. Save the repository name in `repository.txt` for UDS.

```bash
skopeo copy --dest-tls-verify=true "${SKOPEO_OPTIONS[@]}" --digestfile digest.txt \
  docker-daemon:deployment-engineer:1.0.1 \
  "docker://${PUSH_REPOSITORY}:1.0.1"
printf '%s' "$IMAGE_REPOSITORY" > repository.txt
```

**Step 12.** Load `OPENAI_API_KEY` from your `~/.env` file.

```bash
source ~/.env
```

**Step 13.** Create a Kubernetes Secret for the agent. This keeps the agent’s credentials separate from the default kagent model configuration.

```bash
printf '%s' "$OPENAI_API_KEY" | kubectl create secret generic deployment-engineer-openai \
  -n kagent --from-file=OPENAI_API_KEY=/dev/stdin
```

**Step 14.** Display the image digest from step 11. Confirm that it starts with `sha256:` followed by 64 hexadecimal characters. Keep `digest.txt` in your current directory.

```bash
cat digest.txt
```

**Step 15.** Create a file called [`runtime.yaml`](runtime.yaml) with the following content. Leave both template expressions in the image reference. Zarf supplies the repository and digest when you deploy the bundle. The `ModelConfig` selects `gpt-5.3-codex` and the Secret from step 13. The [Harness](https://kagent.dev/docs/kagent/1.x/features/agents/agent-harness/) runs Codex with your image on the default worker pool. Replace `s3://ate-snapshots/kagent/` with the snapshot location for your installation.

```yaml
---
apiVersion: api.kagent.dev/v1alpha3
kind: ModelConfig
metadata:
  name: deployment-engineer-model
spec:
  provider: OpenAI
  model: gpt-5.3-codex
  apiKeySecret: deployment-engineer-openai
  apiKeySecretKey: OPENAI_API_KEY
  openAI:
    apiFormat: responses
---
apiVersion: api.kagent.dev/v1alpha3
kind: Harness
metadata:
  name: deployment-engineer-codex
spec:
  codex: {}
  workload:
    image: "{{ .Values.imageRepository }}@{{ .Values.imageDigest }}"
  substrate:
    workerPoolRef:
      name: kagent-default
    snapshotPolicy:
      location: s3://ate-snapshots/kagent/
```

**Step 16.** Create a file called [`agent.yaml`](agent.yaml) with the following content. The `AgentTemplate` defines the system prompt. Codex can run shell commands in the sandbox without approval. The agent uses this template and the Harness from step 15.

```yaml
---
apiVersion: api.kagent.dev/v1alpha3
kind: AgentTemplate
metadata:
  name: deployment-engineer-template
spec:
  modelConfig:
    name: deployment-engineer-model
  systemPrompt: |
    Review Helm charts for Kubernetes deployments.
    Use Helm to render charts, yq to select resources and jq to summarize them.
    Work only in your local workspace. Never deploy resources.
    Report any failed command.
---
apiVersion: api.kagent.dev/v1alpha3
kind: Agent
metadata:
  name: deployment-engineer
spec:
  template:
    ref:
      name: deployment-engineer-template
  harnessRef:
    name: deployment-engineer-codex
```

**Step 17.** Create a file called [`zarf.yaml`](zarf.yaml) with the following content. The `runtime` component checks for the Secret from step 13 and installs the model configuration and harness from step 15. The `agent` component installs the agent template and agent from step 16. Zarf waits up to five minutes for the agent to become ready.

```yaml
---
apiVersion: zarf.dev/v1beta1
kind: ZarfPackageConfig
metadata:
  name: deployment-engineer
  version: 1.0.1
components:
  - name: runtime
    actions:
      onDeploy:
        before:
          - cmd: kubectl get secret deployment-engineer-openai -n kagent -o name
    manifests:
      - name: runtime
        namespace: kagent
        enableTemplating: true
        files:
          - runtime.yaml
  - name: agent
    manifests:
      - name: agent
        namespace: kagent
        files:
          - agent.yaml
    actions:
      onDeploy:
        onSuccess:
          - cmd: |
              kubectl wait -n kagent --for=condition=Ready \
                agents.api.kagent.dev/deployment-engineer --timeout=5m
```

**Step 18.** Create a file called [`values.yaml`](values.yaml) with the following content. UDS maps `image_repository` and `image_digest` to the Zarf values `imageRepository` and `imageDigest`. The Harness template from step 15 uses both values. You will create `config.uds.hcl` in step 23.

```yaml
imageRepository: '{{ .vars.image_repository }}'
imageDigest: '{{ .vars.image_digest }}'
```

**Step 19.** Enable [UDS CLI Next](https://github.com/defenseunicorns/uds-cli/tree/v0.43.0#cli-modes) in this shell. Verify that `uds version` reports `v0.43.0`.

```bash
export CLI_FEATURES=NextMode=true
uds version
```

**Step 20.** Create the Zarf package from the directory that contains `zarf.yaml`, `runtime.yaml` and `agent.yaml`. The package contains the Harness template. The agent image stays in the registry.

```bash
uds tools zarf package create . --confirm
```

**Step 21.** Create a file called [`bundle.uds.hcl`](bundle.uds.hcl) with the following content. This file tells UDS to include the Zarf package from step 20 and the `values.yaml` template from step 18 in the bundle.

```hcl
uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "deployment-engineer"
  version = "1.0.1"
}

package "deployment-engineer" {
  source       = "./zarf-package-deployment-engineer-amd64-1.0.1.tar.zst"
  values_files = ["values.yaml"]
  signature_verification {
    verify = false
  }
}
```

**Step 22.** Create the UDS bundle from the local Zarf package. Use this unsigned bundle only in a trusted test environment.

```bash
uds bundle create . --unsigned
```

**Step 23.** Create a file called [`config.uds.hcl`](config.uds.hcl) with the following content. At deployment, the UDS [`file()` function](https://github.com/defenseunicorns/uds-cli/blob/v0.43.0/docs/reference/next/helper-functions.mdx#filepath) reads `repository.txt` and `digest.txt` from step 11. Keep both files in the same directory as `config.uds.hcl`.

```hcl
variables = {
  image_repository = file("repository.txt")
  image_digest     = file("digest.txt")
}
```

If you created the agent with `kubectl apply`, see **Helm reports `invalid ownership metadata`** under Troubleshooting before you continue.

**Step 24.** Deploy the UDS bundle with the configuration file. Confirm the deployment when prompted.

```bash
uds bundle deploy ./uds-bundle-deployment-engineer-amd64-1.0.1.tar.zst \
  --config config.uds.hcl --skip-signature-verification --prompt
```

**Step 25.** Verify that Zarf manages all four resources. Confirm that the agent reports `True` in the `READY` column.

```bash
kubectl get modelconfigs,harnesses,agenttemplates,agents.api.kagent.dev -n kagent \
  -l zarf.dev/package=deployment-engineer
```

**Step 26.** Open the kagent UI in your browser.

**Step 27.** Select **Agents**. Select `deployment-engineer` to start a chat.

**Step 28.** Send the following request. The agent runs Helm, yq and jq in an Agent Substrate sandbox without cluster credentials.

```text
Create a sample chart with helm create demo.
Render it with helm template demo ./demo.
Use yq to select the Deployment and convert it to JSON.
Use jq to print its name, replica count and container images.

Show the commands and the final jq result. Omit the full manifests.
Do not install the chart.
```

**Step 29.** Find the Deployment name, replica count and container images in the command output. Expect `demo`, one replica and `nginx:1.16.0`.

Keep the agent running to [diagnose a Helm chart in Recipe 30](../recipe-30/README.md) or [repair a Deployment in Recipe 31](../recipe-31/README.md).

## Troubleshooting

**Helm reports `invalid ownership metadata`**

If you created the agent with `kubectl apply`, Helm can report `invalid ownership metadata`. UDS may report `failed to deploy package` without the Helm error. Check the four resources before you transfer ownership.

```bash
kubectl get -n kagent modelconfig/deployment-engineer-model harness/deployment-engineer-codex \
  agenttemplate/deployment-engineer-template agents.api.kagent.dev/deployment-engineer --show-labels
```

Use the following command only for the four resources you created manually for this recipe. If another Helm release manages them, stop here. Run this command once after step 23. Then continue with step 24. Removing the bundle also removes the resources you transfer.

```bash
uds tools zarf package deploy ./zarf-package-deployment-engineer-amd64-1.0.1.tar.zst \
  --set-values imageRepository="$(cat repository.txt)" \
  --set-values imageDigest="$(cat digest.txt)" --take-ownership --confirm
```

**UDS reports `unknown command` or `unable to unmarshal the secret`**

If UDS does not recognize `bundle` or `tools`, repeat step 19 in the current shell. If UDS reports `unable to unmarshal the secret` when you remove the bundle, check your UDS CLI version. Use v0.43.0 and repeat the command.

```bash
type -a uds
uds version
```

**Zarf rejects `required` or `after`**

Check the API version in `zarf.yaml`. The `zarf.dev/v1beta1` package in step 17 uses `onDeploy.onSuccess` for the readiness check. Omit `required` from both components.

**The agent does not appear in the kagent UI**

Check your Kubernetes context. Confirm that the kagent UI connects to the same cluster.

```bash
kubectl config current-context
kubectl get agents.api.kagent.dev -n kagent
```

If the context points to another cluster, select the context for your kagent installation. Check the agent again.

**The agent still uses the previous image or configuration**

If you changed the repository, update the settings from step 4 or 10. Repeat step 11. If you rebuilt the image, repeat step 11 to update `digest.txt`. If you changed `agent.yaml` or `runtime.yaml`, repeat steps 20 and 22 to rebuild the package and bundle. Repeat steps 24 and 25 to deploy the bundle and verify the agent.

**The worker cannot pull the image**

Check that the worker nodes can resolve the registry hostname and trust its certificate. If the registry requires authentication, verify that the worker has permission to pull the image. If you use Recipe 19 with k3d, compare the [registry IP address](../recipe-21/README.md#connect-a-local-registry-to-k3d) with the address in `registry-patch.yaml`.

**The controller reports `GoldenActorCrashed`**

Check the controller logs for `while creating whiteout` and `operation not permitted`. A whiteout marks a file that an image layer removes. The worker cannot create this marker. Check that the final stage in step 2 starts with `FROM scratch`. Repeat steps 3, 11, 24 and 25.

```bash
kubectl logs -n kagent deployment/kagent-controller | grep 'golden build failed'
```

**The agent does not become ready**

Check the agent’s conditions and events. If the worker cannot prepare the image, compare the digest in the deployed Harness with `digest.txt`. Compare the repository in the image reference with `repository.txt`.

```bash
kubectl describe agents.api.kagent.dev deployment-engineer -n kagent
kubectl get harness deployment-engineer-codex -n kagent -o jsonpath='{.spec.workload.image}{"\n"}'
```

**The worker reports `not supported as upperdir` or `invalid cross-device link`**

Check that the filesystem supports OverlayFS. Verify that the sandbox and cache use the same filesystem.

If you use the single-node cluster from Recipe 28, check the filesystems on the k3d node.

```bash
docker exec k3d-uds-server-0 df -T /var/lib/ate /var/lib/rancher/k3s
```

If `/var/lib/ate` uses overlay and `/var/lib/rancher/k3s` uses ext4, put worker files on the ext4 volume. The worker needs the same filesystem for the sandbox and its cache. Run these commands only on an idle cluster. They keep the original directory at `/var/lib/ate.original`. If the `actors` directory contains files, stop here.

```bash
docker exec k3d-uds-server-0 sh -ec '
  cd /var/lib
  test -d ate/actors
  test -z "$(ls -A ate/actors)"
  test ! -e ate.original
  mkdir rancher/k3s/ate
  mv ate ate.original
  ln -s /var/lib/rancher/k3s/ate ate'
```

If the command succeeds, restart `atelet` and the worker.

```bash
kubectl rollout restart -n ate-system daemonset/atelet
kubectl rollout status -n ate-system daemonset/atelet --timeout=5m
kubectl delete pod -n kagent -l ate.dev/worker-pool=kagent-default
kubectl rollout status -n kagent deployment/kagent-default --timeout=5m
```

Confirm that both directories use the same filesystem.

```bash
docker exec k3d-uds-server-0 df -T /var/lib/ate/actors /var/lib/ate/sandbox-asset-cache
```

Repeat steps 24 and 25 of the recipe.

**The Codex harness reports `bootstrap initialization deadline`**

Check the worker logs. If the controller reports a failed wakeup probe on port `8081`, look for the first error from the harness.

```bash
kubectl logs -n kagent deployment/kagent-default | grep -E 'codex harness stopped|egress tunnel'
kubectl logs -n ate-system deployment/atenet-egress | grep GetBootstrapConfig
```

If you see `grpc.status=14` or `gateway TLS handshake: EOF`, check the [gateway configuration in Recipe 28](../recipe-28/README.md#troubleshooting). After a successful request, the gateway logs show `grpc.status=0`.

**OpenAI returns `404 Not Found` when you send a message**

If OpenAI reports that the model does not exist or you cannot access it, check the model in `runtime.yaml`. Select a Codex model that your API key can use with the Responses API. Repeat steps 20, 22 and 24. Wait for the new revision to become ready. Start a new chat.

**The worker pool has no ready replicas**

Check the `kagent-default` worker pool. Expect at least one ready replica and `True` in the `RESOLVED` column. If either value differs, review the [kagent installation](../recipe-28/README.md#troubleshooting).

```bash
kubectl get workerpools -n kagent
```

## Cleaning Up

If you completed Recipe 31, [clean up its resources first](../recipe-31/README.md#cleaning-up). The second agent uses this recipe’s model configuration and harness.

These steps leave kagent and Agent Substrate in place. They do not delete images from an existing registry.

**Step 1.** Delete your test chats in the kagent UI. From the directory where you built the bundle, remove it from the cluster. UDS removes the agent, template, harness and model configuration.

```bash
export CLI_FEATURES=NextMode=true
uds bundle remove ./uds-bundle-deployment-engineer-amd64-1.0.1.tar.zst \
  --skip-signature-verification --prompt
```

If you plan to deploy the bundle again, stop here. Leave the registry running.

**Step 2.** Delete the Secret that contains the agent’s OpenAI API key.

```bash
kubectl delete secret deployment-engineer-openai -n kagent
```

**Step 3.** If you created an OpenAI API key for this agent, revoke it.

**Step 4.** If you skipped steps 5 through 10 of the recipe, stop here.

Create a file called [`remove-registry.yaml`](remove-registry.yaml) with the following content. Replace `REGISTRY_IP` with the address in `registry-patch.yaml`.

```yaml
---
spec:
  template:
    spec:
      hostAliases:
        - ip: "REGISTRY_IP"
          $patch: delete
      volumes:
        - name: deployment-registry-ca
          $patch: delete
      containers:
        - name: atelet
          volumeMounts:
            - mountPath: /etc/ssl/certs/deployment-registry.crt
              $patch: delete
```

**Step 5.** Apply the patch. Wait for `atelet` to restart before you delete the ConfigMap.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file remove-registry.yaml
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
kubectl delete configmap deployment-registry-ca -n ate-system
```

**Step 6.** If you connected the registry in step 5 of the recipe, [disconnect it from the k3d network](../recipe-21/README.md#cleaning-up). If no other recipe uses the registry, follow [Cleaning Up in Recipe 19](../recipe-19/README.md#cleaning-up).
