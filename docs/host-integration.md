# Integrating Butler into a host app

This guide takes an Elixir app from nothing to a working assistant with its own
tools, a confirmation step for writes, and tests. The examples use an app called
`MyApp` that manages projects.

Butler talks to the model and runs the tool loop. Your app keeps everything that
matters if it goes wrong:

| Butler | Your app |
| --- | --- |
| Calls the provider and falls back to the next one | Holds API keys and picks providers |
| Describes your tools to the model | Decides which tools this user may see |
| Checks tool calls against your schemas and lets the model fix mistakes | Authorizes and executes them |
| Holds write tools until they are approved | Asks the user to approve them |
| Extracts an intent and parameters | Stores conversations and renders the UI |

## 1. Add the dependency

Butler is not on Hex. Install it from git:

```elixir
# mix.exs
{:butler, git: "https://github.com/kevinctracy/butler.git", branch: "main"}
```

`mix.lock` pins the exact commit, so a push to Butler changes nothing in your app
until you run `mix deps.update butler`. To pin in `mix.exs` as well, use
`ref: "<sha>"`. Do not use the `v0.1.0` tag: it predates `Butler.extract_intent/2`.

Requirements:

- Elixir 1.15 or later. Butler is developed on Elixir 1.20 and OTP 29.
- Req 0.7 or later. If your app pins `{:req, "~> 0.5.0"}` or `"~> 0.6.0"`, raise it first.
- `git` in any Docker image that runs `mix deps.get`.

Butler has no processes, migrations or endpoints, so there is nothing to add to your
supervision tree.

## 2. Configure it

Keep the settings under **your** app's name and pass them to Butler on each call.
Butler does not read `config :butler, ...`.

```elixir
# config/runtime.exs
import Config

config :my_app, MyApp.Assistant,
  provider: :anthropic,
  fallback_providers: [:openai],
  allow_internal_fallback: false,
  provider_options: [
    anthropic: [api_key: System.get_env("ANTHROPIC_API_KEY"), model: "claude-sonnet-5-6"],
    openai: [api_key: System.get_env("OPENAI_API_KEY"), model: "gpt-5.4-mini"]
  ],
  web_search: [
    adapter: Butler.WebSearch.Tavily,
    api_key: System.get_env("TAVILY_API_KEY")
  ]
```

Three rules prevent most configuration bugs:

- **Set `allow_internal_fallback: false`.** The default is `true`, which means a
  missing API key silently swaps in Butler's offline `:internal` provider. It also
  does so *before* trying `fallback_providers`, so your real fallback never runs.
- **Give every provider its own `model` and `api_key`, nested under its name.** A
  top-level `model:` or `api_base:`, or an un-nested `provider_options: [api_key: ...]`,
  applies only to the primary provider. Fallbacks use what is nested under their own
  name, then the key variable and default model in the table below. A fallback that
  still has no key or model is skipped.
- **Name the model yourself.** Providers retire models. Butler then moves to the next
  provider, so the only sign may be a `warning`.

### Providers

| Provider | Key read from the environment | Default model |
| --- | --- | --- |
| `:anthropic` | `ANTHROPIC_API_KEY` | `claude-sonnet-5-6` |
| `:openai` | `OPENAI_API_KEY` | `gpt-5.4-mini` |
| `:openrouter` | `OPENROUTER_API_KEY` | none, set one |
| `:groq` | `GROQ_API_KEY` | none, set one |
| `:xai` | `XAI_API_KEY` | none, set one |
| `:together` | `TOGETHER_API_KEY` | none, set one |
| `:fireworks` | `FIREWORKS_API_KEY` | none, set one |
| `:deepinfra` | `DEEPINFRA_API_KEY` | none, set one |
| `:internal` | none | offline keyword matcher for local development |

The environment variable is used only when you do not pass an `api_key`.

Any server with an OpenAI-style `/chat/completions` endpoint can be added as data:

```elixir
providers: [
  private_llama: [
    name: "Private Llama",
    adapter: Butler.Providers.OpenAICompatible,
    api_base: "http://localhost:8080/v1",
    default_model: "llama3.2:3b",
    requires_api_key: false,
    request_options: [receive_timeout: 120_000]
  ]
]
```

Every provider also accepts `headers`, which override Butler's own headers of the same
name, and `request_options`, which are passed to Req. Butler waits up to 120 seconds for
a reply unless you set `receive_timeout`.

Butler moves to the next provider when one is missing its key or model, and after a
timeout, connection failure, 404, 408, 409, 425, 429 or 5xx. It stays with that provider
for the rest of the reply. Any other error, such as a rejected key, is returned to you.

### How tools reach the model

| `tool_calling` | What Butler does | Default for |
| --- | --- | --- |
| `:native` | Uses the provider's own tool API | Every hosted provider in the table above |
| `:text` | Describes tools in the instructions and has the model answer in JSON | Providers you add, and your own adapters |

Native is more reliable. Turn it on for a provider you add if its server and model
support tools, with `tool_calling: :native` next to `adapter:`. If a hosted model
rejects requests that contain tools, which some on OpenRouter do, set
`tool_calling: :text` under that provider in `provider_options`.

With `:native`, do not describe a reply format or a JSON envelope in your
`instructions`. The model already knows how to call tools.

## 3. Define tools

A tool is a module that describes itself and does one thing. `definition/0` is what
the model sees; `execute/2` runs in your app.

```elixir
# lib/my_app/assistant/tools/list_projects.ex
defmodule MyApp.Assistant.Tools.ListProjects do
  @behaviour Butler.Tool

  @impl true
  def definition do
    %{
      name: :list_projects,
      description: "List the user's projects and their ids.",
      scope: :read
    }
  end

  @impl true
  def execute(_params, %{scope: scope}) do
    {:ok, %{projects: MyApp.Projects.list_projects(scope)}}
  end
end
```

```elixir
# lib/my_app/assistant/tools/archive_project.ex
defmodule MyApp.Assistant.Tools.ArchiveProject do
  @behaviour Butler.Tool

  @impl true
  def definition do
    %{
      name: :archive_project,
      description: "Archive one project by id.",
      scope: :write,
      input_schema: %{
        type: "object",
        properties: %{project_id: %{type: "integer", description: "The project's id."}},
        required: ["project_id"]
      }
    }
  end

  @impl true
  def execute(%{"project_id" => id}, %{scope: scope}) do
    MyApp.Projects.archive_project(scope, id)
  end

  def execute(_params, _context), do: {:error, "project_id is required"}
end
```

- **Return `{:ok, result}` or `{:error, reason}`.** Do not raise: Butler does not
  rescue, so an exception takes down the calling process.
- **Describe arguments in `input_schema`.** Butler checks `type`, `properties`,
  `required`, `items` and `enum` before your code runs, and converts harmless mismatches
  such as `"7"` for an integer. Invalid calls go back to the model and never reach your
  executor. Other JSON Schema keywords, such as `minimum`, are not checked. A tool with no
  schema gets whatever the model sent.
- **Arguments have string keys**, spelled the way your schema declares them.
- **Write errors for the model to read.** It sees the `reason` of a failed read and can try
  again, so `"No project 12. Call list_projects for valid ids."` beats `:not_found`.
- **Return plain maps of only the fields the model needs.** Results are sent to the
  provider. A returned struct is flattened with every field it has, including ones
  you may not want to share.

## 4. Write the assistant module

This is the only module that calls Butler. Avoid naming it `MyApp.Butler`: once
aliased, `Butler.chat/2` would resolve to your module instead of the library.

```elixir
# lib/my_app/assistant.ex
defmodule MyApp.Assistant do
  alias MyApp.Assistant.Tools

  @tools [Tools.ListProjects, Tools.ArchiveProject]

  @doc "Answers a prompt. `history` is a list of `%{role: role, content: text}`."
  def reply(scope, prompt, history \\ []) do
    tools = tools_for(scope)

    opts =
      butler_opts() ++
        [
          tools: tools,
          hold_writes: true,
          instructions: instructions(),
          execute_tool: fn name, arguments, _exec_context ->
            execute_tool(scope, tools, name, arguments)
          end
        ]

    case Butler.chat(history ++ [%{role: :user, content: prompt}], opts) do
      {:ok, response} ->
        {:ok, Map.take(response, [:content, :steps, :pending_tool_calls])}

      {:error, reason} ->
        {:error, Butler.Chat.format_error(reason)}
    end
  end

  @doc "Runs one pending tool call that the user has approved in the UI."
  def approve(scope, %{name: name, arguments: arguments}) do
    execute_tool(scope, tools_for(scope), name, arguments)
  end

  # Decide here which tools this user gets, by role, plan or page.
  defp tools_for(_scope) do
    if Butler.WebSearch.configured?(web_search_opts()) do
      @tools ++ [Butler.Tools.WebSearch]
    else
      @tools
    end
  end

  # Look the tool up in the list this user is allowed to use. Permissions may have
  # changed between the reply and the approval.
  defp execute_tool(scope, tools, name, arguments) do
    case Butler.Tools.lookup(tools, name) do
      nil ->
        {:error, "Unknown tool #{inspect(name)}"}

      %{module: module} ->
        module.execute(arguments, %{scope: scope, web_search: web_search_opts()})
    end
  end

  defp instructions do
    """
    You are the assistant inside MyApp, a project tracker.
    Today is #{Date.utc_today()}.
    Look up ids with a read tool before calling a write tool.
    """
  end

  defp butler_opts do
    Keyword.take(config(), [
      :provider,
      :fallback_providers,
      :allow_internal_fallback,
      :providers,
      :provider_options
    ])
  end

  defp web_search_opts, do: Keyword.get(config(), :web_search, [])

  defp config, do: Application.get_env(:my_app, __MODULE__, [])
end
```

### Approving writes

**Set `hold_writes: true`.** It is off by default, and without it Butler only *asks* the
model to confirm first. A model that skips that step gets its write executed.

With it on, Butler runs read tools as usual and stops at the first tool that is not
marked `scope: :read`. A tool with no scope counts as a write. That call and any after
it come back in `pending_tool_calls`, each with its `name`, `arguments` and `scope`.
The arguments have already been checked and converted.

Show the user each pending call and its arguments, and run `approve/2` on them in order
once they agree. Keep the calls on the server, for example in LiveView assigns. Do not
round-trip them through the browser, where they could be edited.

`approve/2` does not go back to the model, so your authorization checks have to live in
the functions your tools call. To let the model carry on afterwards, call `reply/3`
again with the outcome in `history`, as
`%{role: :tool, name: "archive_project", content: "Archived project 7"}`.

### What `Butler.chat/2` returns

`{:ok, response}` with these keys, or `{:error, reason}`. The reason can be a string,
atom or tuple, so pass it through `Butler.Chat.format_error/1` before showing it.

| Key | Meaning |
| --- | --- |
| `content` | Text to show the user |
| `steps` | Tools that ran: `%{tool, arguments, status, result}`, or `error` in place of `result` |
| `pending_tool_calls` | Calls waiting for approval. Always `[]` unless `hold_writes` is on |
| `warning` | Fallbacks, failed tools or the step limit. Log it; do not show it to users |
| `confidence` | The model's own estimate from 0.0 to 1.0, or `nil` |
| `requires_confirmation` | The model says it is asking permission. A hint, not a safeguard |
| `provider`, `provider_name`, `model` | What actually answered |
| `usage` | Token counts for the whole reply, over every model call: `"prompt_tokens"`, `"completion_tokens"`, `"total_tokens"` and any others the provider reports. `nil` if it reports none |
| `tool_calls` | Calls the model asked for last, including any that were not run |
| `raw_content` | Unparsed model output, for debugging |

**A failed tool still returns `{:ok, response}`.** What happens next depends on the tool:

- **Invalid arguments, an unknown tool name, or a failed read** go back to the model, which
  can correct itself. `steps` then has an `:error` entry followed by later ones. Each
  attempt counts toward `max_steps`.
- **A failed write** ends the loop, because it may have partly happened and repeating it
  could do it twice. `content` is what the model said *before* the failure, which may read
  like success, so check whether the last step has `status: :error`.

### Other options

| Option | Default | Notes |
| --- | --- | --- |
| `hold_writes` | `false` | Return write calls for approval instead of running them |
| `max_steps` | `6` | Most tool calls allowed in one reply, counting failed ones |
| `context` | `%{}` | Passed to your executor as `exec_context.context`. **The model never sees it.** Put facts it needs in `instructions` |
| `surface` | `nil` | A label for where the chat lives, passed to your executor |

Put system text in `instructions`, not in a `:system` message: the Anthropic adapter
drops `:system` messages.

Tool results are sent to the model as data, never with the authority of your
instructions. That makes it harder for a web page or a user's text to steer the model,
but not impossible, so keep `hold_writes` on for anything that changes data.

## 5. Call it from the UI

A reply can take many seconds and several model calls, so keep it out of the LiveView
process:

```elixir
def handle_event("send", %{"prompt" => prompt}, socket) do
  %{current_scope: scope, history: history} = socket.assigns

  {:noreply,
   socket
   |> assign(:thinking?, true)
   |> start_async(:reply, fn -> MyApp.Assistant.reply(scope, prompt, history) end)}
end

def handle_async(:reply, {:ok, {:ok, reply}}, socket) do
  {:noreply,
   assign(socket, thinking?: false, answer: reply.content, pending: reply.pending_tool_calls)}
end

def handle_async(:reply, {:ok, {:error, message}}, socket) do
  {:noreply, socket |> assign(:thinking?, false) |> put_flash(:error, message)}
end

def handle_async(:reply, {:exit, _reason}, socket) do
  {:noreply, socket |> assign(:thinking?, false) |> put_flash(:error, "Something went wrong.")}
end
```

Butler stores nothing between calls. Save the user and assistant messages yourself and
pass the recent ones back as `history`.

## 6. Use intents for predictable workflows

For a known set of multi-step jobs, let the model work out what the user wants and let
your code do the rest. This is cheaper, easier to test, and works well on small models.

```elixir
# lib/my_app/assistant/intents.ex
defmodule MyApp.Assistant.Intents do
  @intents [
    %{
      name: "create_project",
      description: "Create a new project",
      parameters: %{name: "Project name", due_on: "Due date as YYYY-MM-DD"}
    },
    %{name: "unknown", description: "Anything else", parameters: %{}}
  ]

  def next_step(prompt, butler_opts) do
    opts = [intents: @intents, instructions: "You sort requests for MyApp."] ++ butler_opts

    case Butler.extract_intent([%{role: :user, content: prompt}], opts) do
      {:ok, %{clarification_question: question}} when is_binary(question) ->
        {:ask, question}

      {:ok, %{intent: "create_project", confidence: confidence, parameters: %{"name" => name}}}
      when confidence >= 0.5 ->
        {:preview, :create_project, %{name: name}}

      {:ok, _unclear} ->
        :use_chat

      {:error, _message} ->
        :use_chat
    end
  end
end
```

The result has `intent`, `parameters`, `missing_parameters`, `confidence`,
`requires_confirmation` and `clarification_question`. Parameter keys are strings.
Butler does not check the intent against your list, so always keep a catch-all clause.

To use a cheaper model for this stage only, pass `extract_provider:` and
`extract_model:`. A different provider needs its own settings under `provider_options`,
although a top-level `api_base:` still applies to it. The `:internal` provider cannot
extract intents and always returns an error.

## 7. Web search (optional)

The assistant module above already offers `Butler.Tools.WebSearch` when a key is
present. It reads its settings from the `web_search` key of the context map you pass
to `execute/2`. Settings you leave out come from these environment variables:

`BUTLER_WEB_SEARCH_ADAPTER` (`tavily`), `TAVILY_API_KEY`,
`BUTLER_WEB_SEARCH_MAX_RESULTS`, `BUTLER_WEB_SEARCH_TOPIC`, `BUTLER_WEB_SEARCH_DEPTH`,
`BUTLER_WEB_SEARCH_TIME_RANGE`, `BUTLER_WEB_SEARCH_INCLUDE_DOMAINS` and
`BUTLER_WEB_SEARCH_EXCLUDE_DOMAINS`.

To use another search service, implement `Butler.WebSearch.Adapter` and pass it as
`adapter:`.

## 8. Test it without a real model

Write a provider that replays scripted answers. Adapters run in the process that calls
Butler, so the process dictionary keeps tests isolated and `async`.

```elixir
# test/support/scripted_provider.ex
defmodule MyApp.ScriptedProvider do
  @behaviour Butler.Providers.Provider

  def script(replies), do: Process.put(__MODULE__, replies)

  @impl true
  def display_name, do: "Scripted"

  @impl true
  def capabilities, do: %{tools: true, streaming: false, reasoning: false}

  @impl true
  def chat(_messages, _context) do
    # Butler asks again after each tool call and after each mistake, so script a reply
    # for every one of those turns.
    [reply | rest] = Process.get(__MODULE__)
    Process.put(__MODULE__, rest)
    {:ok, %{content: reply}}
  end
end
```

```elixir
# config/test.exs
import Config

config :my_app, MyApp.Assistant,
  provider: :scripted,
  allow_internal_fallback: false,
  providers: [
    scripted: [
      adapter: MyApp.ScriptedProvider,
      requires_api_key: false,
      requires_model: false
    ]
  ]
```

`config/runtime.exs` also runs in tests. Wrap the block from step 2 in
`if config_env() != :test do ... end` so that it does not override this one.

```elixir
# test/my_app/assistant_test.exs
defmodule MyApp.AssistantTest do
  use ExUnit.Case, async: true

  alias MyApp.Assistant
  alias MyApp.ScriptedProvider

  @scope %{user_id: 1}

  test "runs a read tool and returns the final answer" do
    ScriptedProvider.script([
      ~s({"tool_calls": [{"name": "list_projects", "arguments": {}}]}),
      ~s({"assistant_message": "You have one project.", "tool_calls": [], "done": true})
    ])

    assert {:ok, reply} = Assistant.reply(@scope, "What am I working on?")
    assert reply.content == "You have one project."
    assert [%{tool: "list_projects", status: :ok}] = reply.steps
  end

  test "holds a write until the user approves it" do
    ScriptedProvider.script([
      ~s({"tool_calls": [{"name": "archive_project", "arguments": {"project_id": 7}}]})
    ])

    assert {:ok, %{steps: [], pending_tool_calls: [pending]}} =
             Assistant.reply(@scope, "Archive project 7")

    assert %{name: "archive_project", arguments: %{"project_id" => 7}} = pending
    assert {:ok, %{archived: 7}} = Assistant.approve(@scope, pending)
  end

  test "rejects a tool the user was not given" do
    ScriptedProvider.script([
      ~s({"tool_calls": [{"name": "delete_everything", "arguments": {}}]}),
      ~s({"assistant_message": "I cannot do that.", "tool_calls": [], "done": true})
    ])

    assert {:ok, %{steps: [step]}} = Assistant.reply(@scope, "Delete it all")
    assert %{status: :error, error: "Unknown tool" <> _rest} = step
  end
end
```

## 9. Monitor it

Butler emits `:telemetry` events for each reply, model request and tool, and whenever it
falls back to another provider:

```elixir
# lib/my_app/assistant/telemetry.ex
defmodule MyApp.Assistant.Telemetry do
  require Logger

  # Call this once, from MyApp.Application.start/2.
  def attach do
    :telemetry.attach_many(
      "my-app-assistant",
      [[:butler, :chat, :stop], [:butler, :provider, :fallback]],
      &__MODULE__.handle_event/4,
      nil
    )
  end

  def handle_event([:butler, :chat, :stop], %{duration: duration}, metadata, _config) do
    ms = System.convert_time_unit(duration, :native, :millisecond)
    tokens = metadata[:usage]["total_tokens"]
    Logger.info("assistant #{metadata.status} in #{ms}ms, #{tokens || "unknown"} tokens")
  end

  def handle_event([:butler, :provider, :fallback], _measurements, metadata, _config) do
    Logger.warning("assistant left #{metadata.from} for #{metadata.to}: #{metadata.reason}")
  end
end
```

`Butler.Telemetry` lists every event and its metadata. Events never contain messages,
tool arguments or tool results.

## 10. Upgrade Butler later

1. Commit and push the change to Butler's `main` branch.
2. In the host app, run `mix deps.update butler`.
3. Run the host app's tests and commit the changed `mix.lock`.
4. Deploy the host app. Production runs the commit in `mix.lock`, so pushing to Butler
   alone changes nothing there.

Butler's own tests never call a real model. To check it against the providers you have
keys for, run `mix test --only live` in the Butler repository. It makes paid requests.

To try a Butler change in a host app before pushing it, point at your local checkout
and leave that line uncommitted:

```elixir
{:butler, path: "../butler"}
```

## Before you ship

- [ ] `allow_internal_fallback: false`, and every provider in the chain has its own key and model
- [ ] The executor looks tools up in the list this user is allowed to use
- [ ] `hold_writes: true` is set, and every read tool is marked `scope: :read`
- [ ] Functions called by tools check permissions themselves
- [ ] A failed write is shown as a failure, and `warning` is logged
- [ ] Tool results contain only data you are willing to send to the provider

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Replies mention "Butler's internal planning provider" | The provider's key is missing and `allow_internal_fallback` is on |
| `"No AI provider is configured for Butler."` | `provider` is unset or misspelled |
| The fallback provider is skipped | It has no key or model of its own under `provider_options` |
| A read tool waits for approval | It is missing `scope: :read` |
| Errors about a model that used to work, or an unexpected fallback | The provider retired it. Set a current one |
| Replies contain raw JSON, or say the model returned an invalid tool plan | The model cannot follow the text protocol. Offer fewer tools, use a stronger model, or set `tool_calling: :native` if its server supports it |
| The provider rejects every request that has tools | The model does not support them. Set `tool_calling: :text` for it |
| `"The model reached its output limit before its tool call was complete."` | The call was too long. Have the tool accept smaller batches |
| The assistant says it did something, but nothing changed | A write failed. Check `response.steps` and `response.warning` |
