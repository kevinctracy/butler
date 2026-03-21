# Butler Chat Todo

## Goal

Turn Butler from a single-shot tool suggester into a real chat agent that can:

- analyze a user request
- create a plan
- execute multiple host tools across multiple steps
- inspect tool results between steps
- stop only when the workflow is complete or blocked

## Butler Core

- Add an iterative execution loop instead of the current one-shot `suggested_tools` flow.
- Define a structured provider output contract for:
  - assistant message
  - tool calls
  - done / continue state
- Pass an MCP-style tool catalog into the model instructions every turn.
- Add host-side execution callbacks so Butler stays generic and stateless.
- Record step transcripts:
  - tool name
  - arguments
  - result
  - error state
- Add stop conditions:
  - max steps
  - unknown tool
  - invalid arguments
  - provider returned no actionable next step
- Preserve plain-text fallback when a provider does not return structured tool calls.

## Provider Layer

- Keep the structured output contract provider-neutral.
- Parse JSON / structured envelopes from provider text responses.
- Feed tool-result messages back into subsequent planning turns.
- Normalize tool-result context so providers do not need protocol-specific tool-role support.
- Later, consider native provider tool-calling support as an optimization rather than the only path.

## Tournamentastic Tool Surface

- Replace scenario-specific tools with atomic host tools.
- Keep authorization entirely in Tournamentastic.
- Make tool definitions include:
  - description
  - input schema
  - short usage expectations

### Read tools

- `list_organizations`
- `list_disciplines`
- `get_tournament_setup_blockers`
- `list_live_ops`
- `open_tournament`
- `open_organization`

### Write tools

- `create_tournament`
- `create_division`
- `create_entrant_batch`
- `generate_single_elimination`
- `generate_round_robin`
- `generate_pools_to_bracket`
- `seed_pool_bracket`

## Tournamentastic Chat Behavior

- `Tournamentastic.Butler.reply/3` should delegate multi-step execution to Butler core.
- Tournamentastic should provide:
  - the tool registry
  - the execution callback
  - the scoped user context
- Final assistant responses should be based on the completed workflow, not the first tool match.
- UI actions should come from the final state or the last successful host tool result.

## Validation

- Add Butler tests for:
  - multi-step tool execution
  - structured output parsing
  - max-step stopping
  - unknown-tool handling
- Add Tournamentastic tests for:
  - multi-step create flows
  - create + division + entrant batch + generate flows
  - organization disambiguation through tool usage instead of prompt-only branching

## Later

- approval gates for destructive writes
- streaming partial reasoning / progress
- resumable chat sessions
- audit trail for assistant-triggered writes
