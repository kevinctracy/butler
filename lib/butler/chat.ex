defmodule Butler.Chat do
  @moduledoc """
  Provider-neutral chat entrypoint for Butler.

  `chat/2` accepts normalized conversation messages and host-supplied
  runtime options such as provider selection, tools, and instructions.
  """

  alias Butler.Chat.Errors
  alias Butler.Chat.Intents
  alias Butler.Chat.NativeTools
  alias Butler.Chat.ProviderChain
  alias Butler.Chat.TextTools
  alias Butler.Chat.ToolRunner
  alias Butler.Providers
  alias Butler.Telemetry
  alias Butler.Tools
  alias Butler.Usage

  @default_instructions """
  You are Butler, a host-embedded assistant runtime.
  Stay within the host application's authorization boundaries.
  Do not claim that tools or write actions were executed unless the host confirms it.
  """

  @step_limit_warning "Butler stopped after reaching the max step limit."

  def configured_provider(opts \\ []), do: Providers.current_provider(opts)

  def available_providers(opts \\ []), do: Providers.available_providers(opts)

  defdelegate format_error(reason), to: Errors, as: :format

  @doc """
  Runs the conversation against the configured provider and, when `:execute_tool`
  is given, the tool loop.

  Butler checks each tool call against the tool's `input_schema` first. A call that
  is invalid, names an unknown tool, or fails while reading goes back to the model to
  correct. A write that fails ends the loop, because it may have partly happened.

  Pass `hold_writes: true` to stop Butler from running any tool whose scope is not
  `:read`. The loop ends at the first such call, and that call and any after it are
  returned in `:pending_tool_calls` for the host to run once the user approves.

  `:usage` in the response covers every model call in the loop.
  """
  def chat(messages, opts \\ []) when is_list(messages) do
    tools = Tools.catalog(Keyword.get(opts, :tools, []))

    loop = %{
      tools: tools,
      executor: Keyword.get(opts, :execute_tool),
      max_steps: Keyword.get(opts, :max_steps, 6),
      hold_writes?: Keyword.get(opts, :hold_writes, false) not in [false, nil],
      context: context(opts, %{tools: tools})
    }

    state = %{
      messages: normalize_messages(messages),
      steps: [],
      warnings: [],
      usage: nil,
      chain: ProviderChain.build(opts)
    }

    span(:chat, opts, fn -> next_turn(state, loop) end)
  end

  @doc """
  Runs a single-shot intent extraction against the configured provider.

  Returns `{:ok, extraction}` where `extraction` is a map with keys:
  `:intent`, `:parameters`, `:missing_parameters`, `:confidence`,
  `:requires_confirmation`, `:clarification_question`, `:provider`,
  `:provider_name`, `:model`, `:warning`, `:usage`, and `:raw_content`.

  Pass `:intents` in `opts` as a list of intent maps (`:name`, `:description`,
  `:parameters`) to constrain which intents the model may choose.
  """
  def extract_intent(messages, opts \\ []) when is_list(messages) do
    messages = normalize_messages(messages)
    intents = Intents.normalize(Keyword.get(opts, :intents, []))
    context = context(opts, %{intents: intents, stage: :extract, tool_calling: :text})
    context = %{context | instructions: Intents.instructions(context.instructions, intents)}
    chain = opts |> ProviderChain.stage_opts(:extract) |> ProviderChain.build()

    span(:extract, opts, fn ->
      with {:ok, reply, _chain} <-
             ProviderChain.request(chain, :extract, fn _resolution -> {messages, context} end),
           {:ok, extraction} <- Intents.parse(reply.response.content) do
        {:ok,
         Map.merge(extraction, %{
           provider: reply.resolution.id,
           provider_name: reply.resolution.name,
           model: reply.resolution.model,
           warning: join_warnings([reply.resolution.warning | reply.warnings]),
           usage: reply.response.usage,
           raw_content: reply.response.content
         })}
      else
        :error -> {:error, format_error(:invalid_extraction)}
        {:error, reason} -> {:error, format_error(reason)}
      end
    end)
  end

  defp next_turn(state, loop) do
    with {:ok, reply, chain} <-
           ProviderChain.request(state.chain, :chat, &prepare(&1, state, loop)) do
      decision =
        reply.response
        |> protocol(reply.resolution).decide()
        |> put_call_ids(state)

      state = %{
        state
        | chain: chain,
          usage: Usage.add(state.usage, reply.response.usage),
          warnings: state.warnings ++ [reply.resolution.warning | reply.warnings]
      }

      act(decision, reply, state, loop)
    end
  end

  defp act(decision, reply, state, loop) do
    cond do
      decision.tool_calls == [] ->
        respond(decision, reply, state)

      # When writes are held, the hold decides what waits for the user.
      decision.requires_confirmation and not loop.hold_writes? ->
        respond(decision, reply, state)

      is_nil(loop.executor) ->
        respond(decision, reply, state)

      length(state.steps) >= loop.max_steps ->
        respond(decision, reply, warn(state, @step_limit_warning))

      true ->
        state = %{state | messages: state.messages ++ [assistant_message(decision, reply)]}

        case ToolRunner.run(decision.tool_calls, state, loop) do
          {:ok, state} ->
            next_turn(state, loop)

          {:held, tool_calls, state} ->
            respond(decision, reply, state, tool_calls)

          {:halt, reason, state} ->
            warning = "Tool execution failed: #{format_error(reason)}"
            respond(decision, reply, warn(state, warning))
        end
    end
  end

  defp respond(decision, reply, state, pending_tool_calls \\ []) do
    {:ok,
     %{
       content: decision.assistant_message,
       raw_content: reply.response.content,
       provider: reply.resolution.id,
       provider_name: reply.resolution.name,
       model: reply.resolution.model,
       suggested_tools: reply.response.suggested_tools,
       tool_calls: Enum.map(decision.tool_calls, &Map.take(&1, [:name, :arguments])),
       pending_tool_calls: pending_tool_calls,
       confidence: decision.confidence,
       requires_confirmation: decision.requires_confirmation,
       steps: state.steps,
       usage: state.usage,
       warning: join_warnings(state.warnings)
     }}
  end

  defp prepare(resolution, state, loop) do
    protocol = protocol(resolution)

    context =
      Map.merge(loop.context, %{
        tool_calling: resolution.tool_calling,
        instructions:
          protocol.instructions(loop.context.instructions, loop.tools, loop.hold_writes?)
      })

    {protocol.prepare_messages(state.messages, resolution.id), context}
  end

  defp protocol(%{tool_calling: :native}), do: NativeTools
  defp protocol(_resolution), do: TextTools

  # Every call needs an id so that its result can refer to it, and text protocols and
  # some compatible APIs do not supply one.
  defp put_call_ids(decision, state) do
    turn = length(state.messages)

    tool_calls =
      decision.tool_calls
      |> Enum.with_index()
      |> Enum.map(fn {call, index} ->
        if call.id in [nil, ""], do: %{call | id: "call_#{turn}_#{index}"}, else: call
      end)

    %{decision | tool_calls: tool_calls}
  end

  defp assistant_message(decision, reply) do
    message = %{
      role: :assistant,
      content: decision.assistant_message,
      tool_calls: decision.tool_calls
    }

    # Raw output is only usable if it contains the calls that the results refer to.
    # It does not when the model wrote its calls as text.
    if reply.response.replay && reply.response.tool_calls != [] do
      Map.put(message, :replay, %{provider: reply.resolution.id, data: reply.response.replay})
    else
      message
    end
  end

  defp context(opts, fields) do
    (Keyword.get(opts, :context, %{}) || %{})
    |> Map.new()
    |> Map.merge(%{
      instructions: Keyword.get(opts, :instructions, @default_instructions),
      surface: Keyword.get(opts, :surface)
    })
    |> Map.merge(fields)
  end

  defp span(stage, opts, fun) do
    Telemetry.span(:chat, %{stage: stage, surface: Keyword.get(opts, :surface)}, fn ->
      result = fun.()
      {result, stop_metadata(result)}
    end)
  end

  defp stop_metadata({:ok, response}) do
    %{
      status: :ok,
      provider: response.provider,
      model: response.model,
      usage: response.usage,
      steps: length(Map.get(response, :steps, [])),
      pending: length(Map.get(response, :pending_tool_calls, []))
    }
  end

  defp stop_metadata({:error, reason}), do: %{status: :error, error: format_error(reason)}

  defp warn(state, warning), do: %{state | warnings: state.warnings ++ [warning]}

  defp join_warnings(warnings) do
    case warnings |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq() do
      [] -> nil
      warnings -> Enum.join(warnings, " ")
    end
  end

  defp normalize_messages(messages) do
    Enum.map(messages, fn message ->
      %{
        role: normalize_role(message[:role] || message["role"]),
        content: message[:content] || message["content"] || "",
        name: message[:name] || message["name"]
      }
      |> Map.reject(fn {_key, value} -> is_nil(value) end)
    end)
  end

  defp normalize_role(role) when role in [:user, :assistant, :system, :tool], do: role
  defp normalize_role("user"), do: :user
  defp normalize_role("assistant"), do: :assistant
  defp normalize_role("system"), do: :system
  defp normalize_role("tool"), do: :tool

  defp normalize_role(role) when is_binary(role) do
    case String.downcase(role) do
      ^role -> :user
      lowered -> normalize_role(lowered)
    end
  end

  defp normalize_role(_role), do: :user
end
