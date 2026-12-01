# Deploy a Kubernetes Cluster Using k3d

## Ingredients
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

## Cleaning Up
When you're done, use the command below to delete the cluster you created. 
```bash
k3d cluster delete spiritbox
```
