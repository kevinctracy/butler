# Butler Chat Todo

## Goal

Refactor Butler from a freeform tool-planning chat loop into a staged, host-safe assistant runtime:

1. extract user intent and parameters
2. decide the next workflow step
3. let the host app execute deterministic actions
4. return a clean user-facing response

The main target is reliability with smaller models and lower cost, not maximal autonomy.

## Architecture Direction

### Core principle

- Models should interpret requests.
- Host apps should own business logic, permissions, sequencing, and execution.
- Butler should provide the runtime contract between those two layers.

### Preferred stage flow

1. `extract`
   - strict JSON only
   - intent
   - parameters
   - missing parameters
   - confidence
   - confirmation requirement
2. `decide`
   - decide whether to:
     - ask a clarification question
     - show a preview / blueprint
     - run a deterministic workflow
     - escalate to a stronger model
3. `execute`
   - host app performs the actual actions
   - Butler does not freestyle business logic here
4. `respond`
   - template first where possible
   - use a model only when response phrasing materially helps

## Model Tiering

### Tier 1: router / extractor

- default model class: `nano`
- purpose:
  - intent classification
  - parameter extraction
  - missing-info detection
  - confirmation requirement detection
- output must be strict JSON
- should handle most requests

### Tier 2: decision / light reasoning

- default model class: `mini`
- purpose:
  - decide next action when the request is mildly ambiguous
  - choose clarification vs preview vs execution
  - summarize workflow results
- should be the normal fallback when `nano` is uncertain

### Tier 3: escalation / complex reasoning

- default model class: flagship
- purpose:
  - handle low-confidence or conflicting requests
  - recover from failed workflows
  - reason through genuinely complex multi-step cases
- should be used sparingly

## Butler Core Tasks

### Runtime stages

- [x] Add a first-class `intent_extraction` stage to Butler core.
- [ ] Add a first-class `decision` stage separate from execution.
- [ ] Add a first-class `response_generation` stage.
- [ ] Keep the current freeform loop only as an optional advanced mode, not the default path.

### Contracts

- [x] Define a strict extraction schema:
  - `intent`
  - `parameters`
  - `missing_parameters`
  - `confidence`
  - `requires_confirmation`
  - `clarification_question`
- [ ] Define a strict decision schema:
  - `action`
  - `workflow`
  - `should_execute`
  - `should_preview`
  - `should_clarify`
  - `escalate_to`
- [ ] Define a host workflow result contract:
  - `status`
  - `summary`
  - `actions`
  - `data`
  - `next_step`

### Escalation

- [ ] Add Butler support for model tier policies:
  - extractor model
  - decision model
  - escalation model
- [ ] Add confidence thresholds for escalation.
- [ ] Add explicit reasons for escalation in debug output.
- [ ] Add host overrides so an app can force a stronger or cheaper path.

### Provider layer

- [x] Let Butler resolve providers by stage, not only by whole-chat request.
- [x] Support a model map like:
  - `extract`
  - `decide`
  - `respond`
  - `escalate`
- [ ] Add provider capability metadata for:
  - JSON reliability
  - tool calling
  - cost tier
  - reasoning tier
- [ ] Keep provider selection data-driven.

### Safety and validation

- [x] Make strict JSON parsing the default for extraction/decision stages.
- [x] Reject prose where strict structured output is required.
- [x] Preserve a friendly user-facing failure when a model returns invalid JSON.
- [ ] Make confirmation gating part of Butler’s runtime contract, not only prompt text.

### Debug and observability

- [ ] Record stage-by-stage debug output:
  - extraction request / response
  - decision request / response
  - workflow execution steps
  - final response generation
- [ ] Add a normalized error surface for:
  - provider unavailable
  - invalid extraction
  - invalid decision
  - workflow validation failure
  - workflow execution failure
- [ ] Add cost-aware usage telemetry by stage.

## Host App Contract Tasks

### Host registration

- [ ] Add a Butler host contract for declaring:
  - intents
  - workflows
  - tools
  - confirmation policies
  - escalation policies
- [ ] Keep this host-driven so Butler stays reusable across multiple apps.

### Deterministic workflows

- [ ] Host apps should register deterministic workflows rather than rely on freeform multi-step tool plans.
- [ ] Each workflow should define:
  - required parameters
  - validation rules
  - steps to execute
  - whether preview is required
  - whether confirmation is required

### Tool boundaries

- [ ] Keep host tools atomic and permission-checked.
- [ ] Let workflows compose tools.
- [ ] Do not let the model invent step order for critical writes.

## Tournamentastic Tasks

### Intent set

- [x] Define the first Tournamentastic intent list.
- [x] Start with 5 to 10 high-value intents.

Recommended first intents:

- [x] `create_tournament_blueprint`
- [ ] `confirm_create_tournament`
- [x] `list_tournament_setup_blockers`
- [x] `list_live_ops`
- [x] `open_tournament`
- [x] `open_organization`
- [ ] `create_mock_bracket`
- [ ] `create_pool_play_tournament`

### Workflow definitions

- [x] Add deterministic Tournamentastic workflows for:
  - tournament blueprint creation
  - tournament creation after confirmation
- [ ] Extend deterministic Tournamentastic workflows for:
  - division creation
  - entrant seeding / mock entrant generation
  - bracket generation
  - pool-play generation
- [x] Make “preview first, then execute” the default for create/build flows.

### Create flow behavior

- [x] For create/copy/recreate requests, first produce a plain-language blueprint.
- [x] Require the user to confirm the blueprint before writes.
- [x] After confirmation, run deterministic backend steps instead of asking the model to improvise the sequence.
- [x] Return links to the resulting tournament and the next action screen.

### Tournamentastic tool surface

Read tools:

- [ ] `list_organizations`
- [ ] `list_disciplines`
- [ ] `get_tournament_setup_blockers`
- [ ] `list_live_ops`
- [ ] `open_tournament`
- [ ] `open_organization`

Write tools:

- [ ] `create_tournament`
- [ ] `create_division`
- [ ] `create_entrant_batch`
- [ ] `generate_single_elimination`
- [ ] `generate_round_robin`
- [ ] `generate_pools_to_bracket`
- [ ] `seed_pool_bracket`

### UI and debug

- [x] Show staged debug in the widget and full assistant:
  - extracted intent
  - extracted params
  - missing fields
  - chosen workflow
  - executed steps
  - provider/model by stage
- [x] Keep pending debug visible before the reply finishes.

## Web Search Tasks

- [ ] Keep `web_search` as a shared Butler feature, not a Tournamentastic-only tool.
- [ ] Make it callable from the decision layer only when the host marks outside knowledge as needed.
- [ ] Add policy so factual/current-event lookups prefer web search instead of model memory.
- [ ] Add source-aware response formatting for factual answers.

## Validation Tasks

### Butler tests

- [x] Add tests for strict extraction parsing.
- [ ] Add tests for stage escalation.
- [ ] Add tests for invalid JSON handling per stage.
- [ ] Add tests for confirmation gating.
- [ ] Add tests for workflow execution summaries.

### Tournamentastic tests

- [x] Add tests for blueprint-first tournament creation.
- [x] Add tests for confirm-then-create flows.
- [ ] Add tests for deterministic bracket creation workflows.
- [ ] Add tests for organization resolution and disambiguation.
- [ ] Add tests for staged debug rendering in the widget.

## Rollout Order

### Phase 1

- [x] Implement `intent_extraction` in Butler.
- [x] Define Tournamentastic intent list.
- [x] Add first deterministic create-tournament workflow.

### Phase 2

- [ ] Add tiered provider/model routing by stage.
- [ ] Add blueprint + confirmation flow.
- [ ] Add structured debug output for extraction and decision stages.

### Phase 3

- [ ] Move more Tournamentastic flows into deterministic workflows.
- [ ] Add source-aware factual routing with shared `web_search`.
- [ ] Add explicit escalation from `nano` to `mini` to flagship.

### Phase 4

- [ ] Revisit optional advanced agent loop support for stronger providers only.
- [ ] Add audit logging and resumable sessions.
- [ ] Add approval gates for destructive operations.
