# Using kagent

## Ingredients
* [Install k3d](../setup/README.md#install-k3d)  
* [Install UDS](../setup/README.md#install-uds)  
* [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md#recipe)  
* [Install Node, NPM, and NPX](../setup/README.md#install-node-npm-and-npx)

## Recipe
**Step 1.** Use NPX and the `pepr` tool to create a Pepr module. In layman's terms, a Pepr module is a self-contained TypeScript project. In the context of Pepr, a Pepr module is a collection of "capabilities." NOTE: the `pepr` tool will also initialize your TypeScript project as a Git repository.
```bash
npx pepr init
```
