defmodule Butler.Chat.ToolRunner do
  @moduledoc false
  # Runs the tool calls from one model turn and records the outcome of every call,
  # because providers reject a conversation in which a call has no result.

  alias Butler.Telemetry
  alias Butler.Tools
  alias Butler.Tools.Arguments

  @doc """
  Returns:

  - `{:ok, state}` when the model should be asked what to do next
  - `{:held, tool_calls, state}` when a call needs the user's approval
  - `{:halt, reason, state}` when a write failed. It may have partly happened, so the
    model does not get to try again on its own.
  """
  def run(tool_calls, state, loop) do
    checked = Enum.map(tool_calls, &check(&1, loop.tools))

    # A turn with an unusable call runs nothing, so that the model can correct it
    # without half of its plan already carried out.
    if Enum.any?(checked, &match?({:invalid, _call, _message}, &1)) do
      {:ok, Enum.reduce(checked, state, &reject/2)}
    else
      execute(checked, state, loop)
    end
  end

  defp check(call, tools) do
    case Tools.find(tools, call.name) do
      nil ->
        available = Enum.map_join(tools, ", ", & &1.name)
        {:invalid, call, "Unknown tool #{inspect(call.name)}. Available tools: #{available}"}

      tool ->
        case Arguments.cast(call.arguments, tool.input_schema) do
          {:ok, arguments} -> {:ok, %{call | arguments: arguments}, tool}
          {:error, message} -> {:invalid, call, message}
        end
    end
  end

  defp reject({:invalid, call, message}, state), do: record(state, call, :error, message)

  defp reject({:ok, call, _tool}, state) do
    skip(state, call, "Not run, because another call in the same turn was invalid.")
  end

  defp execute([], state, _loop), do: {:ok, state}

  defp execute([{:ok, call, tool} | rest] = calls, state, loop) do
    cond do
      # Later calls are held too, even reads, because they may depend on the write.
      loop.hold_writes? and not Tools.read?(tool) ->
        {:held, Enum.map(calls, &held/1), state}

      length(state.steps) >= loop.max_steps ->
        {:ok, skip_all(calls, state, "Not run, because the step limit was reached.")}

      true ->
        case call_tool(call, tool, state, loop) do
          {:ok, result} ->
            execute(rest, record(state, call, :ok, result), loop)

          {:error, reason} ->
            state = record(state, call, :error, reason)
            state = skip_all(rest, state, "Not run, because an earlier call failed.")
            if Tools.read?(tool), do: {:ok, state}, else: {:halt, reason, state}
        end
    end
  end

  defp held({:ok, call, tool}) do
    %{name: call.name, arguments: call.arguments, scope: tool.scope}
  end

  defp call_tool(call, tool, state, loop) do
    exec_context = %{
      messages: state.messages,
      step_index: length(state.steps) + 1,
      tools: loop.tools,
      surface: loop.context.surface,
      context: loop.context
    }

    Telemetry.span(:tool, %{tool: call.name, scope: tool.scope}, fn ->
      case loop.executor.(call.name, call.arguments, exec_context) do
        {:ok, result} -> {{:ok, result}, %{status: :ok}}
        {:error, reason} -> {{:error, reason}, %{status: :error}}
      end
    end)
  end

  defp record(state, call, status, payload) do
    payload = sanitize(payload)
    payload_key = if status == :ok, do: :result, else: :error

    step =
      Map.put(
        %{tool: call.name, arguments: call.arguments, status: status},
        payload_key,
        payload
      )

    add_result(%{state | steps: state.steps ++ [step]}, call, status, payload)
  end

  defp skip_all(calls, state, message) do
    Enum.reduce(calls, state, fn {:ok, call, _tool}, state -> skip(state, call, message) end)
  end

  # The model is told, but nothing ran, so there is no step.
  defp skip(state, call, message), do: add_result(state, call, :error, message)

  defp add_result(state, call, status, payload) do
    message = %{
      role: :tool,
      name: call.name,
      tool_call_id: call.id,
      status: status,
      content: Jason.encode!(%{status: status, tool: call.name, payload: payload})
    }

    %{state | messages: state.messages ++ [message]}
  end

  # Structs, nil and booleans must be matched before the generic map and atom
  # clauses, which would otherwise swallow them.
  defp sanitize(%_struct{} = struct), do: struct |> Map.from_struct() |> sanitize()
  defp sanitize(nil), do: nil
  defp sanitize(value) when is_boolean(value) or is_binary(value) or is_number(value), do: value
  defp sanitize(value) when is_atom(value), do: Atom.to_string(value)
  defp sanitize(value) when is_list(value), do: Enum.map(value, &sanitize/1)
  defp sanitize(value) when is_tuple(value), do: value |> Tuple.to_list() |> sanitize()

  defp sanitize(value) when is_map(value) do
    Map.new(value, fn
      {key, nested} when is_atom(key) -> {Atom.to_string(key), sanitize(nested)}
      {key, nested} -> {key, sanitize(nested)}
    end)
  end

  defp sanitize(value), do: inspect(value)
end
