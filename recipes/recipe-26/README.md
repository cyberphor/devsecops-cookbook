# Using kagent

## Ingredients
* [Install k3d](../setup/README.md#install-k3d)  
* [Install Helm](../setup/README.md#install-helm)
* [Deploy a Kubernetes Cluster Using k3d](../recipe-21/README.md)

## Recipe
**Step 1.** Install the CLI for kagent.
```bash
curl https://raw.githubusercontent.com/kagent-dev/kagent/refs/heads/main/scripts/get-kagent | bash -s -- --version v1.0.1
kagent version
```

**Step 2.** Save a Helm values file that enables gRPC server reflection, so that guides that use grpcurl can discover the controller API.
```bash
cat > kagent-values.yaml <<EOF
config:
  server:
    grpcReflection: true
EOF
```

**Step 3.** Save a CLI configuration file that points the installer at those values. kagent install does not take Helm flags of its own, so chart values reach it through this file. A relative path in valuesFiles resolves against the configuration file’s own directory.
```bash
cat > kagent-config.yaml <<EOF
install:
  kagent:
    valuesFiles: [kagent-values.yaml]
EOF
```

**Step 4.** Set the `OPENAI_API_KEY` environment variable.
```bash
source ~/.env
```

**Step 5.** Install kagent onto your Kubernetes cluster.
```bash
kagent --config kagent-config.yaml install --namespace kagent
```

**Step 6.** Confirm that the kagent pods are running.
```bash
kubectl get pods -n kagent
```

**Step 7.** Forward local port `8082` to the kagent UI service.

```bash
kubectl port-forward -n kagent service/kagent-ui 8082:8080
```

Keep the command running and open [the kagent UI](http://localhost:8082) in your browser.

## Troubleshooting

**Rendered controller deployment has no service account**

If step 5 returns `rendered controller deployment has no service account`, check the Helm version.

```bash
helm version --short
```

Helm 4.2.3 prints registry messages before the rendered YAML. kagent reads those messages as the first YAML document and cannot find the controller's service account.

Update Helm to 4.3.0 or later. Confirm the new version with `helm version --short`, then repeat step 5. [Helm 4.3.0 release notes](https://github.com/helm/helm/releases/tag/v4.3.0)

**PodCertificate controller stays Pending**

If step 5 times out during `substrate-podcert`, check the node and controller pod. These commands use the `spiritbox` cluster from recipe 21. If you gave your cluster a different name, replace `spiritbox` in the commands.

```bash
kubectl --context k3d-spiritbox get nodes
kubectl --context k3d-spiritbox get pods -n podcertificate-controller-system
```

If Kubernetes reports no nodes, check the k3s server's containerd log for an inotify error.

```bash
docker exec k3d-spiritbox-server-0 grep 'failed to create fsnotify watcher' \
  /var/lib/rancher/k3s/agent/containerd/containerd.log
```

If the log shows `failed to create fsnotify watcher: too many open files`, check the inotify limit in WSL.

```bash
cat /proc/sys/fs/inotify/max_user_instances
```

If the limit is `128`, increase it to `512` and restart the k3s server. The restart briefly interrupts the cluster.

```bash
sudo sysctl -w fs.inotify.max_user_instances=512
docker restart --timeout 15 k3d-spiritbox-server-0
```

When the Kubernetes API is available, run `kubectl --context k3d-spiritbox get nodes` again. Confirm the node is `Ready`.

**PodCertificate controller crashes after the node is Ready**

If the controller pod shows `CrashLoopBackOff`, check its previous logs.

```bash
kubectl --context k3d-spiritbox logs -n podcertificate-controller-system \
  deployment/podcertificate-controller --previous
```

If the logs show `neither v1 nor v1beta1 PodCertificateRequest is served`, enable the certificate features in k3s. The settings below apply to the single-server k3d cluster running Kubernetes 1.35. [Kubernetes 1.35 projected volumes](https://v1-35.docs.kubernetes.io/docs/concepts/storage/projected-volumes/)

```bash
docker exec -i k3d-spiritbox-server-0 sh -c '
  set -euC
  config_dir=/etc/rancher/k3s/config.yaml.d
  mkdir -p "$config_dir"
  cat > "$config_dir/90-kagent-pod-certificates.yaml"
' <<'EOF'
kube-apiserver-arg+:
  - "feature-gates=PodCertificateRequest=true,ClusterTrustBundle=true,ClusterTrustBundleProjection=true"
  - "runtime-config=certificates.k8s.io/v1beta1/podcertificaterequests=true,certificates.k8s.io/v1beta1/clustertrustbundles=true"
kube-controller-manager-arg+:
  - "feature-gates=PodCertificateRequest=true,ClusterTrustBundle=true,ClusterTrustBundleProjection=true"
kubelet-arg+:
  - "feature-gates=PodCertificateRequest=true,ClusterTrustBundle=true,ClusterTrustBundleProjection=true"
EOF
```

Restart the k3s server to apply the settings.

```bash
docker restart --timeout 15 k3d-spiritbox-server-0
```

When the Kubernetes API is available, check that it lists `clustertrustbundles` and `podcertificaterequests`. Wait for the PodCertificate controller to become Ready.

```bash
kubectl --context k3d-spiritbox api-resources --api-group=certificates.k8s.io
kubectl --context k3d-spiritbox rollout status -n podcertificate-controller-system \
  deployment/podcertificate-controller --timeout=5m
```

When the rollout succeeds, repeat step 5.

## References
* [Install kagent](https://kagent.dev/docs/kagent/latest/setup/installation/#install-kagent)
