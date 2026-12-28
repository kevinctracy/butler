# Butler

Butler is an Elixir library for embedding an assistant runtime into a host application.

Butler owns:

- provider selection and fallback
- staged model interaction contracts
- host tool normalization
- reusable shared tools such as `web_search`
- native tool calling, with a JSON protocol for local models that lack it
- checking tool arguments against their schemas
- a clean boundary between model output and host-executed workflows

Butler does not own:

- web UI
- authentication
- business authorization
- direct database access

The host app remains responsible for permissions, workflow execution, and final side effects.

**Adding Butler to another app?** Follow the [host integration guide](docs/host-integration.md).

## Public API

Current primary APIs:

- `Butler.chat/2`
  - freeform chat/runtime loop for host-supplied tools
- `Butler.extract_intent/2`
  - strict JSON extraction stage for intent classification and parameter capture
- `Butler.available_providers/1`
- `Butler.resolved_provider/1`

Core modules:

- `Butler.Chat`
- `Butler.Providers`
- `Butler.Providers.<Vendor>`
- `Butler.Tools`
- `Butler.Tool`
- `Butler.Tools.WebSearch`
- `Butler.Telemetry`

Roadmap and staged-runtime tasks live in [docs/butler-roadmap.md](docs/butler-roadmap.md) and [docs/chat_todo.md](docs/chat_todo.md).

## Usage

```bash
mix deps.get
mix test
mix test --only live   # calls real models, for each API key in the environment
```

Planning-only example:

```elixir
tools = [
  %{
    name: :list_live_tournaments,
    description: "List the tournaments currently in progress",
    scope: :read
  },
  %{
    name: :create_tournament,
    description: "Create a tournament for an organization the current user manages",
    scope: :write
  }
]

messages = [
  %{role: :user, content: "Create a tournament for our spring robotics invitational"}
]

Butler.chat(messages,
  provider: :internal,
  tools: tools,
  instructions: "You are the Tournamentastic operations assistant.",
  context: %{user_id: 42, organization_id: 7}
)
```

That call gives Butler a tool catalog and returns the next suggested tool call or
assistant response. It does not execute host workflows unless you provide an
`execute_tool` callback. Add `hold_writes: true` to have Butler return any tool that is
not `scope: :read` in `pending_tool_calls` for the user to approve, instead of running it.

Runnable tool-loop example:

```elixir
tools = [
  Butler.Tools.WebSearch,
  %{
    name: :create_tournament,
    description: "Create a tournament for an organization the current user manages",
    scope: :write
  }
]

execute_tool = fn
  "web_search", params, _exec_context ->
    Butler.Tools.WebSearch.execute(params, %{})

  "create_tournament", params, exec_context ->
    MyApp.Tournaments.create_from_butler(params, exec_context.context)
end

Butler.chat(
  [%{role: :user, content: "Look up the latest robotics invitational dates and create a draft tournament"}],
  provider: :openai,
  tools: tools,
  execute_tool: execute_tool,
  instructions: "You are the Tournamentastic operations assistant.",
  context: %{user_id: 42, organization_id: 7}
)
```

Structured extraction example:

```elixir
messages = [
  %{role: :user, content: "Create a 16 team basketball bracket for Nightfall Esports"}
]

intents = [
  %{
    name: "create_tournament_blueprint",
    description: "Create or copy a tournament blueprint",
    parameters: %{
      organization_name: "Organization name",
      discipline_slug: "Discipline slug",
      format_type: "Tournament format",
      entrant_count: "Number of entrants"
    }
  },
  %{name: "unknown", description: "Fallback intent", parameters: %{}}
]

Butler.extract_intent(messages,
  provider: :openai,
  model: "gpt-5.4-nano",
  intents: intents,
  instructions: "You are the extraction stage for a tournament assistant."
)
```

To opt into Butler's shared web-search capability, expose the built-in tool module:

```elixir
tools = [
  Butler.Tools.WebSearch,
  MyApp.Butler.Tools.ListProjects
]
```

Adding a tool module to `tools:` only advertises that tool to the model. The host
application still decides whether and how to execute it through `execute_tool`.

## Configuration

All configuration is passed as call-time options to `Butler.chat/2` or `Butler.extract_intent/2`. Butler does not read application config or environment variables for provider selection — the host app owns that.

Example with a custom local provider:

```elixir
Butler.chat(messages,
  provider: :private_llama,
  fallback_providers: [:openai, :internal],
  providers: [
    private_llama: [
      name: "Private Llama",
      adapter: Butler.Providers.OpenAICompatible,
      api_base: "http://localhost:8080/v1",
      default_model: "llama3.2:3b",
      requires_api_key: false
    ]
  ],
  provider_options: [
    private_llama: [model: "llama3.2:3b"],
    openai: [api_key: System.get_env("OPENAI_API_KEY")]
  ]
)
```

Stage-specific overrides are also supported:

```elixir
Butler.extract_intent(messages,
  provider: :openai,
  model: "gpt-5.4-mini",
  extract_provider: :openai,
  extract_model: "gpt-5.4-nano"
)
```

Or with grouped stage maps:

```elixir
Butler.extract_intent(messages,
  provider: :openai,
  stage_providers: %{extract: :openai},
  stage_models: %{extract: "gpt-5.4-nano"}
)
```

Butler will try the primary provider first, then move through the fallback list on retryable runtime failures such as timeouts, connection failures, rate limits, retired models (404), and 5xx responses.

## Built-In Web Search

Butler can provide a reusable `web_search` tool across multiple host apps.
It remains opt-in: each host app decides whether to add `Butler.Tools.WebSearch`
to its tool registry.

Current built-in adapter:

- `Butler.WebSearch.Tavily`

Web search configuration falls back to the `BUTLER_WEB_SEARCH_ADAPTER` and `TAVILY_API_KEY` environment variables when not overridden by opts. The host app can also pass config directly when calling `Butler.WebSearch.search/2`.

Once configured, Butler-powered chatbots can use `web_search` for current events,
external facts, and grounded lookups without each host app having to rebuild the
same tool from scratch.

The host application must still dispatch the tool call. A minimal pattern looks
like this:

```elixir
execute_tool = fn
  "web_search", params, _exec_context ->
    Butler.Tools.WebSearch.execute(params, %{})

  tool_name, params, exec_context ->
    MyApp.Butler.Executor.execute(tool_name, params, exec_context)
end
```

## Recommended Host Pattern

Butler works best when the host app uses a staged runtime:

1. extract intent and parameters with `Butler.extract_intent/2`
2. let the host app choose a deterministic workflow
3. let the host app execute validated actions
4. optionally use `Butler.chat/2` or a template to summarize the result

Smaller models perform much better when they are constrained to:

- intent classification
- parameter extraction
- clarification detection
- short response phrasing

rather than open-ended tool planning.

## Tournamentastic Integration

`tournamentastic` should remain the source of truth for:

- authentication
- organization and tournament permissions
- event data
- write authorization

That means `tournamentastic` should pass Butler:

- the active user context
- the tool catalog allowed for the current surface
- any system instructions specific to the current page or workflow

Butler can then orchestrate responses without owning the permission boundary itself.
