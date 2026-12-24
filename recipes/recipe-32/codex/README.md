# Configure Codex for Recipe 32

Run the commands from `recipes/recipe-32`. As in [Recipe 28](../../recipe-28/README.md), define `OPENAI_API_KEY` in `~/.env`.

## Before the First Codex Run

Check which UDS CLI the current shell uses before building the package and bundle. This recipe uses v0.43.0 with NextMode enabled.

```bash
export CLI_FEATURES=NextMode=true
type -a uds
uds version
```

If Homebrew's v0.39.0 appears first, it will reject `sensitive()` in [config.uds.hcl](config.uds.hcl). If you installed v0.43.0 in `~/.local/bin`, select it for this shell and verify the version again. Repeat this check when you open a new terminal.

```bash
export PATH="$HOME/.local/bin:$PATH"
hash -r
uds version
```

Keep the environment image tag in [zarf.yaml](../zarf.yaml) at `0.1.1` to match [task.toml](../task/task.toml). If you built the older `environment:0.1.0` image, repeat step 2 to include Codex before packaging.

In [zarf.yaml](../zarf.yaml), insert this entry in `components[0].manifests` immediately before `harbor-runner`. Zarf renders the [Secret template](openai-secret.yaml) before the [runner](../deployment.yaml) reads `model-keys` at startup.

```yaml
      - name: model-keys
        namespace: harbor
        enableTemplating: true
        files:
          - codex/openai-secret.yaml
```

In [bundle.uds.hcl](../bundle.uds.hcl), add this line below `source` in the `package "harbor-benchmark"` block. The [values file](values.yaml) maps the UDS variable `openai_api_key` to the Zarf value `openaiApiKey`.

```hcl
  values_files = ["codex/values.yaml"]
```

## Deploy Each Codex Version

In [Recipe 32](../README.md), set `version` and `bundle` in step 6. Use the following command in place of step 7. Deploy with [config.uds.hcl](config.uds.hcl). UDS reads the entire file passed to `file()`, so copy only the key from `~/.env` into `codex/api.key`. The subshell restricts file permissions and removes the file when it exits. The `sensitive()` function masks the key in UDS diagnostics. It does not encrypt the key.

```bash
(
  set -e
  source ~/.env
  umask 077
  set -C
  printf '%s' "${OPENAI_API_KEY:?Set OPENAI_API_KEY in ~/.env}" > codex/api.key
  trap 'rm -f codex/api.key' EXIT
  uds bundle deploy "$bundle" --config codex/config.uds.hcl \
    --skip-signature-verification --prompt
)
```

After deployment succeeds, continue with step 8.
