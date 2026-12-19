# Deploy a Kubernetes Cluster Using k3d

## Ingredients
* [Deploy a Local Container Registry Using Docker](../recipe-19/README.md) (optional)
* [Install Kubectl](../setup/README.md#install-kubectl)  
* [Install k3d](../setup/README.md#install-k3d)    

## Recipe
**Step 1.** Deploy a Kubernetes cluster called `spiritbox` using `k3d` (feel free to replace `spiritbox` with whatever name you want).
```bash
k3d cluster create spiritbox
```

**Step 2.** Confirm the new cluster has a node with status `Ready` using `kubectl`.
```bash
kubectl get nodes
```

## Connect a Local Registry to k3d

**Step 1.** Select the Docker network for your cluster. For the cluster from [Recipe 23](../recipe-23/README.md), replace `k3d-spiritbox` with `k3d-uds`.

```bash
K3D_NETWORK=k3d-spiritbox
```

**Step 2.** Connect the registry from [Recipe 19](../recipe-19/README.md) to the network. The alias matches the hostname in the registry certificate. If the registry already uses this network, go to step 3.

```bash
docker network connect --alias deployment-registry.test "$K3D_NETWORK" deployment-registry
```

**Step 3.** Find `deployment-registry` under `Containers`. Copy its `IPv4Address` without the network prefix (e.g., `172.20.0.5` for `172.20.0.5/16`).

```bash
docker network inspect "$K3D_NETWORK"
```

## Cleaning Up

**Step 1.** If you connected the registry to the cluster, disconnect it when you no longer need it. Use the same network name you selected above.

```bash
docker network disconnect "$K3D_NETWORK" deployment-registry
```

**Step 2.** If you created `spiritbox` in this recipe and no longer need it, delete it.

```bash
k3d cluster delete spiritbox
```
