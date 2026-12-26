# Deploy kagent on k3d in WSL using UDS

## Ingredients

* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)
* [Install kubectl](../setup/README.md#install-kubectl)
* [Install Helm](../setup/README.md#install-helm)
* [Install the kagent CLI](../setup/README.md#install-kagent-cli)
* [Install UDS CLI v0.43.0](https://github.com/defenseunicorns/uds-cli/releases/tag/v0.43.0)

## Assumptions

This recipe assumes the following:

* You have administrative access to a Kubernetes cluster
* UDS Core is installed on the cluster
* All UDS Core pods are in a `Running` or `Completed` state
* The Kubernetes cluster supports the `PodCertificateRequest` and `ClusterTrustBundle` APIs
* Your current Kubernetes context points to the cluster where you installed UDS Core
* Neither kagent nor Agent Substrate is installed on the cluster
* The kagent CLI has internet access to download Helm charts during deployment
* Your `~/.env` file defines `OPENAI_API_KEY`

## Recipe

**Step 1.** Create a file called `openai-secret.yaml` with the following content. Save all recipe files in the same directory. This Kubernetes Secret stores the OpenAI API key for kagent. Leave the template expression in place. Zarf supplies the key during deployment.

```yaml
---
apiVersion: v1
kind: Secret
metadata:
  name: kagent-install-openai
  namespace: kagent
type: Opaque
data:
  OPENAI_API_KEY: '{{ .Values.openaiApiKey | b64enc }}'
```

**Step 2.** Create a file called `zarf.yaml` with the following content. The Zarf package references the Secret from step 1 and the manifests you will create in steps 4 through 6. The four SHA-256 digests pin the images that kagent and Agent Substrate specify. The first Zarf deployment action creates the namespaces and copies the registry credentials. After Zarf creates the Secret, the second action passes `OPENAI_API_KEY` to the [kagent CLI](https://kagent.dev/docs/kagent/1.x/setup/installation/). The `kagent install` command sets up Agent Substrate 1.0.0, creates its credentials and provisions the PostgreSQL database for kagent. This recipe uses the default RustFS credentials. The deployment keeps the default gVisor worker and PostgreSQL outside the Istio ambient mesh. This preserves the worker tunnel and the connection between the Agent Substrate API and PostgreSQL.

After Zarf applies the UDS Package and the Istio policy, the final action adds `atenet-egress` to the ambient mesh. Zarf waits for the gateway to become ready.

```yaml
---
apiVersion: zarf.dev/v1beta1
kind: ZarfPackageConfig
metadata:
  name: kagent
  version: 1.0.1
components:
  - name: substrate-prerequisites
    manifests:
      - name: substrate-exemptions
        namespace: uds-policy-exemptions
        files:
          - exemptions.yaml
    images:
      - name: amazon/aws-cli:2.38.5@sha256:c8156a0e74e13929a42d7e60f0d4e14e7d28d980cd21822505d4bff80e5460c1
      - name: cr.agentgateway.dev/agentgateway:v1.7.0@sha256:60216aafb03d37f94e952ff3d51d2f630a65b10ecaebdc0a864882f92610c45b
      - name: ghcr.io/kagent-dev/kagent/controller:1.0.1
      - name: ghcr.io/kagent-dev/kagent/tools:0.3.0
      - name: ghcr.io/kagent-dev/kagent/ui:1.0.1
      - name: ghcr.io/kagent-dev/substrate/ate-idp-server:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/ateapi:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/atecontroller:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/atelet:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/ateworker-gvisor:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/kubernetes-secrets:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/objectstore-plugin:v1.0.0
      - name: ghcr.io/kagent-dev/substrate/podcertcontroller:v1.0.0
      - name: postgres:18-alpine@sha256:9a8afca54e7861fd90fab5fdf4c42477a6b1cb7d293595148e674e0a3181de15
      - name: rustfs/rustfs:1.0.3@sha256:9ca9559533b537d10482fe923288b676ad08f92a7069d9a17327fbae3cab688b
  - name: kagent
    manifests:
      - name: openai-key
        namespace: kagent
        enableTemplating: true
        files:
          - openai-secret.yaml
    actions:
      onDeploy:
        before:
          - cmd: |
              set -eu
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
  - name: kagent-installer
    actions:
      onDeploy:
        before:
          - description: Install kagent with the OpenAI provider
            cmd: |
              set -eu
              key=$(kubectl get secret kagent-install-openai -n kagent -o jsonpath='{.data.OPENAI_API_KEY}')
              OPENAI_API_KEY=$(printf '%s' "$key" | base64 -d)
              test -n "$OPENAI_API_KEY"
              export OPENAI_API_KEY
              kagent install --provider OpenAI --namespace kagent
              kubectl patch workerpool kagent-default -n kagent --type=merge \
                -p '{"spec":{"template":{"labels":{"istio.io/dataplane-mode":"none"}}}}'
              kubectl patch deployment kagent-postgresql -n kagent --type=merge \
                -p '{"spec":{"template":{"metadata":{"labels":{"istio.io/dataplane-mode":"none"}}}}}'
              kubectl rollout status deployment/kagent-postgresql -n kagent --timeout=5m
              kubectl rollout status deployment/kagent-default -n kagent --timeout=5m
  - name: kagent-ingress
    manifests:
      - name: kagent-ingress
        namespace: kagent
        files:
          - uds-package.yaml
      - name: substrate-egress
        namespace: ate-system
        files:
          - egress.yaml
    actions:
      onDeploy:
        onSuccess:
          - description: Add the Agent Substrate gateway to the Istio ambient mesh
            cmd: |
              set -eu
              kubectl patch deployment atenet-egress -n ate-system --type=merge \
                -p '{"spec":{"template":{"metadata":{"labels":{"istio.io/dataplane-mode":"ambient"}}}}}'
              kubectl rollout status deployment/atenet-egress -n ate-system --timeout=5m
```

**Step 3.** Create a file called `values.yaml` with the following content. At deployment, UDS maps `openai_api_key` from `config.uds.hcl` to the Zarf value `openaiApiKey` that the Secret template uses. You will create `config.uds.hcl` in step 11.

```yaml
openaiApiKey: '{{ .vars.openai_api_key }}'
```

**Step 4.** Create a file called `exemptions.yaml` with the following content. `atelet` and the default gVisor worker require root access, additional Linux capabilities and write access to host paths. `atelet` is Agent Substrate's node-level supervisor, similar in purpose to Kubernetes' `kubelet`. It manages container images, sandbox lifecycles and snapshots. The default gVisor worker also requests an unconfined seccomp profile. Anyone who can create pods in `ate-system` or kagent can request the same privileges by matching the corresponding pod name pattern.

```yaml
---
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

**Step 5.** Create a file called `uds-package.yaml` with the following content. The UDS tenant gateway routes requests for `kagent.uds.dev` to the `kagent-ui` service on port `8080`. The Package denies other traffic by default. The UI does not require sign-in. Use it only on a trusted network.

The ingress rule for port `8083` lets `atenet-egress` request each agent’s startup configuration from the kagent controller.

```yaml
---
apiVersion: uds.dev/v1alpha1
kind: Package
metadata:
  name: kagent
  namespace: kagent
spec:
  network:
    expose:
      - service: kagent-ui
        selector:
          app.kubernetes.io/component: ui
          app.kubernetes.io/instance: kagent
        host: kagent
        port: 8080
    allow:
      - direction: Ingress
        selector:
          app.kubernetes.io/component: database
        remoteNamespace: ate-system
        remoteSelector:
          app: ate-api-server
        port: 5432
      - direction: Ingress
        selector:
          app.kubernetes.io/component: controller
        remoteNamespace: ate-system
        remoteSelector:
          app: atenet-egress
        port: 8083
      - direction: Ingress
        selector:
          app.kubernetes.io/instance: kagent
        remoteGenerated: IntraNamespace
        ports: [5432, 8083, 8084]
      - direction: Egress
        selector:
          app.kubernetes.io/instance: kagent
        remoteGenerated: IntraNamespace
        ports: [5432, 8083, 8084]
      - direction: Egress
        selector:
          app.kubernetes.io/component: controller
        remoteGenerated: KubeAPI
      - direction: Egress
        selector:
          app.kubernetes.io/component: controller
        remoteNamespace: ate-system
        ports: [443, 8443]
      - direction: Egress
        selector:
          ate.dev/worker-pool: kagent-default
        remoteNamespace: ate-system
        remoteSelector:
          app: atenet-egress
        ports: [443, 8443]
```

**Step 6.** Create a file called [`egress.yaml`](egress.yaml) with the following content. The worker runs outside the Istio mesh. It connects to `atenet-egress` with its own TLS tunnel. This policy lets the gateway accept that tunnel on port `8443`. Istio still requires mutual TLS on the other ports.

```yaml
---
apiVersion: security.istio.io/v1
kind: PeerAuthentication
metadata:
  name: atenet-egress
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

**Step 7.** Enable [UDS CLI Next](https://github.com/defenseunicorns/uds-cli/tree/v0.43.0#cli-modes) in this shell. Next is an alpha preview in v0.43.0. It supports [sensitive configuration values](https://github.com/defenseunicorns/uds-cli/blob/v0.43.0/docs/reference/next/config-uds-hcl.mdx#variables). UDS plans to remove the legacy YAML workflow after the beta migration window.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 8.** Create the Zarf package from the directory that contains the files from steps 1 through 6.

```bash
uds tools zarf package create . --confirm
```

**Step 9.** Create a file called `bundle.uds.hcl` with the following content. This file tells UDS to include the Zarf package from step 8 and the `values.yaml` template from step 3 in the bundle.

```hcl
uds {
  bundle_api_version = "uds.dev/v1alpha1"
}

metadata {
  name    = "kagent"
  version = "1.0.1"
}

package "kagent" {
  source       = "./zarf-package-kagent-amd64-1.0.1.tar.zst"
  values_files = ["values.yaml"]
  signature_verification {
    verify = false
  }
}
```

**Step 10.** Create the UDS bundle from the local Zarf package. UDS CLI Next requires `--unsigned` unless you specify a signing method (e.g., `--signing-key` or `--keyless`).

```bash
uds bundle create . --unsigned
```

**Step 11.** Create a file called `config.uds.hcl` with the following content. At deployment, UDS reads `api.key` from the same directory as `config.uds.hcl`. You will create `api.key` in step 13. The UDS [`file()` function](https://github.com/defenseunicorns/uds-cli/blob/v0.43.0/docs/reference/next/helper-functions.mdx#filepath) reads the entire file. To avoid passing other settings from `~/.env` to UDS, use a separate file for the key. The `sensitive()` function masks the key in UDS diagnostics (it does not encrypt the file).

```hcl
variables = {
  openai_api_key = sensitive(file("api.key"))
}
```

**Step 12.** Load `OPENAI_API_KEY` from your `~/.env` file.

```bash
source ~/.env
```

**Step 13.** Save only the key in `api.key` next to `config.uds.hcl`. Keep this file out of version control.

```bash
printf '%s' "$OPENAI_API_KEY" > api.key
```

**Step 14.** Deploy the UDS bundle with the configuration file. Confirm the deployment when prompted.

```bash
uds bundle deploy ./uds-bundle-kagent-amd64-1.0.1.tar.zst \
  --config config.uds.hcl --skip-signature-verification --prompt
```

**Step 15.** Verify that the PodCertificate controller is running.

```bash
kubectl get pods -n podcertificate-controller-system
```

**Step 16.** Verify that ten Agent Substrate pods are running. The RustFS initialization job may also appear as `Completed`.

```bash
kubectl get pods -n ate-system
```

**Step 17.** Verify that five kagent pods are running.

```bash
kubectl get pods -n kagent
```

**Step 18.** Verify that the default worker pool has one ready replica and `RESOLVED` is `True`.

```bash
kubectl get workerpools -n kagent
```

**Step 19.** Verify that the UDS Package reports `Ready` and lists `kagent.uds.dev` as its endpoint.

```bash
kubectl get packages.uds.dev kagent -n kagent
```

**Step 20.** Add the following entry to the hosts file on the computer where you run your browser. On Windows, open `C:\Windows\System32\drivers\etc\hosts` as an administrator. For access from WSL, add the same entry to `/etc/hosts`.

```text
127.0.0.1 kagent.uds.dev
```

**Step 21.** Open [the kagent UI](https://kagent.uds.dev) in your browser. The agent list starts empty on a new installation.

## Troubleshooting

**The gateway cannot retrieve the agent’s startup configuration**

If `atenet-egress` reports `grpc.status=14`, check the ingress rule for port `8083` from step 5. Confirm that the gateway’s pod template has the label `istio.io/dataplane-mode: ambient`. If the worker reports `gateway TLS handshake: EOF`, check the policy from step 6. Expect `PERMISSIVE` on port `8443` and `STRICT` on the other ports.

```bash
kubectl get packages.uds.dev kagent -n kagent -o yaml
kubectl get deployment atenet-egress -n ate-system -o yaml
kubectl get peerauthentication atenet-egress -n ate-system -o yaml
```

**The browser reports an expired certificate**

Check the certificate that the UDS tenant gateway presents for `kagent.uds.dev`. If the `notAfter` date has passed, renew the gateway certificate before you use the UI.

```bash
openssl s_client -connect 127.0.0.1:443 -servername kagent.uds.dev </dev/null 2>/dev/null | openssl x509 -noout -dates
```

**The PodCertificate controller fails to start**

Check which certificate API resources the cluster supports. The output should include `clustertrustbundles` and `podcertificaterequests`. If either resource is missing, [enable the required APIs](https://github.com/agent-substrate/substrate/blob/main/docs/guides/operator-install.md) before retrying the deployment.

```bash
kubectl api-resources --api-group=certificates.k8s.io
```

**Falco or Istio reports inotify errors**

Check for pods that have a status other than `Running` or `Completed`. If all pods are running or completed, the command returns no output. If the output lists Falco or Istio pods, check their logs for inotify errors. If you find these errors, [raise the inotify limit as described in Recipe 23](../recipe-23/README.md#troubleshooting). Allow up to five minutes per retry for Istio and its dependent pods to recover. Run the pod check again.

```bash
kubectl get pods -A --no-headers | grep -Ev 'Running|Completed'
```

**Atelet init container fails with `CreateContainerConfigError`**

If UDS sets `runAsNonRoot` on the Atelet init container, check the Atelet name pattern in `exemptions.yaml` from step 4. The pattern must match the generated name prefix during mutation and the full pod name during validation. A pattern that matches only the full name misses the mutation step.

**Kubernetes reports `FailedToRetrieveImagePullSecret`**

Zarf rewrites image references even when a namespace lacks the `private-registry` Secret. Check the affected namespace for that Secret. The command below checks the kagent namespace. If the Secret is missing, run only the `for ns` loop from step 2 in the same WSL shell. The loop starts with `for ns` and ends with `done` under `onDeploy.before` in `zarf.yaml`. It copies the missing registry credentials from `uds-policy-exemptions`. Wait for any active installation to finish before retrying. If you deleted `api.key`, repeat steps 12 and 13 before you retry.

```bash
kubectl get secret private-registry -n kagent
```

## Cleaning Up

These steps delete the installation, including its agents, database and Substrate resources. Run the commands from the directory where you built the bundle.

**Step 1.** Delete the temporary copy of the OpenAI API key.

```bash
rm api.key
```

**Step 2.** Uninstall kagent and Agent Substrate.

```bash
kagent uninstall --namespace kagent
```

**Step 3.** Remove the UDS bundle, including the kagent UDS Package and the gateway policy. The CLI leaves the kagent namespace and its registry pull secret behind. Delete that namespace only if it contains nothing else you need.

```bash
uds bundle remove ./uds-bundle-kagent-amd64-1.0.1.tar.zst --skip-signature-verification --prompt
```

**Step 4.** Remove the `kagent.uds.dev` entry from each hosts file you edited in step 20.
