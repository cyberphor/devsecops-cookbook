# ---------------------------------------------------------
# Set default values
# ---------------------------------------------------------

.POSIX:
.NOTPARALLEL:
BUILD = build/$(TRIAL)
CLI_FEATURES = NextMode=true
ENV_FILE = $(HOME)/.env
HARBOR_RUN = harbor run --config /opt/benchmark/harbor.yaml
IMAGE = harbor-environment:$(VERSION)
MODEL = openai/gpt-5.4-mini
# Set to trial_logger:TrialLogger once Harbor is redeployed with that file.
PLUGIN =
RUNNER = kubectl exec -n harbor deployment/harbor --
SAMPLES = 10
SKILLS_DIR = skills/$(TRIAL)
TASK = task-01
TASK_VERSION = 1.0.0
VERSION = $(TASK_VERSION)-$(TRIAL)

# ---------------------------------------------------------
# List the available commands and trials
# ---------------------------------------------------------

.PHONY: help
.SILENT: help

help:
	echo "[!] Usage: make run TRIAL=<name> or make all. Trials:"
	for folder in skills/*/; do basename "$$folder"; done

# ---------------------------------------------------------
# Run every trial, one at a time
# ---------------------------------------------------------

.PHONY: all
.SILENT: all

all:
	for folder in skills/*/; do \
	  trial=$$(basename "$$folder"); \
	  $(MAKE) run TRIAL="$$trial" || exit 1; \
	done

# ---------------------------------------------------------
# Run one trial from start to finish
# ---------------------------------------------------------

.PHONY: run
.SILENT: run

run: samples

# ---------------------------------------------------------
# Stop if the trial is missing
# ---------------------------------------------------------

.PHONY: check-trial
.SILENT: check-trial

check-trial:
	if [ -z "$(TRIAL)" ]; then \
	  echo "[x] Set TRIAL, for example TRIAL=trial-0.1.0" >&2; \
	  exit 2; \
	fi
	if [ ! -d "$(SKILLS_DIR)" ]; then \
	  echo "[x] $(SKILLS_DIR) does not exist" >&2; \
	  exit 2; \
	fi

# ---------------------------------------------------------
# Assemble the build directory for a trial
# ---------------------------------------------------------

.PHONY: assemble
.SILENT: assemble

assemble: check-trial
	echo "[*] Starting $(TRIAL)"
	rm -rf $(BUILD)
	mkdir -p build
	cp -R tasks/$(TASK) $(BUILD)
	mkdir -p $(BUILD)/environment/skills
	for skill in $(SKILLS_DIR)/*/; do \
	  [ -d "$$skill" ] || continue; \
	  name=$$(basename "$$skill"); \
	  cp -R "$(SKILLS_DIR)/$$name" "$(BUILD)/environment/skills/$$name" || exit 1; \
	done
	sed 's/@VERSION@/$(VERSION)/g' tasks/$(TASK)/task.toml > $(BUILD)/task.toml
	sed 's/@VERSION@/$(VERSION)/g' tasks/$(TASK)/zarf.yaml > $(BUILD)/zarf.yaml
	sed 's/@VERSION@/$(VERSION)/g' tasks/$(TASK)/bundle.uds.hcl > $(BUILD)/bundle.uds.hcl

# ---------------------------------------------------------
# Build the trial image and check its skill
# ---------------------------------------------------------

.PHONY: image
.SILENT: image

image: assemble
	docker build -f $(BUILD)/environment/Dockerfile -t $(IMAGE) $(BUILD)/environment/
	for skill in $(SKILLS_DIR)/*/; do \
	  [ -d "$$skill" ] || continue; \
	  name=$$(basename "$$skill"); \
	  docker run --rm --network none $(IMAGE) cat "/home/agent/.agents/skills/$$name/SKILL.md" \
	    | diff - "$(SKILLS_DIR)/$$name/SKILL.md" || exit 1; \
	done

# ---------------------------------------------------------
# Package and deploy the trial
# ---------------------------------------------------------

.PHONY: deploy
.SILENT: deploy

deploy: image
	CLI_FEATURES=$(CLI_FEATURES) uds tools zarf package create $(BUILD)/ --output $(BUILD)/ --confirm
	CLI_FEATURES=$(CLI_FEATURES) uds bundle create ./$(BUILD)/ --unsigned
	CLI_FEATURES=$(CLI_FEATURES) uds bundle deploy $(BUILD)/uds-bundle-trial-$(TASK)-amd64-$(VERSION).tar.zst \
	  --skip-signature-verification 
	$(RUNNER) timeout 180 sh -c 'until grep -Fx "docker_image = \"docker.io/library/$(IMAGE)\"" /opt/benchmark/task/task.toml 2>/dev/null; do sleep 2; done'

# ---------------------------------------------------------
# Check the verifier (oracle must score 1, nop must score 0)
# ---------------------------------------------------------

.PHONY: verify
.SILENT: verify

verify: deploy
	job="check-$(TRIAL)-oracle-$$(date -u +%Y%m%dT%H%M%SZ)"; \
	$(RUNNER) $(HARBOR_RUN) --job-name "$$job" --agent oracle --n-samples 1; \
	score=$$($(RUNNER) sh -c "cat /home/harbor/jobs/$$job/*/verifier/reward.txt"); \
	if [ "$$score" != "1" ]; then \
	  echo "[x] oracle scored '$$score', expected 1" >&2; \
	  exit 1; \
	fi
	job="check-$(TRIAL)-nop-$$(date -u +%Y%m%dT%H%M%SZ)"; \
	$(RUNNER) $(HARBOR_RUN) --job-name "$$job" --agent nop --n-samples 1; \
	score=$$($(RUNNER) sh -c "cat /home/harbor/jobs/$$job/*/verifier/reward.txt"); \
	if [ "$$score" != "0" ]; then \
	  echo "[x] nop scored '$$score', expected 0" >&2; \
	  exit 1; \
	fi

# ---------------------------------------------------------
# Run the paid samples and save the results
# ---------------------------------------------------------

.PHONY: samples
.SILENT: samples

samples: verify
	. "$(ENV_FILE)"; \
	if [ -z "$$OPENAI_API_KEY" ]; then \
	  echo "[x] Set OPENAI_API_KEY in $(ENV_FILE)" >&2; \
	  exit 1; \
	fi; \
	set -- --job-name "$(TRIAL)-$$(date -u +%Y%m%dT%H%M%SZ)" \
	  --n-samples "$(SAMPLES)" --n-concurrent 1 --max-retries 0 \
	  --agent codex --model "$(MODEL)"; \
	if [ -n "$(PLUGIN)" ]; then \
	  set -- "$$@" --plugin "$(PLUGIN)"; \
	fi; \
	echo "[*] Running $(SAMPLES) paid samples for $(TRIAL)"; \
	printf '%s\n' "$$OPENAI_API_KEY" | \
	  kubectl exec -i -n harbor deployment/harbor -- sh -c ' \
	    IFS= read -r OPENAI_API_KEY || exit 1; \
	    export OPENAI_API_KEY; \
	    exec $(HARBOR_RUN) "$$@"' sh "$$@"
	./save-results.sh $(VERSION)
	echo "[+] Finished $(TRIAL)"

# ---------------------------------------------------------
# Delete all jobs from Harbor
# ---------------------------------------------------------

.PHONY: clear-jobs
.SILENT: clear-jobs

clear-jobs:
	printf '[!] Delete all Harbor jobs? [y/N] '; \
	read -r answer; \
	if [ "$$answer" != "y" ]; then \
	  echo "[!] Nothing was deleted"; \
	  exit 0; \
	fi; \
	$(RUNNER) sh -c 'rm -rf /home/harbor/jobs/*'; \
	echo "[+] Cleared all Harbor jobs"

# ---------------------------------------------------------
# Remove Harbor
# ---------------------------------------------------------

.PHONY: remove-harbor
.SILENT: remove-harbor

remove-harbor:
	uds bundle remove harbor/uds-bundle-harbor-amd64-0.31.0.tar.zst --skip-signature-verification
	kubectl delete ns harbor --ignore-not-found=true
