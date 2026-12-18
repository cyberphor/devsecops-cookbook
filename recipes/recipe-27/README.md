# Deploy kagent on k3d in WSL using UDS

## Ingredients

* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install Helm](../setup/README.md#install-helm)
* [Install the kagent CLI](../setup/README.md#install-kagent-cli)

## Assumptions

This recipe assumes the following:

* You have administrative access to the `uds` cluster created in [Recipe 23](../recipe-23/README.md#recipe)
* UDS Core is installed on the cluster
* Neither kagent nor Agent Substrate is installed on the cluster
* The `kagent` CLI has internet access to download Helm charts during deployment

## Recipe

**Step 1.** Open a new WSL shell.

**Step 2.** Define a temporary working directory.

```bash
work=$(mktemp -d)
```

**Step 3.** Copy the `k3d-uds` context for the existing `uds` cluster into a temporary kubeconfig.

```bash
kubectl config view --raw --minify --flatten --context=k3d-uds > "$work/config"
```

**Step 4.** Set the `KUBECONFIG` environment variable for this shell.

```bash
export KUBECONFIG="$work/config"
```

**Step 5.** Set the target context name to `uds`.

```bash
export TARGET_CONTEXT="uds"
```

**Step 6.** Rename the context in the temporary kubeconfig.

```bash
kubectl config rename-context k3d-uds "$TARGET_CONTEXT"
```

This changes only the context name in the temporary file. Your original kubeconfig still uses `k3d-uds`.

**Step 7.** Create a directory called `bundle` in the temporary working directory.

```bash
mkdir "$work/bundle"
```

**Step 8.** Change to the `bundle` directory.

```bash
cd "$work/bundle"
```

**Step 9.** Verify that your current Kubernetes context is `uds`.

```bash
kubectl config current-context
```

**Step 10.** List the certificate API resources.

```bash
kubectl api-resources --api-group=certificates.k8s.io
```

The output should include `clustertrustbundles` and `podcertificaterequests`.

**Step 11.** Check for pods that have a status other than `Running` or `Completed`.

```bash
kubectl get pods -A --no-headers | grep -Ev 'Running|Completed'
```

You should see no output.

Atelet and the default gVisor worker require root, extra Linux capabilities and writable host paths. The worker also requests an unconfined seccomp profile. Only use these exceptions on a trusted development cluster. Anyone who can create pods matching these names in these namespaces can use the same privileges.

**Step 12.** Create a file called `exemptions.yaml` with the following content.

```yaml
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
```

The deployment action creates missing namespaces and copies the registry pull credentials from the UDS policy namespace. Keep credentials outside the bundle.

**Step 13.** Create a file called `zarf.yaml` with the following content.

```yaml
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
              test "$(kubectl config current-context)" = "$TARGET_CONTEXT"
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
```

The Zarf deployment action runs the [kagent installer](https://kagent.dev/docs/kagent/1.x/setup/installation/). The installer sets up Agent Substrate 1.0.0, creates its credentials and provisions the PostgreSQL database for kagent. This recipe uses the default RustFS credentials.

The bundle uses the network policies that come with Agent Substrate. The older kagent UI and controller rules omit PostgreSQL, the worker and the Agent Substrate API.

**Step 14.** Create a file called `uds-bundle.yaml` with the following content.

```yaml
kind: UDSBundle
metadata:
  name: kagent
  version: 1.0.1
packages:
  - name: kagent
    path: .
    ref: 1.0.1
```

**Step 15.** Create the Zarf package.

```bash
uds zarf package create . --confirm
```

For repeat builds with the same images, you can add `--skip-sbom` to skip regeneration of the software bills of materials.

**Step 16.** Create the UDS bundle.

```bash
uds create . --confirm
```

**Step 17.** Deploy the UDS bundle.

```bash
uds deploy uds-bundle-kagent-amd64-1.0.1.tar.zst
```

Confirm the deployment when prompted.

**Step 18.** Verify that the PodCertificate controller is running.

```bash
kubectl get pods -n podcertificate-controller-system
```

**Step 19.** Verify that ten Agent Substrate pods are running.

```bash
kubectl get pods -n ate-system
```

The RustFS initialization job may also appear as `Completed`.

**Step 20.** Verify that five kagent pods are running.

```bash
kubectl get pods -n kagent
```

**Step 21.** Verify that the default worker pool has one ready replica and `RESOLVED` is `True`.

```bash
kubectl get workerpools -n kagent
```

The bundle does not configure UDS single sign-on or external ingress. Use port forwarding to access the UI from WSL.

**Step 22.** Forward local port `8082` to the kagent UI service.

```bash
kubectl port-forward -n kagent service/kagent-ui 8082:8080
```

**Step 23.** Open [the kagent UI](http://localhost:8082) in your browser.

The agent list starts empty. You can explore the UI with the placeholder OpenAI API key in `zarf.yaml`. Model calls require a valid API key. Leave the terminal open while you use the UI.

## Troubleshooting

**Falco or Istio reports inotify errors**

If step 11 lists failing Falco or Istio pods, check their logs for inotify errors. If you find these errors, [raise the inotify limit as described in Recipe 23](../recipe-23/README.md#troubleshooting). Allow up to five minutes per retry for Istio and its dependent pods to recover. Repeat step 11.

**Atelet init container fails with `CreateContainerConfigError`**

If UDS sets `runAsNonRoot` on the Atelet init container, check the Atelet name pattern in `exemptions.yaml` from step 12. The pattern must match the generated name prefix during mutation and the full pod name during validation. A pattern that matches only the full name misses the mutation step.

**Kubernetes reports `FailedToRetrieveImagePullSecret`**

Zarf rewrites image references even when a namespace lacks the `private-registry` Secret. Check the affected namespace for that Secret. For example, to check the `kagent` namespace, run the following command.

```bash
kubectl get secret private-registry -n kagent
```

If the Secret is missing, run only the `for ns` loop from step 13 in the same WSL shell. The loop starts with `for ns` and ends with `done` under `onDeploy.before` in `zarf.yaml`. It copies the missing registry credentials from `uds-policy-exemptions`. Wait for any active installation to finish before retrying step 17.

## Cleaning Up

These steps delete the installation, including its agents, database and Substrate resources. Run the commands from the `bundle` directory in the same shell.

**Step 1.** Press Ctrl+C to stop port forwarding.

**Step 2.** Verify that your current Kubernetes context is `uds`.

```bash
kubectl config current-context
```

**Step 3.** Uninstall kagent and Agent Substrate.

```bash
kagent uninstall --namespace kagent
```

**Step 4.** Remove the UDS bundle.

```bash
uds remove uds-bundle-kagent-amd64-1.0.1.tar.zst
```

The CLI leaves the `kagent` namespace and its registry pull secret behind. Delete that namespace only if it contains nothing else you need. Close the shell to return to your original Kubernetes context.
