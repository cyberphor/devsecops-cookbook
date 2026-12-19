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
* Your k3d cluster has one node called `k3d-uds-server-0` on the `k3d-uds` Docker network
* No other agents or sandboxes use the worker pool
* Port `5001` is available on localhost
* Docker has internet access to download the base image and packages
* The cluster allows HTTPS connections to OpenAI
* Your `~/.env` file defines `OPENAI_API_KEY` with access to `gpt-5.3-codex` through the Responses API

## Recipe

Check your Kubernetes context before you start. If the current context differs from `k3d-uds`, run `kubectl config use-context k3d-uds`. Confirm that the worker pool has one ready replica.

```bash
kubectl config current-context
kubectl get workerpools -n kagent
```

**Prepare the worker storage**

Check the filesystems on the k3d node. If `/var/lib/ate` already uses ext4, go to step 1.

```bash
docker exec k3d-uds-server-0 df -T /var/lib/ate /var/lib/rancher/k3s
```

If `/var/lib/ate` uses overlay and `/var/lib/rancher/k3s` uses ext4, put the worker files on the ext4 volume. The worker needs the same filesystem for the sandbox and its cache. The commands below keep the original directory at `/var/lib/ate.original` and restart the worker. Run them only on an idle cluster. If the `actors` directory contains files, stop here.

```bash
docker exec k3d-uds-server-0 sh -ec '
  cd /var/lib
  test -d ate/actors
  test -z "$(ls -A ate/actors)"
  test ! -e ate.original
  mkdir rancher/k3s/ate
  mv ate ate.original
  ln -s /var/lib/rancher/k3s/ate ate'
kubectl rollout restart -n ate-system daemonset/atelet
kubectl rollout status -n ate-system daemonset/atelet --timeout=5m
kubectl delete pod -n kagent -l ate.dev/worker-pool=kagent-default
kubectl rollout status -n kagent deployment/kagent-default --timeout=5m
```

**Step 1.** Create a directory called `image`. The `deployment-engineer` agent will use a custom Codex image to review Helm charts without deploying them. Save the Dockerfile in `image` and the YAML files in your current directory.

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

**Step 4.** Create a directory called `certs` for the registry certificate.

```bash
mkdir -p certs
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

**Step 16.** Create a file called [`runtime.yaml`](runtime.yaml) with the following content. Replace `IMAGE_DIGEST` with the digest from step 15. Keep the `@` before the digest. The `ModelConfig` selects `gpt-5.3-codex` and the Secret from step 14. The [Harness](https://kagent.dev/docs/kagent/1.x/features/agents/agent-harness/) runs Codex with your image on the default worker pool.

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
    image: deployment-registry.test:5000/deployment-engineer@IMAGE_DIGEST
  substrate:
    workerPoolRef:
      name: kagent-default
    snapshotPolicy:
      location: s3://ate-snapshots/kagent/
```

**Step 17.** Create a file called [`agent.yaml`](agent.yaml) with the following content. The `AgentTemplate` defines the system prompt. Codex can run shell commands in the sandbox without approval. The agent uses this template and the Harness from step 16.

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

**Step 18.** Create a file called [`egress.yaml`](egress.yaml) with the following content. The worker runs outside the Istio mesh. It connects to `atenet-egress` with its own TLS tunnel. This policy lets the gateway accept that tunnel on port `8443`. Istio still requires mutual TLS on the other ports.

```yaml
---
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata:
  name: deployment-engineer-egress
  namespace: ate-system
spec:
  selector:
    matchLabels:
      app: atenet-egress
  mtls:
    mode: STRICT
  portLevelMtls:
    "8443":
      mode: PERMISSIVE
```

**Step 19.** Allow `atenet-egress` to request the agent’s startup configuration from the kagent controller. The first command adds an ingress rule to the UDS Package from Recipe 27. Apply the policy before you add the gateway to the ambient mesh. Run this step once.

```bash
kubectl patch packages.uds.dev kagent -n kagent --type=json -p='[
  {"op":"add","path":"/spec/network/allow/-","value":{
    "direction":"Ingress","selector":{"app.kubernetes.io/component":"controller"},
    "remoteNamespace":"ate-system","remoteSelector":{"app":"atenet-egress"},"port":8083
  }}
]'
kubectl apply -f egress.yaml
kubectl patch deployment atenet-egress -n ate-system --type=merge \
  -p '{"spec":{"template":{"metadata":{"labels":{"istio.io/dataplane-mode":"ambient"}}}}}'
kubectl rollout status deployment/atenet-egress -n ate-system --timeout=5m
```

**Step 20.** Create the model configuration and harness.

```bash
kubectl apply -n kagent -f runtime.yaml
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

**Step 24.** Select **Agents**. Select `deployment-engineer` to start a chat.

**Step 25.** Send the following request. The agent runs Helm, yq and jq in an Agent Substrate sandbox without cluster credentials.

```text
Create a sample chart with helm create demo.
Render it with helm template demo ./demo.
Use yq to select the Deployment and convert it to JSON.
Use jq to print its name, replica count and container images.

Show the commands and the final jq result. Omit the full manifests.
Do not install the chart.
```

**Step 26.** Find the Deployment name, replica count and container images in the command output. Expect `demo`, one replica and `nginx:1.16.0`.

## Troubleshooting

**The agent does not appear in the kagent UI**

Check which cluster contains the agent. If you applied the manifests to another cluster, select the context from Recipe 27. Repeat steps 8 through 22.

```bash
kubectl config get-contexts
kubectl --context k3d-uds get agents.api.kagent.dev -n kagent
```

**Skopeo reports `certificate signed by unknown authority`**

If you generated a new certificate after starting the registry, restart the registry. Verify the certificate before you repeat step 7.

```bash
docker restart deployment-registry
curl --cacert certs/ca.crt https://localhost:5001/v2/
```

**The worker reports `i/o timeout` while it pulls the image**

Check that the registry runs on the same Docker network as the cluster. If the registry stopped, run `docker start deployment-registry`. Compare its address with the address in step 9.

```bash
docker ps -a --filter name=deployment-registry
docker network inspect k3d-uds
```

**The controller reports `GoldenActorCrashed`**

Check the controller logs for `while creating whiteout` and `operation not permitted`. A whiteout marks a file that an image layer removes. The worker cannot create this marker. Check that the final stage in step 2 starts with `FROM scratch`. Repeat steps 3 and 7. Update the digest in `runtime.yaml` and repeat steps 20 through 22.

```bash
kubectl logs -n kagent deployment/kagent-controller | grep 'golden build failed'
```


**The agent does not become ready**

Check the agent’s conditions and events. If the worker cannot prepare the image, compare the digest in `runtime.yaml` with `digest.txt`. Verify that the registry IP address from step 8 matches `registry-patch.yaml`.

```bash
kubectl describe agents.api.kagent.dev deployment-engineer -n kagent
```

**The worker reports `not supported as upperdir` or `invalid cross-device link`**

Check the storage on the k3d node. The first error occurs when the worker tries to write an overlay on another overlay. The second occurs when the worker cannot link files from its cache to the sandbox. Follow **Prepare the worker storage** before you retry the deployment.

```bash
docker exec k3d-uds-server-0 df -T /var/lib/ate/actors /var/lib/ate/sandbox-asset-cache
```

**The Codex harness reports `bootstrap initialization deadline`**

Check the worker logs. If the controller reports a failed wakeup probe on port `8081`, look for the first error from the harness.

```bash
kubectl logs -n kagent deployment/kagent-default | grep -E 'codex harness stopped|egress tunnel'
kubectl logs -n ate-system deployment/atenet-egress | grep GetBootstrapConfig
```

If the gateway reports `grpc.status=14`, check the controller ingress rule and gateway label in step 19. If the worker reports `gateway TLS handshake: EOF`, check the policy from step 18. After a successful request, the gateway logs show `grpc.status=0`.

**OpenAI returns `404 Not Found` when you send a message**

If OpenAI reports that the model does not exist or you cannot access it, check the model in `runtime.yaml`. Select a Codex model that your API key can use with the Responses API. Repeat step 20. Wait for the new revision to become ready. Start a new chat.

**The worker pool has no ready replicas**

Check the `kagent-default` worker pool. Expect one ready replica and `True` in the `RESOLVED` column. If either value differs, review the [kagent installation](../recipe-27/README.md#troubleshooting).

```bash
kubectl get workerpools -n kagent
```

**The documentation build includes the registry key**

If you run this recipe in the cookbook directory, check the generated site before you share it. The `exclude_docs` setting in `zensical.toml` excludes `recipe-28/registry.key` and `recipe-28/certs/`. From the repository root, rebuild the site to remove old copies. The `find` command should return no output.

```bash
uvx zensical build --clean
find site/recipe-28 -name registry.key -o -name ca.crt
```

**The registry does not contain the image**

Check the registry catalog for `deployment-engineer`. If the repository is missing, repeat step 7. If the digest changes, update `runtime.yaml` and repeat step 20.

```bash
curl --cacert certs/ca.crt https://localhost:5001/v2/_catalog
```

## Cleaning Up

These steps leave kagent and the worker storage on the ext4 volume in place.

**Step 1.** Delete your test chats in the kagent UI. Delete the `deployment-engineer` agent.

```bash
kubectl delete agents.api.kagent.dev deployment-engineer -n kagent
```

**Step 2.** Delete the agent template.

```bash
kubectl delete agenttemplates.api.kagent.dev deployment-engineer-template -n kagent
```

**Step 3.** Delete the model configuration and harness.

```bash
kubectl delete -n kagent -f runtime.yaml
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

**Step 11.** Remove the gateway label and policy. Remove only the ingress rule from step 19. The test below checks the seventh rule in the Package from Recipe 27. If the test fails, use `kubectl edit packages.uds.dev kagent -n kagent` to remove the matching rule.

```bash
kubectl patch deployment atenet-egress -n ate-system --type=merge \
  -p '{"spec":{"template":{"metadata":{"labels":{"istio.io/dataplane-mode":null}}}}}'
kubectl rollout status deployment/atenet-egress -n ate-system --timeout=5m
kubectl delete -f egress.yaml
kubectl patch packages.uds.dev kagent -n kagent --type=json -p='[
  {"op":"test","path":"/spec/network/allow/6","value":{
    "direction":"Ingress","selector":{"app.kubernetes.io/component":"controller"},
    "remoteNamespace":"ate-system","remoteSelector":{"app":"atenet-egress"},"port":8083
  }},
  {"op":"remove","path":"/spec/network/allow/6"}
]'
```

**Step 12.** If you created an OpenAI API key for this agent, revoke it.
