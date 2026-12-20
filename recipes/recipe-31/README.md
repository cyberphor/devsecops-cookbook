# Deploy an autonomous software deployment engineer using kagent and UDS

## Ingredients

* [Deploy an agent using kagent and UDS](../recipe-29/README.md)
* [Install Docker](../setup/README.md#install-docker)
* [Install Helm](../setup/README.md#install-helm)
* [Install the kagent CLI](../setup/README.md#install-kagent-cli)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install Node, NPM, and NPX](../setup/README.md#install-node-npm-and-npx)
* [Install yq v4](https://github.com/mikefarah/yq)

## Assumptions

This recipe assumes the following:

* You have administrative access to the single-node Linux AMD64 k3d test cluster from [Recipe 28](../recipe-28/README.md)
* Your current Kubernetes context points to that cluster
* UDS Core runs Pepr in the `pepr-system` namespace
* The `deployment-engineer-model` model configuration and `deployment-engineer-codex` harness from Recipe 29 are available in `kagent`
* You use Helm 4, the Linux AMD64 kagent CLI 1.0.1 and Node.js 22.19 or later
* You run the commands from the cookbook’s `recipes/recipe-31` directory in the same Bash shell
* You can use `squidfall` as a dedicated test namespace without an autoscaler or GitOps reconciler

## Scenario

A developer sets `replicaCounts: 3` in [`faulty.yaml`](faulty.yaml). The [Deployment template](chart/templates/deployment.yaml) reads `replicaCount`, so Helm uses the [default of one replica](chart/values.yaml). Kubernetes can report a successful rollout with `1/1` ready. [Recipe 30](../recipe-30/README.md) shows how to diagnose this typo in the kagent UI.

In this recipe, the [agent instructions](agent.yaml) specify that `squidfall-demo` requires three replicas. The following actions occur automatically after deployment.

1. A [Pepr capability](pepr/capabilities/deployments.ts) watches Deployments in `squidfall`. When Kubernetes saves a new Deployment or generation, Pepr sends its identifiers to a new `squidfall-engineer` session.
2. The agent reads the live Deployment through `k8s_get_resource_yaml`. It checks the UID, generation and Helm release annotations before acting.
3. If `squidfall-demo` requests one replica, the agent calls `k8s_scale` once. It reads the Deployment again to verify three ready, available and updated replicas.

The [Pepr watch](https://docs.pepr.dev/examples/action/watch/) sees changes that Kubernetes saves. It cannot see local Helm rendering errors, rejected writes or upgrades that leave the Deployment unchanged. To track every Helm attempt, also collect the deployment pipeline’s start and completion events.

## Recipe

**Step 1.** Verify that your current Kubernetes context points to the single-node k3d cluster from Recipe 28.

```bash
kubectl config current-context
kubectl get nodes
```

**Step 2.** Verify that UDS Core installed the PeprStore custom resource definition.

```bash
kubectl get crd peprstores.pepr.dev
```

**Step 3.** Verify that the `deployment-engineer` agent from Recipe 29 reports `True` in the `READY` column.

```bash
kubectl get agents -n kagent
```

If you already deployed `squidfall-demo` with this recipe, go to step 36.

**Step 4.** Create the `squidfall` namespace. Each matching Deployment change in this namespace can start a paid model session.

```bash
kubectl create namespace squidfall
```

**Step 5.** Create a temporary directory for the build. This keeps the TLS credentials that Pepr generates outside the cookbook.

```bash
lab=$(mktemp -d)
```

**Step 6.** Copy the [Pepr module](pepr/pepr.ts) to the temporary directory. The module follows the capability structure in [Recipe 26](../recipe-26/README.md).

```bash
cp -R pepr "$lab/pepr"
```

**Step 7.** Install the module dependencies from the [lockfile](pepr/package-lock.json).

```bash
(cd "$lab/pepr" && npm ci --ignore-scripts)
```

**Step 8.** Build the Pepr module. Pepr writes the compiled module and the Kubernetes manifest to `$lab/pepr/dist`.

```bash
(
  cd "$lab/pepr" &&
  npx pepr build -M scoped -i docker.io/library/squidfall-pepr:1
)
```

**Step 9.** Prepare the Docker build directory with the [Dockerfile](watcher/Dockerfile) and the Linux AMD64 kagent CLI. The watcher uses the CLI to start agent sessions.

```bash
mkdir "$lab/image"
cp watcher/Dockerfile "$lab/image/"
cp "$(command -v kagent)" "$lab/image/kagent"
```

**Step 10.** Build the Pepr watcher image.

```bash
docker buildx build --platform linux/amd64 --load -t squidfall-pepr:1 \
  "$lab/image"
```

**Step 11.** Pull the nginx image for `squidfall-demo`.

```bash
nginx=quay.io/nginx/nginx-unprivileged:1.31.6-alpine
docker pull --platform linux/amd64 "$nginx"
```

**Step 12.** Get the image names that Zarf assigns to the watcher and application Pods. The server dry runs do not start Pods.

```bash
watcher=docker.io/library/squidfall-pepr:1
watcher_ref=$(kubectl run watcher-check -n pepr-system --restart=Never \
  --image="$watcher" --dry-run=server -o jsonpath='{.spec.containers[0].image}')
nginx_ref=$(kubectl run nginx-check -n squidfall --restart=Never \
  --image="$nginx" --dry-run=server -o jsonpath='{.spec.containers[0].image}')
printf '%s\n' "$watcher_ref" "$nginx_ref"
```

**Step 13.** Tag both images with the names from step 12.

```bash
docker tag "$watcher" "$watcher_ref"
docker tag "$nginx" "$nginx_ref"
```

**Step 14.** Import both images into the k3d node’s containerd image store.

```bash
node=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')
docker save "$watcher_ref" "$nginx_ref" | docker exec -i "$node" ctr -n k8s.io images import -
```

If you recreate the node, repeat steps 12 through 14. For a multi-node deployment, distribute the images through Zarf.

**Step 15.** Get the IPv4 addresses of the node and the Kubernetes Service.

```bash
node_ip=$(kubectl get node "$node" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
service_ip=$(kubectl get service kubernetes -n default -o jsonpath='{.spec.clusterIP}')
```

**Step 16.** Create a copy of [`mcp.yaml`](mcp.yaml) with the addresses from step 15. The network policy uses these addresses to allow access to the Kubernetes API.

```bash
sed -e "s/NODE_IP/$node_ip/" -e "s/SERVICE_IP/$service_ip/" \
  mcp.yaml > "$lab/mcp.yaml"
```

**Step 17.** Apply the [admission policy](policy.yaml). It permits the MCP ServiceAccount to scale only `squidfall-demo` in `squidfall` from one replica to three.

```bash
kubectl apply -f policy.yaml
```

**Step 18.** Deploy the dedicated MCP server with the file from step 16. Its Role permits the ServiceAccount to read Deployments in `squidfall` and patch only the scale subresource of `squidfall-demo`.

```bash
kubectl apply -f "$lab/mcp.yaml"
```

**Step 19.** Wait for the MCP server to become ready.

```bash
kubectl rollout status deployment/squidfall-mcp -n kagent --timeout=2m
```

**Step 20.** Wait for kagent to accept the `squidfall-mcp` RemoteMCPServer.

```bash
kubectl wait -n kagent --for=condition=Accepted remotemcpserver/squidfall-mcp --timeout=2m
```

**Step 21.** Verify that kagent discovered both `k8s_get_resource_yaml` and `k8s_scale`.

```bash
kubectl get remotemcpserver squidfall-mcp -n kagent \
  -o jsonpath='{range .status.discoveredTools[*]}{.name}{"\n"}{end}' | grep -E '^k8s_(get_resource_yaml|scale)$'
```

**Step 22.** Deploy the [`squidfall-engineer` agent](agent.yaml). Its AgentTemplate binds only the two tools from step 21. kagent infers the MCP destination from the binding. Restrict access to this agent because it can call both tools without approval.

```bash
kubectl apply -f agent.yaml
```

**Step 23.** Wait for kagent to prepare the agent’s snapshot.

```bash
kubectl wait -n kagent --for=condition=Ready agents.api.kagent.dev/squidfall-engineer --timeout=5m
```

**Step 24.** Apply only the ServiceAccount and TLS Secret from the Pepr manifest you generated in step 8. The complete manifest grants cluster-wide permissions and includes the shared `pepr-system` namespace.

```bash
yq 'select(.kind == "ServiceAccount" or .metadata.name == "pepr-squidfall-tls")' \
  "$lab/pepr/dist/pepr-module-squidfall.yaml" | kubectl apply -f -
```

**Step 25.** Create the [PeprStore resources](watcher/stores.yaml). The watcher records the Deployment UID and generation to filter status updates and avoid replaying unchanged objects after a restart.

```bash
kubectl create -f watcher/stores.yaml
```

**Step 26.** Apply the [watcher permissions](watcher/access.yaml). The watcher can list and watch Deployments only in `squidfall`. The network policies allow the watcher to reach the kagent controller on port `8083`.

```bash
kubectl apply -f watcher/access.yaml
```

**Step 27.** Create a ConfigMap with the Pepr module you compiled in step 8.

```bash
kubectl create configmap pepr-squidfall-code -n pepr-system \
  --from-file=events.js="$lab/pepr/dist/pepr-squidfall.js"
```

**Step 28.** Deploy the [Pepr watcher](watcher/watcher.yaml).

```bash
kubectl apply -f watcher/watcher.yaml
```

**Step 29.** Wait for the watcher to become ready before installing the chart.

```bash
kubectl rollout status deployment/pepr-squidfall-watcher -n pepr-system --timeout=2m
```

**Step 30.** Render the chart with [`faulty.yaml`](faulty.yaml). Expect `replicas: 1`.

```bash
helm template squidfall-demo ./chart -n squidfall -f faulty.yaml | grep replicas
```

**Step 31.** Install the Helm release. Use client-side apply to avoid a Helm 4 ownership conflict on `spec.replicas`. Pepr starts the agent session automatically.

```bash
helm install squidfall-demo ./chart -n squidfall -f faulty.yaml --server-side=false
```

**Step 32.** Follow the watcher logs. Look for `Session created` and `Agent report` with the same session ID. Press `Ctrl+C` after the report.

```bash
kubectl logs -n pepr-system deployment/pepr-squidfall-watcher --since=2m -f
```

Scaling advances the Deployment generation. Expect the agent to verify that `status.observedGeneration` matches the new generation.

**Step 33.** Check the replica count in the Helm release. Expect `replicas: 1`.

```bash
helm get manifest squidfall-demo -n squidfall | grep replicas
```

**Step 34.** Check the live Deployment. Expect `3/3` in the `READY` column.

```bash
kubectl get deployment squidfall-demo -n squidfall
```

The agent changes only the live Deployment. A later Helm upgrade can restore the incorrect count until the developer corrects the values file.

**Step 35.** Check the MCP server logs. Expect a read, one scale operation and at least one more read.

```bash
kubectl logs -n kagent deployment/squidfall-mcp --since=5m | grep 'executing command'
```

**Step 36.** Upgrade the release with the same faulty values.

```bash
helm upgrade squidfall-demo ./chart -n squidfall -f faulty.yaml --server-side=false
```

**Step 37.** Verify that the watcher starts one new session and the agent restores three replicas. Press `Ctrl+C` after the report.

```bash
kubectl logs -n pepr-system deployment/pepr-squidfall-watcher --since=1m -f
```

Expect `Checkpoint only` for the scale event. The watcher skips replica-only changes that `kubectl` owns through the scale subresource. A manual `kubectl scale` can also match this filter.

**Step 38.** Change an annotation on the healthy Deployment to start a new session.

```bash
kubectl annotate deployment squidfall-demo -n squidfall squidfall.test/check=healthy --overwrite
```

**Step 39.** Verify that the agent reports three replicas without a scale operation. Press `Ctrl+C` after the report.

```bash
kubectl logs -n pepr-system deployment/pepr-squidfall-watcher --since=1m -f
```

**Step 40.** Request five replicas with the MCP ServiceAccount in a server dry run.

```bash
kubectl patch deployment squidfall-demo -n squidfall --subresource=scale \
  --type=merge -p '{"spec":{"replicas":5}}' --dry-run=server \
  --as=system:serviceaccount:kagent:squidfall-mcp
```

Expect a denial from `squidfall-mcp-scale`. The live Deployment should still have three replicas. The dry run should not start a session.

## Troubleshooting

**Pepr starts no session**

Check the watcher logs and the Deployment generation. A dry run or an unchanged generation does not start a session. The first watch records existing Deployments without invoking the agent.

```bash
kubectl logs -n pepr-system deployment/pepr-squidfall-watcher --tail=30
kubectl get peprstore pepr-squidfall-store -n pepr-system -o yaml
kubectl get deployment squidfall-demo -n squidfall -o jsonpath='{.metadata.generation}'
```

If dispatch fails, check the watcher’s access to the kagent controller on port 8083. Pepr records the generation before dispatch. Restarting the watcher does not guarantee a retry. After correcting the cause, change the annotation in step 38 to a new value.

**The agent cannot scale the Deployment**

Check the MCP logs. The tool uses `kubectl scale`, which needs `patch` on `deployments/scale`. Expect `yes` for the demo and `no` for another Deployment.

```bash
kubectl logs -n kagent deployment/squidfall-mcp --tail=30
kubectl auth can-i patch deployment/squidfall-demo --subresource=scale \
  -n squidfall --as=system:serviceaccount:kagent:squidfall-mcp
kubectl auth can-i patch deployment/other --subresource=scale \
  -n squidfall --as=system:serviceaccount:kagent:squidfall-mcp
```

**The Deployment requests three replicas but fewer are ready**

Inspect the Pod events for image pull errors. Compare the Pod image with the node cache. If Zarf changed the reference, repeat steps 12 through 14.

```bash
kubectl describe pods -n squidfall -l app=squidfall-demo
docker exec "$node" crictl images
```

## Cleaning Up

**Step 1.** After active agent sessions finish, remove the Pepr watcher.

```bash
kubectl delete -f watcher/watcher.yaml
```

**Step 2.** Uninstall the `squidfall-demo` Helm release.

```bash
helm uninstall squidfall-demo -n squidfall
```

**Step 3.** Remove the `squidfall-engineer` agent and its AgentTemplate.

```bash
kubectl delete -f agent.yaml
```

**Step 4.** Remove the dedicated MCP server and its permissions.

```bash
kubectl delete -f mcp.yaml
```

**Step 5.** Remove the admission policy and its binding.

```bash
kubectl delete -f policy.yaml
```

**Step 6.** Remove the watcher’s permissions and PeprStore resources. Leave the shared Pepr controllers, namespace and CRD in place.

```bash
kubectl delete -f watcher/access.yaml
kubectl delete -f watcher/stores.yaml
```

**Step 7.** Delete the watcher’s ConfigMap, TLS Secret and ServiceAccount.

```bash
kubectl delete -n pepr-system configmap/pepr-squidfall-code \
  secret/pepr-squidfall-tls serviceaccount/pepr-squidfall
```

**Step 8.** Check the `squidfall` namespace for other workloads.

```bash
kubectl get all -n squidfall
```

**Step 9.** If you created `squidfall` for this recipe and it contains no other resources, delete it.

```bash
kubectl delete namespace squidfall
```

**Step 10.** Remove the temporary build directory you created in step 5 of the recipe. It contains the generated TLS key. The Docker and k3d image caches remain available for reuse.

If you no longer need the review agent, follow [Cleaning Up in Recipe 29](../recipe-29/README.md#cleaning-up).
