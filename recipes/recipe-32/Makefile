# ---------------------------------------------------------
# Set default values
# ---------------------------------------------------------

TASK_PATH ?= review-dockerfiles
MODEL_PROVIDER ?= openai
MODEL ?= gpt-6-luna
HARNESS ?= codex
HARNESS_VERSION ?= 0.180.0
LOAD_ENV = set -a; . "$$HOME/.env"; set +a
.DEFAULT_GOAL := run

# ---------------------------------------------------------
# Test the verifiers
# ---------------------------------------------------------

.PHONY: test-verifiers
.SILENT: test-verifiers

test-verifiers:
	echo "[*] Testing the verifiers"
	harbor run -p $(TASK_PATH) -a oracle &&\
	harbor run -p $(TASK_PATH) -a nop

# ---------------------------------------------------------
# Check that a Codex version is set
# ---------------------------------------------------------

.PHONY: check-version
.SILENT: check-version

check-version:
	if [ -z "$(HARNESS_VERSION)" ]; then \
	  echo "Set HARNESS_VERSION, e.g. HARNESS_VERSION=x.y.z" >&2; \
	  exit 1; \
	fi

# ---------------------------------------------------------
# Check if the OpenAI API key can access the model
# ---------------------------------------------------------

.PHONY: check-openai-api
.SILENT: check-openai-api

check-openai-api:
	$(LOAD_ENV); \
	if ! curl -fsS "https://api.openai.com/v1/models/$(MODEL)" -H "Authorization: Bearer $$OPENAI_API_KEY" > /dev/null; then \
	  echo "OpenAI API check failed for '$(MODEL)'." >&2; \
	  exit 1; \
	fi

# ---------------------------------------------------------
# Check if Codex has metadata for the model
# ---------------------------------------------------------

.PHONY: check-metadata
.SILENT: check-metadata

check-metadata: check-version
	if ! npx -y @openai/codex@$(HARNESS_VERSION) debug models --bundled | jq -e --arg m "$(MODEL)" 'any(.models[]; .slug == $$m)' > /dev/null; then \
	  echo "No Codex metadata for '$(MODEL)'." >&2; \
	  exit 1; \
	fi

# ---------------------------------------------------------
# Run Harbor
# ---------------------------------------------------------

.PHONY: run
.SILENT: run

run: check-openai-api check-metadata
	echo "[*] Testing '$(MODEL_PROVIDER)/$(MODEL)' using '$(HARNESS)' version '$(HARNESS_VERSION)'"
	$(LOAD_ENV); \
	harbor run -p $(TASK_PATH) -a $(HARNESS) -m "$(MODEL_PROVIDER)/$(MODEL)" --ak version=$(HARNESS_VERSION)

# ---------------------------------------------------------
# View the jobs ran thus far
# ---------------------------------------------------------

.PHONY: view
.SILENT: view

view:
	harbor view ./jobs

# ---------------------------------------------------------
# Clean
# ---------------------------------------------------------

.PHONY: clean
.SILENT: clean

clean:
	rm -rf jobs
