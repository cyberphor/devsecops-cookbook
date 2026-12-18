# Deploy Agent Substrate and kagent as a UDS Bundle on k3d in WSL

## Ingredients

* [Deploy UDS Core with Recipe 23](../recipe-23/README.md#recipe) through step 2.
* Install [kubectl](../setup/README.md#install-kubectl), [Helm](../setup/README.md#install-helm) 4.3.0 or later and the [kagent CLI](../setup/README.md#install-kagent-cli) 1.0.1.

Use a local UDS Core cluster without a previous kagent or Agent Substrate installation. The [kagent 1.0.1 installer](https://kagent.dev/docs/kagent/1.x/setup/installation/) installs Agent Substrate 1.0.0 and provisions its credentials and the kagent PostgreSQL database. This bundle uses a Zarf deployment action to run the installer. It requires internet access to pull Helm charts at deploy time. This exercise uses the default RustFS credentials and a placeholder OpenAI key. You can inspect the UI without a model key. Model calls require valid credentials.

The bundle uses the network policies shipped with Agent Substrate. The UI and controller rules for kagent 0.7.11 would leave out PostgreSQL, the worker and the Substrate API. This exercise does not configure UDS single sign-on or external ingress.

## Recipe

**Step 1.** In a fresh WSL shell, isolate the UDS context so the installation cannot accidentally target the cluster from Recipe 26. Keep the private kubeconfig outside the bundle directory.

```bash
work=$(mktemp -d)
kubectl config view --raw --minify --context=k3d-uds > "$work/config"
export KUBECONFIG="$work/config"
mkdir "$work/bundle"
cd "$work/bundle"
kubectl config current-context
kubectl api-resources --api-group=certificates.k8s.io
kubectl get pods -A --no-headers | grep -Ev 'Running|Completed'
```

Expect `k3d-uds`, both `clustertrustbundles` and `podcertificaterequests`, and no failing pods. If Falco or Istio reports inotify errors, [raise the limit as in Recipe 23](../recipe-23/README.md#troubleshooting). Allow up to five minutes per retry for Istio and then the dependent pods to recover, then start again at step 1.

**Step 2.** Define the UDS policy exceptions for this local cluster. Atelet and the default gVisor worker require root, extra Linux capabilities and writable host paths. The worker also requests an unconfined seccomp profile. The patterns match both the generated name prefix during mutation and the full pod name during validation. If only the full name matches, UDS sets `runAsNonRoot` and the Atelet init container fails with `CreateContainerConfigError`. Only use these exceptions on a trusted development cluster. Anyone who can create pods matching these names in these namespaces can use the same privileges.

```bash
cat > exemptions.yaml <<'YAML'
apiVersion: uds.dev/v1alpha1
kind: Exemption
metadata:
  name: kagent-substrate
  namespace: uds-policy-exemptions
spec:
  exemptions:
    - title: Atelet
      description: Atelet manages node devices and storage for the worker.
      matcher:
        namespace: ate-system
        kind: pod
        name: "^atelet-([a-z0-9]{5})?$"
      policies:
        - RequireNonRootUser
        - RestrictCapabilities
        - RestrictVolumeTypes
        - RestrictHostPathWrite
    - title: Default kagent worker
      description: The gVisor worker mounts local storage and creates sandboxes.
      matcher:
        namespace: kagent
        kind: pod
        name: "^kagent-default-[a-z0-9]{8,10}-([a-z0-9]{5})?$"
      policies:
        - RequireNonRootUser
        - RestrictCapabilities
        - RestrictVolumeTypes
        - RestrictHostPathWrite
        - RestrictSeccomp
YAML
```

**Step 3.** Package the images for the Zarf registry. The deployment action creates missing namespaces and copies only the registry pull credentials from the UDS policy namespace. Zarf rewrites image references even when a namespace created by Helm lacks the `private-registry` secret. A ConfigMap alone does not repair an existing namespace. If you see `FailedToRetrieveImagePullSecret`, run the loop below in the isolated shell to let an earlier installation finish before retrying. Keep credentials out of the bundle.

```bash
cat > zarf.yaml <<'YAML'
kind: ZarfPackageConfig
metadata:
  name: kagent
  version: 1.0.1
components:
  - name: substrate-prerequisites
    required: true
    manifests:
      - name: substrate-exemptions
        namespace: uds-policy-exemptions
        files:
          - exemptions.yaml
    images:
      - ghcr.io/kagent-dev/substrate/podcertcontroller:v1.0.0
      - ghcr.io/kagent-dev/substrate/atelet:v1.0.0
      - ghcr.io/kagent-dev/substrate/objectstore-plugin:v1.0.0
      - ghcr.io/kagent-dev/substrate/ate-idp-server:v1.0.0
      - ghcr.io/kagent-dev/substrate/ateapi:v1.0.0
      - ghcr.io/kagent-dev/substrate/atecontroller:v1.0.0
      - ghcr.io/kagent-dev/substrate/kubernetes-secrets:v1.0.0
      - ghcr.io/kagent-dev/substrate/ateworker-gvisor:v1.0.0
      - cr.agentgateway.dev/agentgateway:v1.7.0@sha256:60216aafb03d37f94e952ff3d51d2f630a65b10ecaebdc0a864882f92610c45b
      - rustfs/rustfs:1.0.3@sha256:9ca9559533b537d10482fe923288b676ad08f92a7069d9a17327fbae3cab688b
      - amazon/aws-cli:2.38.5@sha256:c8156a0e74e13929a42d7e60f0d4e14e7d28d980cd21822505d4bff80e5460c1
      - postgres:18-alpine@sha256:9a8afca54e7861fd90fab5fdf4c42477a6b1cb7d293595148e674e0a3181de15
      - ghcr.io/kagent-dev/kagent/controller:1.0.1
      - ghcr.io/kagent-dev/kagent/ui:1.0.1
      - ghcr.io/kagent-dev/kagent/tools:0.3.0
  - name: kagent
    required: true
    actions:
      onDeploy:
        before:
          - cmd: |
              set -eu
              test "$(kubectl config current-context)" = k3d-uds
              for ns in podcertificate-controller-system ate-system kagent; do
                kubectl get namespace "$ns" >/dev/null 2>&1 || kubectl create namespace "$ns"
                if [ -z "$(kubectl get secret private-registry -n "$ns" --ignore-not-found -o name)" ]; then
                  kubectl get secret private-registry -n uds-policy-exemptions \
                    -o jsonpath='{.data.\.dockerconfigjson}' |
                    base64 -d |
                    kubectl create secret generic private-registry -n "$ns" \
                      --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson=/dev/stdin
                fi
              done
              OPENAI_API_KEY=unused kagent install --namespace kagent
YAML
```

**Step 4.** Create and deploy the bundle. Confirm the deployment when prompted. On repeat builds with the same images, you can add `--skip-sbom` to the Zarf create command to omit regeneration of the software bills of materials. Wait for any earlier installer to exit before deploying again.

```bash
cat > uds-bundle.yaml <<'YAML'
kind: UDSBundle
metadata:
  name: kagent
  version: 1.0.1
packages:
  - name: kagent
    path: .
    ref: 1.0.1
YAML
uds zarf package create . --confirm
uds create . --confirm
uds deploy uds-bundle-kagent-amd64-1.0.1.tar.zst
```

**Step 5.** Check each namespace and forward the UI port. Expect the PodCertificate controller, ten running Substrate pods and five running kagent pods. The RustFS initialization job may also appear as `Completed`. The default worker pool should have one ready replica and `RESOLVED` should be `True`.

```bash
kubectl get pods -n podcertificate-controller-system
kubectl get pods -n ate-system
kubectl get pods -n kagent
kubectl get workerpools -n kagent
kubectl port-forward -n kagent service/kagent-ui 8082:8080
```

Open [the kagent UI](http://localhost:8082) in your browser. The agent list starts empty. Leave the terminal open while using the UI.

## Cleaning Up

Press Ctrl+C to stop port forwarding. Only run these commands when you want to delete the installation, including its agents, database and Substrate resources. Run them from the bundle directory in the same shell after confirming the context is `k3d-uds`. The CLI manages the application releases separately from the Zarf package.

```bash
kubectl config current-context
kagent uninstall --namespace kagent
uds remove uds-bundle-kagent-amd64-1.0.1.tar.zst
```

The CLI leaves the `kagent` namespace and its registry pull secret behind. Delete that namespace only if it contains nothing else you need. Close the shell to return to your original Kubernetes context.
