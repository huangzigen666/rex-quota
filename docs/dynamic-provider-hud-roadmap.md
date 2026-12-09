# Dynamic Provider Catalog & Smart HUD Roadmap (`clhub v0.10.0` × `rex-quota v0.7.0`)

## Problem Statement

1. **Provider Coverage Gap**: `rex-quota` hardcodes 5 providers (`claude`, `codex`, `agy`, `grok`, `deepseek`), whereas `clhub` (`providers.json`) already routes 11 providers (`agy`, `codex`, `deepseek`, `grok`, `zai`, `qwen`, `kimi`, `mimo`, `minimax`, `ollama`, `gemini`) and will add more over time.
2. **Missing Official Balance APIs**: Most commercial API providers (`qwen`, `zai`, `kimi`, `mimo`, `minimax`, `gemini`, `grok`) do not expose a stable public remaining-quota or balance API.
3. **Desktop Rail Noise**: Most users actively rely on 1–2 providers daily. Rendering 5–11 mostly-unconfigured providers clutters the 88 pt desktop rail.

## Core Architecture

### 1. Three-Tier Meter Model (`meter_kind`)

Every provider card is rendered through a unified meter contract without fabricating percentages:

| Tier | `meter_kind` | Providers | Rail Display | Source |
|---|---|---|---|---|
| **L1** | `quota` | AGY, Claude, Codex, DeepSeek | Exact remaining % (5h / weekly) or account balance | Native probes / `clhub` AGY probe |
| **L2** | `budget` | Qwen, GLM (`zai`), Kimi, MiMo, MiniMax, Gemini API, Grok | Remaining daily budget % (`100 - spent_24h / limit_usd`) | `clhub` `budgets.json` + SQLite `ledger` |
| **L3** | `activity` | Unbudgeted APIs, local `ollama` | Status dot + 24h request count / burn rate / breaker badge | `clhub` `ledger` + `breakers` |

### 2. Schema v2.1 Extension (`GET /v1/hud/snapshot`)

Backward-compatible additive fields on `providers[]`:

```json
{
  "id": "qwen",
  "name": "Alibaba Qwen",
  "status": "LIVE",
  "meter_kind": "budget",
  "source": "clhub:ledger+budget",
  "observed_at": 1796830000.0,
  "budget_limit_usd": 5.0,
  "budget_spent_24h_usd": 1.2,
  "requests_24h": 42,
  "breaker_open": false,
  "windows": [
    {
      "id": "budget-24h",
      "label": "24h 预算",
      "remaining_percent": 76.0,
      "window_minutes": 1440,
      "resets_at": null
    }
  ]
}
```

- `clhub` emits all configured, recently active (24h/7d), budgeted, or breaker-open providers in `providers[]`.
- `rex-quota` merges native 5 probes with dynamic kernel providers by `id`, rendering unknown IDs with a brand-color monogram badge and unified detail popover.

### 3. Three-State Smart Visibility (`Pin / Auto / Hide`)

Each provider supports an independent visibility override stored in `preferences.json`:

- **`pinned`**: Always shown at the top of the rail in stable order.
- **`auto`** (default): Shown when `autoHideDisconnected` is off, OR when any of the following holds:
  1. Connected / has observed data (`!(disconnectedStatus && observedAt == nil)`).
  2. Recent local CLI or kernel activity.
  3. Active alert (e.g., open circuit breaker).
- **`hidden`**: Always hidden from the desktop rail (still manageable and restorable in Settings).
- **Empty-Rail Guardrail**: If filtering removes every provider, fall back to all non-hidden providers (or all providers if every single one is hidden) so the rail never renders empty.

## Phased Rollout

- **Phase 1 (Implemented in `rex-quota`)**: `ProviderVisibilityMode` (`auto` / `pinned` / `hidden`), default-on auto-hide for fresh installs, per-provider Settings picker, right-click context menu on `RailNode`, and `QuotaCoreChecks` regression tests.
- **Phase 2 (Implemented in `clhub v0.10.0` + `rex-quota`)**: Emit dynamic `providers[]` with `meter_kind` in `clhub` `/v1/hud/snapshot` (`bridge.py` + `sidecar_server.py`); decouple 5-provider hardcoding in `rex-quota` with official brand icons, 3-tier rendering, and synced `clhub-sidecar-v0.10.0`.
- **Phase 3 (Implemented in `clhub` + `rex-quota`)**: Authenticated `POST /v1/control/budget/set` (supporting `limit_usd`, `limit_cny`, and `clear`) plus inline USD / 人民币 (`¥`) 24h budget cap editor inside `rex-quota`'s `RailDetails` popover, upgrading paid APIs from L3 (`activity`) to L2 (`budget`) in real time.
