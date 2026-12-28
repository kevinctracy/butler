# Butler Roadmap

## Goal

Ship Butler as a reusable Elixir package for embedded assistant runtimes across multiple host apps.

Butler should own:

- provider selection and fallback
- staged model contracts
- tool normalization
- shared optional capabilities like web search
- host-facing orchestration primitives

Butler should not own:

- web UI
- authentication
- host business authorization
- direct database access
- app-specific workflows

## Current State

### Foundation shipped

- [x] Remove Phoenix app scaffolding
- [x] Expose `Butler.chat/2`
- [x] Expose `Butler.extract_intent/2`
- [x] Keep a provider registry and adapter boundary
- [x] Support host-supplied tool catalogs
- [x] Support provider fallback chains
- [x] Ship OpenAI and OpenAI-compatible adapters
- [x] Ship built-in optional `web_search`
- [x] Keep an internal provider for local development and tests

### Current host pattern

Butler is now moving toward:

1. `extract`
2. host decision/workflow selection
3. host execution
4. response formatting

This is the preferred path for smaller and cheaper models.

## Next Phases

### Phase 1: Staged Runtime

- [x] Add extraction-stage JSON contract
- [x] Add stage-specific provider/model override support
- [ ] Add a first-class decision stage
- [ ] Add a first-class response-generation stage
- [ ] Add a host workflow result contract

### Phase 2: Host Integration Maturity

- [x] Define the first Tournamentastic tool modules
- [x] Pass signed-in user context from Tournamentastic
- [x] Add a host-facing tool execution contract
- [x] Add preview/confirm workflow support at the host layer
- [ ] Add a documented host workflow registration contract
- [x] Add confirmation policy helpers in Butler core (`hold_writes`)

### Phase 3: Provider Expansion

- [x] Add OpenAI adapter
- [x] Add OpenAI-compatible adapter family
- [x] Add xAI through OpenAI-compatible config
- [x] Add Anthropic adapter
- [x] Add provider contract tests across all adapters
- [ ] Add provider capability metadata for JSON reliability and cost tier

### Phase 4: Runtime Maturity

- [ ] Add decision-stage schema and parser
- [ ] Add structured response-generation helpers
- [x] Add telemetry hooks for host apps
- [ ] Add explicit timeout and retry controls
- [ ] Add stage-by-stage debug payload contracts
- [ ] Add confidence-driven escalation rules

### Phase 5: Advanced Mode

- [ ] Keep the freeform multi-step tool loop as an optional advanced mode
- [x] Add native provider tool-calling support where it improves reliability
- [ ] Add streaming event shapes
- [ ] Add resumable session support if a host app needs it
