# Declare a kagent Agent with Codex, a Custom Image and MCP Servers

## Ingredients

* [Deploy kagent on k3d in WSL using UDS](../recipe-27/README.md#recipe)
* [Install Docker](../setup/README.md#install-docker) with Buildx
* Install curl and OpenSSL
* [Install Skopeo](https://github.com/containers/skopeo/blob/main/install.md)
* Reserve port `5001` on localhost
* Get an OpenAI API key with access to `gpt-5.2-codex` through the Responses API

Use a trusted local cluster. As in [Recipe 19](../recipe-19/README.md#deploy-a-container-registry), the registry uses TLS without authentication. Other containers on the k3d network can read and write images.

The image build requires internet access. The cluster needs HTTPS access to OpenAI, DeepWiki and Microsoft Learn. Model calls can incur charges. Use only public examples in the chat and in tool calls.

## Recipe

Create a kagent agent called `deployment-engineer` to review a Helm chart before deployment. Codex runs Helm, yq and jq in an Agent Substrate sandbox without cluster credentials. The agent uses two Model Context Protocol (MCP) servers to look up deployment guidance.

Leave the kagent UI port forward running in the first WSL shell. Open a second WSL shell for this recipe.

**Step 1.** Define a temporary working directory.

```bash
work=$(mktemp -d)
```

**Step 2.** Save the kubeconfig for the `k3d-uds` context in the temporary working directory.

```bash
kubectl config view --raw --minify --context=k3d-uds > "$work/config"
```

**Step 3.** Set the `KUBECONFIG` environment variable for this shell.

```bash
export KUBECONFIG="$work/config"
```

**Step 4.** Verify that your current Kubernetes context is `k3d-uds`.

```bash
kubectl config current-context
```

**Step 5.** Verify that the `kagent-default` worker pool has one ready replica.

```bash
kubectl get workerpools -n kagent
```

**Step 6.** Change to the temporary working directory.

```bash
cd "$work"
```

**Step 7.** Display the path to your working directory.

```bash
pwd
```

Save the YAML files in this directory.

### Build the Codex Image

**Step 8.** Create a directory called `image`.

```bash
mkdir image
```

**Step 9.** Create a file called `image/Dockerfile` with the following content.

```dockerfile
FROM ghcr.io/kagent-dev/kagent/codex-harness:1.0.1
USER root
RUN apk add --no-cache helm jq yq-go
USER 65532:65532
```

The [Codex image](https://github.com/kagent-dev/kagent/blob/v1.0.1/go/harness/codex/Dockerfile) includes the adapter that connects Codex to kagent. The Dockerfile installs Helm, jq and yq as root and restores the original user.

**Step 10.** Build the `deployment-engineer` image.

```bash
docker buildx build --platform linux/amd64 --load -t deployment-engineer:1.0.1 image
```

Docker uses only the files in `image`. The kubeconfig and registry key stay outside the build.

### Deploy a Container Registry

**Step 11.** Create a directory called `certs`.

```bash
mkdir certs
```

**Step 12.** Generate a private key and a certificate for both registry addresses.

```bash
openssl req -x509 -nodes -days 30 -newkey rsa:4096 \
  -out certs/ca.crt -keyout registry.key \
  -subj "/CN=deployment-registry.test" \
  -addext "subjectAltName=DNS:deployment-registry.test,DNS:localhost"
```

Skopeo pushes images to `localhost:5001` from WSL. [Atelet](https://github.com/kagent-dev/substrate/blob/v1.0.0/internal/imagecache/README.md) pulls them from `deployment-registry.test:5000` inside the cluster.

**Step 13.** Start the registry on the `k3d-uds` Docker network.

```bash
docker run -d --name deployment-registry --network k3d-uds \
  -p 127.0.0.1:5001:5000 \
  -v "$PWD/certs/ca.crt:/certs/domain.crt:ro" \
  -v "$PWD/registry.key:/certs/domain.key:ro" \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/domain.crt \
  -e REGISTRY_HTTP_TLS_KEY=/certs/domain.key \
  registry:3
```

**Step 14.** Push the image to the registry with [Skopeo](https://github.com/containers/skopeo/blob/main/docs/skopeo-copy.1.md).

```bash
skopeo copy --dest-tls-verify=true --dest-cert-dir certs --digestfile digest.txt \
  docker-daemon:deployment-engineer:1.0.1 \
  docker://localhost:5001/deployment-engineer:1.0.1
```

**Step 15.** Verify that the registry contains the `deployment-engineer` repository.

```bash
curl --cacert certs/ca.crt https://localhost:5001/v2/_catalog
```

**Step 16.** Display the image digest that Skopeo saved in `digest.txt`.

```bash
cat digest.txt
```

The digest starts with `sha256:` followed by 64 hexadecimal characters.

### Configure Atelet

**Step 17.** Find the IP address of the registry on the `k3d-uds` network.

```bash
docker network inspect k3d-uds
```

Under `Containers`, find the `IPv4Address` for `deployment-registry`. If the value is `172.20.0.5/16`, use `172.20.0.5`.

**Step 18.** Save [registry-patch.yaml](registry-patch.yaml) in your working directory.

**Step 19.** Replace `REGISTRY_IP` in `registry-patch.yaml` with the IP address of the registry.

**Step 20.** Create a ConfigMap for the registry certificate.

```bash
kubectl create configmap deployment-registry-ca -n ate-system --from-file=certs/ca.crt
```

**Step 21.** Apply the patch to the Atelet DaemonSet.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file registry-patch.yaml
```

The patch maps `deployment-registry.test` to the registry IP address and adds the certificate to Atelet's trust store.

**Step 22.** Wait for Atelet to restart on each node.

```bash
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
```

### Create the Agent

**Step 23.** Enter your OpenAI API key at the prompt.

```bash
read -rsp 'OpenAI API key: ' key
```

**Step 24.** Create a separate Kubernetes Secret for the agent.

```bash
printf '%s' "$key" | kubectl create secret generic deployment-engineer-openai \
  -n kagent --from-file=OPENAI_API_KEY=/dev/stdin
```

**Step 25.** Remove the API key from the shell variable.

```bash
unset key
```

**Step 26.** Save [runtime.yaml](runtime.yaml) in your working directory.

**Step 27.** Replace `IMAGE_DIGEST` in `runtime.yaml` with the entire value from `digest.txt`, including `sha256:`.

**Step 28.** Create the `ModelConfig` and [Harness](https://kagent.dev/docs/kagent/1.x/features/agents/agent-harness/) resources.

```bash
kubectl apply -n kagent -f runtime.yaml
```

The `ModelConfig` selects `gpt-5.2-codex` and the new Secret. The Harness runs Codex with your image and the default worker pool.

**Step 29.** Save [servers.yaml](servers.yaml) in your working directory.

**Step 30.** Register the two MCP servers.

```bash
kubectl apply -n kagent -f servers.yaml
```

[DeepWiki](https://docs.devin.ai/work-with-devin/deepwiki-mcp) answers questions about public GitHub repositories. [Microsoft Learn](https://learn.microsoft.com/en-us/training/support/mcp-developer-reference) searches Microsoft documentation. Both use the [Streamable HTTP transport required by Codex](https://github.com/kagent-dev/kagent/blob/v1.0.1/go/harness/codex/README.md).

**Step 31.** Save [agent.yaml](agent.yaml) in your working directory.

**Step 32.** Review the system prompt and the two tools in the `AgentTemplate`.

Each MCP call requires your approval. Codex can run shell commands in the sandbox without approval.

**Step 33.** Create the agent and its template.

```bash
kubectl apply -n kagent -f agent.yaml
```

**Step 34.** Wait for the agent to become ready.

```bash
kubectl wait -n kagent --for=condition=Ready \
  agents.api.kagent.dev/deployment-engineer --timeout=5m
```

### Review a Helm Chart

**Step 35.** Open the [kagent UI](http://localhost:8082).

**Step 36.** Start a chat with `deployment-engineer`.

**Step 37.** Send the following request.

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

**Step 38.** Review the destination and arguments before you approve each MCP call.

**Step 39.** Verify that both tools returned results.

**Step 40.** Find the Deployment name, replica count and container images in the command output.

**Step 41.** Compare the replica count with Microsoft's recommendation.

## Troubleshooting

**Step 1.** If the agent does not become ready, check its conditions and events.

```bash
kubectl describe agents.api.kagent.dev deployment-engineer -n kagent
```

**Step 2.** Check the status of both MCP servers.

```bash
kubectl get remotemcpservers.api.kagent.dev -n kagent
```

If the worker cannot prepare the image, compare the digest in `runtime.yaml` with `digest.txt`. Check that the registry is running and its IP address matches `registry-patch.yaml`.

## Cleaning Up

Run these commands in the second WSL shell. They leave the kagent installation in place.

**Step 1.** Delete the agent.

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

**Step 4.** Delete the Secret that contains the OpenAI API key.

```bash
kubectl delete secret deployment-engineer-openai -n kagent
```

**Step 5.** Save [remove-registry.yaml](remove-registry.yaml) in your working directory.

**Step 6.** Replace `REGISTRY_IP` in `remove-registry.yaml` with the IP address from `registry-patch.yaml`.

**Step 7.** Remove the registry settings from Atelet.

```bash
kubectl patch daemonset atelet -n ate-system --type=strategic --patch-file remove-registry.yaml
```

**Step 8.** Wait for Atelet to restart on each node.

```bash
kubectl rollout status daemonset/atelet -n ate-system --timeout=5m
```

**Step 9.** Delete the ConfigMap that contains the registry certificate.

```bash
kubectl delete configmap deployment-registry-ca -n ate-system
```

**Step 10.** Remove the registry and its anonymous volume.

```bash
docker rm -fv deployment-registry
```

**Step 11.** Delete the registry key, certificate and temporary kubeconfig.

```bash
rm registry.key certs/ca.crt config
```

**Step 12.** If you created an API key for this exercise, revoke it.

**Step 13.** Close the second WSL shell.
