# Butler

Butler is an Elixir library for embedding a provider-flexible chat agent into a host application.

Its job is to provide:

- provider-flexible chat orchestration
- a stable adapter layer for OpenAI, OpenAI-compatible vendors, and future internal models
- host-supplied tool catalogs and assistant instructions
- a clean boundary between model execution and the host app's authorization logic

Butler should not own your app's business authorization or talk directly to your app's database.

## Package Shape

Current direction:

- `Butler.chat/2`: primary public API
- `Butler.Providers`: registry for configured provider selection
- `Butler.Providers.<Vendor>`: adapter modules
- built-in OpenAI-compatible entries for `openrouter`, `groq`, `xai`, `together`, `fireworks`, and `deepinfra`
- `Butler.Tools`: host-supplied tool normalization
- `Butler.Tool`: optional behaviour for host-defined tool modules
- built-in optional tool modules such as `Butler.Tools.WebSearch`

The active provider can come from call-time options, host app config, or environment variables.

Roadmap:

- `docs/butler-roadmap.md`

## Usage

```bash
cd /Volumes/projects/schoolprojets/butler
mix deps.get
mix test
```

Example:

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

To opt into Butler's shared web search capability, expose the built-in tool module:

```elixir
tools = [
  Butler.Tools.WebSearch,
  MyApp.Butler.Tools.ListProjects
]
```

## Configuration

You can configure Butler in three ways:

1. Call-time options passed to `Butler.chat/2`
2. Host app config:

```elixir
config :butler, Butler,
  provider: :openai,
  model: "gpt-5.4-mini",
  provider_options: [api_key: System.get_env("OPENAI_API_KEY")]
```

You can also add providers as data instead of adding new hardcoded branches:

```elixir
config :butler, Butler,
  provider: :openrouter,
  providers: [
    openrouter: [
      name: "OpenRouter",
      adapter: Butler.Providers.OpenAICompatible,
      api_base: "https://openrouter.ai/api/v1",
      api_key_env: "OPENROUTER_API_KEY"
    ],
    schoolgpu: [
      name: "School GPU",
      adapter: Butler.Providers.OpenAICompatible,
      api_base: "http://localhost:8080/v1",
      default_model: "meta-llama/3.1-8b-instruct",
      api_key_env: "SCHOOLGPU_API_KEY"
    ]
  ],
  provider_options: [
    openrouter: [model: "openai/gpt-4.1-mini"],
    schoolgpu: [api_key: System.get_env("SCHOOLGPU_API_KEY")]
  ]
```

You can declare a runtime failover chain as well:

```elixir
config :butler, Butler,
  provider: :private_llama,
  fallback_providers: [:openai, :xai, :internal],
  providers: [
    private_llama: [
      name: "Private Llama",
      adapter: Butler.Providers.OpenAICompatible,
      api_base: "http://localhost:8080/v1",
      default_model: "meta-llama/3.1-8b-instruct",
      api_key_env: "PRIVATE_LLAMA_API_KEY"
    ]
  ]
```

Butler will try the primary provider first, then move through the fallback list on retryable runtime failures such as timeouts, connection failures, rate limits, and 5xx responses.

3. Environment variables:

```bash
export BUTLER_PROVIDER=openai
export OPENAI_API_KEY=...
export BUTLER_MODEL=gpt-5.4-mini
export BUTLER_FALLBACK_PROVIDERS=openrouter,xai,internal
```

## Built-In Web Search

Butler can provide a reusable `web_search` tool across multiple host apps.
It remains opt-in: each host app decides whether to add `Butler.Tools.WebSearch`
to its tool registry.

Current built-in adapter:

- `Butler.WebSearch.Tavily`

Configuration example:

```elixir
config :butler, Butler,
  web_search: [
    adapter: Butler.WebSearch.Tavily,
    api_key: System.get_env("TAVILY_API_KEY"),
    max_results: 5
  ]
```

Or via environment:

```bash
export BUTLER_WEB_SEARCH_ADAPTER=tavily
export TAVILY_API_KEY=...
export BUTLER_WEB_SEARCH_MAX_RESULTS=5
```

Once configured, Butler-powered chatbots can use `web_search` for current events,
external facts, and grounded lookups without each host app having to rebuild the
same tool from scratch.

If no external provider is configured, Butler falls back to its built-in internal planning provider so the package still works locally.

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
