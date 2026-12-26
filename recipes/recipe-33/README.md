# Deploy Harbor on k3d Using UDS

## Ingredients

- [Install Docker](../setup/README.md#install-docker)
- [Install kubectl](../setup/README.md#install-kubectl)
- [Install the UDS CLI](../setup/README.md#install-the-uds-cli)
- [Deploy UDS Core onto a Kubernetes Cluster](../recipe-23/README.md)

## Assumptions

- Your current working directory is `recipes/recipe-33`
- You have administrative access to a k3d cluster
- Your current Kubernetes context points to that cluster
- You have a `~/.env` file that defines `OPENAI_API_KEY`

## Recipe

**Step 1.** Build the Harbor container image using [the provided Dockerfile](harbor/Dockerfile). Use the Harbor version as the container image tag.

```bash
docker build -f harbor/Dockerfile -t harbor:0.31.0 harbor/
```

The Dockerfile includes the Harbor CLI, a Harbor job configuration, and an custom adapter for Harbor's backend. The custom adapter configures Harbor to perform tasks as the default user of the Harbor container. If you don't include this adapter, Harbor will attempt to perform tasks as root. This will conflict with how UDS implements security and therefore prevent Harbor from working.

**Step 2.** Build the Zarf package for the Harbor container image using [the provided Zarf manifest](harbor/zarf.yaml).

```bash
uds tools zarf package create harbor/ --output harbor/
```

**Step 3.** Enable NextMode for the UDS CLI.

```bash
export CLI_FEATURES=NextMode=true
```

**Step 4.** Build the UDS bundle for the Harbor Zarf package using [the provided UDS manifest](harbor/bundle.uds.hcl).

```bash
uds bundle create harbor/ --unsigned
```

**Step 5.** Deploy the UDS bundle.

```bash
uds bundle deploy harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst --skip-signature-verification 
```

**Step 6.** Add the domain name for your Harbor deployment to your DNS configuration. For a local cluster, add this entry to `/etc/hosts`.

```text
127.0.0.1 harbor.uds.dev
```

**Step 7.** Verify Harbor is deployed.

```bash
curl -fsS https://harbor.uds.dev/api/health && echo
```

You should get output similar to below.

```json
{"status":"ok"}
```
