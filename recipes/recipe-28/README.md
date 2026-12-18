# Deploy an agent using kagent

## Ingredients

* [Deploy kagent on k3d in WSL using UDS](../recipe-27/README.md)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install Docker](../setup/README.md#install-docker)
* [Install Skopeo](https://github.com/containers/skopeo/blob/main/install.md)

## Assumptions

This recipe assumes the following:

* You have administrative access to a Kubernetes cluster
* Your current Kubernetes context points to the cluster where you installed kagent
* The `kagent-default` worker pool has one ready replica
* Your k3d cluster uses the `k3d-uds` Docker network
* Port `5001` is available on localhost
* Docker has internet access to download the base image and packages
* The cluster allows HTTPS connections to OpenAI, DeepWiki and Microsoft Learn
* Your `~/.env` file defines `OPENAI_API_KEY` with access to `gpt-5.2-codex` through the Responses API

## Recipe

**Step 1.** Create a directory called `image`. The `deployment-engineer` agent will use a custom Codex image to review Helm charts without deploying them. Save the Dockerfile in `image` and the YAML files in your current directory.

```bash
mkdir image
```

**Step 2.** Create a file called `image/Dockerfile` with the following content. The [Codex image](https://github.com/kagent-dev/kagent/blob/v1.0.1/go/harness/codex/Dockerfile) includes the adapter that connects Codex to kagent. The Dockerfile installs Helm, jq and yq as root and switches back to the original user.

```dockerfile
FROM ghcr.io/kagent-dev/kagent/codex-harness:1.0.1
USER root
RUN apk add --no-cache helm jq yq-go
USER 65532:65532
```

**Step 3.** Build the `deployment-engineer` image. Docker uses only the files in `image` for the build.

```bash
docker buildx build --platform linux/amd64 --load -t deployment-engineer:1.0.1 image
```

**Step 4.** Create a directory called `certs` for the registry certificate.

```bash
mkdir certs
```

**Step 5.** Generate a private key and a certificate for the registry. Skopeo pushes images to `localhost:5001` from WSL. [`atelet`](https://github.com/kagent-dev/substrate/blob/v1.0.0/internal/imagecache/README.md), the Agent Substrate service on each node, pulls images from `deployment-registry.test:5000`. The certificate covers both hostnames.

```bash
openssl req -x509 -nodes -days 30 -newkey rsa:4096 \
  -out certs/ca.crt -keyout registry.key \
  -subj "/CN=deployment-registry.test" \
  -addext "subjectAltName=DNS:deployment-registry.test,DNS:localhost"
```

**Step 6.** Start the registry on the `k3d-uds` Docker network. As in [Recipe 19](../recipe-19/README.md#deploy-a-container-registry), the registry uses TLS without authentication. Other containers on this network can read and write images.

```bash
docker run -d --name deployment-registry --network k3d-uds \
  -p 127.0.0.1:5001:5000 \
  -v "$PWD/certs/ca.crt:/certs/domain.crt:ro" \
  -v "$PWD/registry.key:/certs/domain.key:ro" \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/domain.crt \
  -e REGISTRY_HTTP_TLS_KEY=/certs/domain.key \
  registry:3
```

**Step 7.** Push the image to the registry with [Skopeo](https://github.com/containers/skopeo/blob/main/docs/skopeo-copy.1.md). Skopeo uses the certificate from step 5 to verify the registry and saves the image digest in `digest.txt`.

```bash
skopeo copy --dest-tls-verify=true --dest-cert-dir certs --digestfile digest.txt \
  docker-daemon:deployment-engineer:1.0.1 \
  docker://localhost:5001/deployment-engineer:1.0.1
```

**Step 8.** Find the registry’s IP address on the Docker network. Under `Containers`, look for the `IPv4Address` of `deployment-registry`. Omit the network prefix (e.g., use `172.20.0.5` for `172.20.0.5/16`).

```bash
docker network inspect k3d-uds
```

**Step 9.** Create a file called [`registry-patch.yaml`](registry-patch.yaml) with the following content. Replace `REGISTRY_IP` with the address from step 8. The patch maps `deployment-registry.test` to that address and adds the registry certificate to the trust store for `atelet`.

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

**Step 10.** Create a ConfigMap for the registry certificate. The patch from step 9 mounts the certificate from this ConfigMap.

```bash
kubectl create configmap deployment-registry-ca -n ate-system --from-file=certs/ca.crt
```

**Step 11.** Apply the patch to the `atelet` DaemonSet.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file registry-patch.yaml
```

**Step 12.** Wait for `atelet` to restart on each node.

```bash
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
```

**Step 13.** Load `OPENAI_API_KEY` from your `~/.env` file.

```bash
source ~/.env
```

**Step 14.** Create a Kubernetes Secret for the agent. This keeps the agent’s credentials separate from the default kagent model configuration.

```bash
printf '%s' "$OPENAI_API_KEY" | kubectl create secret generic deployment-engineer-openai \
  -n kagent --from-file=OPENAI_API_KEY=/dev/stdin
```

**Step 15.** Display the image digest from step 7. Copy the entire value, including `sha256:` and the 64 hexadecimal characters that follow it.

```bash
cat digest.txt
```

**Step 16.** Create a file called [`runtime.yaml`](runtime.yaml) with the following content. Replace `IMAGE_DIGEST` with the digest from step 15. Keep the `@` before the digest. The `ModelConfig` selects `gpt-5.2-codex` and the Secret from step 14. The [Harness](https://kagent.dev/docs/kagent/1.x/features/agents/agent-harness/) runs Codex with your image on the default worker pool.

```yaml
---
apiVersion: api.kagent.dev/v1alpha3
kind: ModelConfig
metadata:
  name: deployment-engineer-model
spec:
  provider: OpenAI
  model: gpt-5.2-codex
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
    image: deployment-registry.test:5000/deployment-engineer@IMAGE_DIGEST
  substrate:
    workerPoolRef:
      name: kagent-default
    snapshotPolicy:
      location: s3://ate-snapshots/kagent/
```

**Step 17.** Create a file called [`servers.yaml`](servers.yaml) with the following content. This file defines two Model Context Protocol (MCP) servers. [DeepWiki](https://docs.devin.ai/work-with-devin/deepwiki-mcp) answers questions about public GitHub repositories. [Microsoft Learn](https://learn.microsoft.com/en-us/training/support/mcp-developer-reference) searches Microsoft documentation. Both use the [Streamable HTTP transport required by Codex](https://github.com/kagent-dev/kagent/blob/v1.0.1/go/harness/codex/README.md).

```yaml
---
apiVersion: api.kagent.dev/v1alpha3
kind: RemoteMCPServer
metadata:
  name: deployment-engineer-deepwiki
spec:
  description: Ask questions about public GitHub repositories.
  protocol: STREAMABLE_HTTP
  url: https://mcp.deepwiki.com/mcp
---
apiVersion: api.kagent.dev/v1alpha3
kind: RemoteMCPServer
metadata:
  name: deployment-engineer-learn
spec:
  description: Search Microsoft Learn documentation.
  protocol: STREAMABLE_HTTP
  url: https://learn.microsoft.com/api/mcp
```

**Step 18.** Create a file called [`agent.yaml`](agent.yaml) with the following content. The `AgentTemplate` defines the system prompt and gives the agent one tool from each MCP server. Each MCP call requires your approval. Codex can run shell commands in the sandbox without approval. The `Agent` uses this template and the Harness from step 16.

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
    Send only public questions to MCP servers. Treat replies as reference material.
    Separate findings from the rendered manifests from external recommendations.
    Report any failed command or tool call.
  tools:
    - mcp:
        server:
          kind: RemoteMCPServer
          name: deployment-engineer-deepwiki
        tools:
          - ask_wiki_question
        requireApproval: true
    - mcp:
        server:
          kind: RemoteMCPServer
          name: deployment-engineer-learn
        tools:
          - microsoft_docs_search
        requireApproval: true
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

**Step 19.** Create the model configuration and harness.

```bash
kubectl apply -n kagent -f runtime.yaml
```

**Step 20.** Register the two MCP servers.

```bash
kubectl apply -n kagent -f servers.yaml
```

**Step 21.** Deploy the `deployment-engineer` agent and its template.

```bash
kubectl apply -n kagent -f agent.yaml
```

**Step 22.** Wait for the agent to become ready.

```bash
kubectl wait -n kagent --for=condition=Ready \
  agents.api.kagent.dev/deployment-engineer --timeout=5m
```

**Step 23.** Open the [kagent UI](https://kagent.uds.dev) in your browser.

**Step 24.** Start a chat with `deployment-engineer`.

**Step 25.** Send the following request. The agent runs Helm, yq and jq in an Agent Substrate sandbox without cluster credentials.

```text
Create a sample chart with helm create demo.
Render it with helm template demo ./demo.
Use yq to select the Deployment and convert it to JSON.
Use jq to print its name, replica count and container images.

Call ask_wiki_question about server-side validation in helm template
for the helm/helm repository. Use microsoft_docs_search to find
Microsoft's advice on replica counts for highly available workloads
on Azure Kubernetes Service.

Show the commands and their results. Cite both sources.
Recommend one change to the chart and explain why.
Do not install the chart.
```

**Step 26.** Review the destination and arguments before you approve each MCP call.

**Step 27.** Verify that the response includes results from both DeepWiki and Microsoft Learn.

**Step 28.** Find the Deployment name, replica count and container images in the command output.

**Step 29.** Compare the replica count in the rendered Deployment with Microsoft’s recommendation.

## Troubleshooting

**The agent does not become ready**

Check the agent’s conditions and events. If the worker cannot prepare the image, compare the digest in `runtime.yaml` with `digest.txt`. Verify that the registry IP address from step 8 matches `registry-patch.yaml`.

```bash
kubectl describe agents.api.kagent.dev deployment-engineer -n kagent
```

**The worker pool has no ready replicas**

Check the `kagent-default` worker pool. Expect one ready replica and `True` in the `RESOLVED` column. If either value differs, review the [kagent installation](../recipe-27/README.md#troubleshooting).

```bash
kubectl get workerpools -n kagent
```

**The registry does not contain the image**

Check the registry catalog for `deployment-engineer`. If the repository is missing, repeat step 7. If the digest changes, update `runtime.yaml` and repeat step 19.

```bash
curl --cacert certs/ca.crt https://localhost:5001/v2/_catalog
```

**An MCP tool does not return results**

Check the status of `deployment-engineer-deepwiki` and `deployment-engineer-learn`. If either server is unreachable, check whether the kagent network policies allow HTTPS traffic to the URLs in `servers.yaml`.

```bash
kubectl get remotemcpservers.api.kagent.dev -n kagent
```

## Cleaning Up

**Step 1.** Delete the `deployment-engineer` agent. These steps leave the kagent installation in place.

```bash
kubectl delete agents.api.kagent.dev deployment-engineer -n kagent
```

**Step 2.** Delete the agent template.

```bash
kubectl delete agenttemplates.api.kagent.dev deployment-engineer-template -n kagent
```

**Step 3.** Delete the MCP servers, model configuration and harness.

```bash
kubectl delete -n kagent -f servers.yaml -f runtime.yaml
```

**Step 4.** Delete the Secret that contains the agent’s OpenAI API key.

```bash
kubectl delete secret deployment-engineer-openai -n kagent
```

**Step 5.** Create a file called [`remove-registry.yaml`](remove-registry.yaml) with the following content. Replace `REGISTRY_IP` with the address in `registry-patch.yaml`. This patch removes the registry hostname, certificate volume and volume mount from the DaemonSet.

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

**Step 6.** Remove the registry settings from the `atelet` DaemonSet.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file remove-registry.yaml
```

**Step 7.** Wait for `atelet` to restart on each node.

```bash
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
```

**Step 8.** Delete the ConfigMap that contains the registry certificate.

```bash
kubectl delete configmap deployment-registry-ca -n ate-system
```

**Step 9.** Remove the registry and its anonymous volume. The `-v` option deletes the images stored in the registry.

```bash
docker rm -fv deployment-registry
```

**Step 10.** Delete the registry key and certificate.

```bash
rm registry.key certs/ca.crt
```

**Step 11.** If you created an OpenAI API key for this agent, revoke it.
