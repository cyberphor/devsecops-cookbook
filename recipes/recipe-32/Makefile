# ---------------------------------------------------------
# Set default values
# ---------------------------------------------------------

BENCHMARK ?= dockerfile-review
BENCHMARK_VERSION ?= v1
TASKS_PATH := benchmarks/$(BENCHMARK)/$(BENCHMARK_VERSION)
MODEL_PROVIDER ?= openai
MODEL ?= gpt-6-luna
HARNESS ?= codex
HARNESS_VERSION ?= 0.180.0
TRIAL_COUNT ?= 10
SKILL_SET_VERSION ?=
JOB_PREFIX := $(BENCHMARK)-$(BENCHMARK_VERSION)-$(HARNESS)-$(MODEL)
LOAD_ENV = set -a; . "$$HOME/.env"; set +a
.DEFAULT_GOAL := run

# ---------------------------------------------------------
# Test the verifiers
# ---------------------------------------------------------

.PHONY: test-verifiers
.SILENT: test-verifiers

test-verifiers:
	echo "[*] Validating the benchmark tasks"
	harbor run --job-name $(BENCHMARK)-$(BENCHMARK_VERSION)-oracle -p "$(TASKS_PATH)" -a oracle -k 1 -n 1 &&\
	harbor run --job-name $(BENCHMARK)-$(BENCHMARK_VERSION)-nop -p "$(TASKS_PATH)" -a nop -k 1 -n 1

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
# Check that a skill version is set
# ---------------------------------------------------------

.PHONY: check-skill-version
.SILENT: check-skill-version

check-skill-version:
	if [ -z "$(SKILL_SET_VERSION)" ]; then \
	  echo "Set SKILL_SET_VERSION, e.g. SKILL_SET_VERSION=0.1.0" >&2; \
	  exit 1; \
	fi
	if [ ! -f "skills/$(SKILL_SET_VERSION)/dockerfiles/SKILL.md" ]; then \
	  echo "No Dockerfiles skill found for version '$(SKILL_SET_VERSION)'." >&2; \
	  exit 1; \
	fi

# ---------------------------------------------------------
# Run the no-skill baseline
# ---------------------------------------------------------

.PHONY: baseline
.SILENT: baseline

baseline: check-openai-api check-metadata
	echo "[*] Running no-skill baseline for $(BENCHMARK)-$(BENCHMARK_VERSION)"
	$(LOAD_ENV); \
	  harbor run --job-name "$(JOB_PREFIX)-no-skills" -p "$(TASKS_PATH)" -a "$(HARNESS)" -m "$(MODEL_PROVIDER)/$(MODEL)" --ak version=$(HARNESS_VERSION) -k "$(TRIAL_COUNT)" -n 1

# ---------------------------------------------------------
# Run a versioned skill against the benchmark
# ---------------------------------------------------------

.PHONY: skill
.SILENT: skill

skill: check-skill-version check-openai-api check-metadata
	echo "[*] Running skill version '$(SKILL_SET_VERSION)' against $(BENCHMARK)-$(BENCHMARK_VERSION)"
	$(LOAD_ENV); \
	  harbor run --job-name "$(JOB_PREFIX)-skills-$(SKILL_SET_VERSION)" -p "$(TASKS_PATH)" -a "$(HARNESS)" -m "$(MODEL_PROVIDER)/$(MODEL)" --ak version=$(HARNESS_VERSION) -k "$(TRIAL_COUNT)" -n 1 --skill "./skills/$(SKILL_SET_VERSION)"

# ---------------------------------------------------------
# Run the no-skill baseline by default
# ---------------------------------------------------------

.PHONY: run
.SILENT: run

run: baseline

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
