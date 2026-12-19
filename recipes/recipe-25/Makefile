# ---------------------------------------------------------
# Set the default target.
# ---------------------------------------------------------

.DEFAULT_GOAL := build

# ---------------------------------------------------------
# Load environment variables.
# ---------------------------------------------------------
ENV_FILE ?= .env
include $(ENV_FILE)

# ---------------------------------------------------------
# Install the binaries required.
# ---------------------------------------------------------

.PHONY: setup
.SILENT: setup

setup:
	@command -v syft >/dev/null 2>&1 || (curl -sSfL https://get.anchore.io/syft | sudo sh -s -- -b /usr/local/bin)
	@command -v grype >/dev/null 2>&1 || (curl -sSfL https://get.anchore.io/grype | sudo sh -s -- -b /usr/local/bin)
	@command -v kubectl >/dev/null 2>&1 || (curl -LO "https://dl.k8s.io/release/$$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl" && sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl)
	@command -v kyverno >/dev/null 2>&1 || (curl -LO https://github.com/kyverno/kyverno/releases/download/v1.12.0/kyverno-cli_v1.12.0_linux_x86_64.tar.gz && tar -xvf kyverno-cli_v1.12.0_linux_x86_64.tar.gz && sudo mv kyverno /usr/local/bin/ && rm kyverno-cli_v1.12.0_linux_x86_64.tar.gz)

# ---------------------------------------------------------
# Trust the registry from Recipe 19.
# ---------------------------------------------------------

.PHONY: registry
.SILENT: registry
registry:
	echo "[*] Checking the local registry"
	curl --fail --silent --show-error --cacert "$(REGISTRY_CERT)" "https://localhost:$(REGISTRY_PORT)/v2/"
	sudo cp "$(REGISTRY_CERT)" "/usr/local/share/ca-certificates/$(REGISTRY_NAME).crt"
	sudo update-ca-certificates

# ---------------------------------------------------------
# Create a Kubernetes Cluster.
# ---------------------------------------------------------

.PHONY: cluster
.SILENT: cluster

cluster:
	@kind get clusters | grep -q "^$(CLUSTER_NAME)$$" || \
		kind create cluster --name $(CLUSTER_NAME) --image kindest/node:v1.34.0 --config cluster.yaml
	set -e; for node in control-plane worker worker2; do \
		docker cp "$(REGISTRY_CERT)" "$(CLUSTER_NAME)-$$node:/usr/local/share/ca-certificates/$(REGISTRY_NAME).crt"; \
		docker exec "$(CLUSTER_NAME)-$$node" update-ca-certificates; \
	done

# ---------------------------------------------------------
# Connect the Kubernetes cluster to the container registry.
# ---------------------------------------------------------

.PHONY: connect
.SILENT: connect

connect:
	@docker network inspect kind >/dev/null 2>&1 || (echo "Kind network not found" && exit 1)
	@docker network inspect kind | jq -e '.[0].Containers[] | select(.Name=="$(REGISTRY_NAME)")' >/dev/null 2>&1 || \
		docker network connect --alias demo-registry kind "$(REGISTRY_NAME)"

# ---------------------------------------------------------
# Install Kyverno.
# ---------------------------------------------------------

.PHONY: kyverno
.SILENT: kyverno

kyverno:
	@helm repo add kyverno https://kyverno.github.io/kyverno/ --force-update
	@kubectl get namespace kyverno >/dev/null 2>&1 || \
		helm install kyverno kyverno/kyverno --create-namespace -n kyverno -f kyverno-values.yaml

# ---------------------------------------------------------
# Apply a Kyverno policy.
# ---------------------------------------------------------

.PHONY: policy
.SILENT: policy

policy:
	@kubectl apply -f kyverno-policy.yaml

# ---------------------------------------------------------
# Push the container image to the container registry.
# ---------------------------------------------------------

.PHONY: push
.SILENT: push

push:
	@docker pull vulnerables/web-dvwa:latest
	@docker tag vulnerables/web-dvwa:latest localhost:${REGISTRY_PORT}/web-dvwa:latest
	@docker push localhost:${REGISTRY_PORT}/web-dvwa:latest

# ---------------------------------------------------------
# Build.
# ---------------------------------------------------------

.PHONY: build
.SILENT: build

build: setup registry cluster connect kyverno policy push

# ---------------------------------------------------------
# Clean.
# ---------------------------------------------------------

.PHONY: clean
.SILENT: clean

clean:
	if docker network inspect kind --format '{{range .Containers}}{{println .Name}}{{end}}' | grep -Fxq "$(REGISTRY_NAME)"; then \
		docker network disconnect kind "$(REGISTRY_NAME)"; \
	fi
	kind delete cluster --name "$(CLUSTER_NAME)"
	rm -f *.json cosign.key cosign.pub
