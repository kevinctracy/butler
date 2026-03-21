# Butler Roadmap

## Goal

Ship Butler as a reusable Hex package that host applications can embed.

Butler should own:

- provider selection
- provider adapters
- message normalization
- tool-catalog normalization
- internal planning fallback

Butler should not own:

- web UI
- application authentication
- business authorization
- direct database access

## Near-Term Phases

### Phase 1: Package Core

- [x] Remove Phoenix app scaffolding
- [x] Expose a stable `Butler.chat/2` API
- [x] Keep a provider registry and adapter boundary
- [x] Support host-supplied tool catalogs
- [x] Keep a local internal provider for development and tests

### Phase 2: Host Integration

- [ ] Define the first `tournamentastic` tool modules
- [ ] Pass signed-in user context from `tournamentastic`
- [ ] Add a host-facing tool execution contract
- [ ] Add explicit confirmation semantics for write workflows

### Phase 3: Provider Expansion

- [x] Add an OpenAI adapter
- [ ] Add Anthropic adapter
- [ ] Add xAI adapter
- [ ] Add contract tests across providers

### Phase 4: Runtime Maturity

- [ ] Add structured tool-call response types
- [ ] Add streaming event shapes
- [ ] Add telemetry hooks for host apps
- [ ] Add retry and timeout controls
