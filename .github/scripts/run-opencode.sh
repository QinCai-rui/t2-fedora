#!/usr/bin/env bash
set -euo pipefail

[[ $CELERYROUTER_BASE_URL =~ ^https://[^[:space:]]+$ ]] || {
  echo '::error::The OpenCode endpoint must use HTTPS.'
  exit 1
}

config=$(mktemp)
jq --arg model "$MODEL" '. + {
  model: "celeryrouter/ci",
  providers: {
    celeryrouter: {
      name: "CeleryRouter",
      env: ["CELERYROUTER_API_KEY"],
      package: "@opencode/ai/providers/openai-compatible/responses",
      settings: {
        baseURL: "{env:CELERYROUTER_BASE_URL}",
        apiKey: "{env:CELERYROUTER_API_KEY}",
        transport: "http"
      },
      models: {ci: {modelID: $model, name: $model}}
    }
  },
  policies: [
    {action:"provider.use", resource:"*", effect:"deny"},
    {action:"provider.use", resource:"celeryrouter", effect:"allow"}
  ]
}' opencode.json > "$config"
mv "$config" opencode.json
mkdir -p "$RUNNER_TEMP/opencode"
curl -fsSL --retry 2 'https://registry.npmjs.org/@opencode/cli-linux-x64/-/cli-linux-x64-2.4.3.tgz' |
  tar -xz -C "$RUNNER_TEMP/opencode" package/bin/opencode
exec "$RUNNER_TEMP/opencode/package/bin/opencode" --standalone run --model celeryrouter/ci "$1"
