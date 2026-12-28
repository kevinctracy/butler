defmodule Butler.Providers.Anthropic do
  @moduledoc """
  Anthropic Messages API adapter for Butler.

  Requires an `ANTHROPIC_API_KEY` environment variable or an `api_key` in
  provider options. The `anthropic-version` header is set automatically.
  """

  alias Butler.Providers.HTTPHelpers
  alias Butler.Tools

  @behaviour Butler.Providers.Provider

  @api_base "https://api.anthropic.com/v1"
  @anthropic_version "2023-06-01"
  @default_model "claude-sonnet-5-6"

  # Current Claude models always think, and thinking counts toward `max_tokens`.
  @default_max_tokens 16_000

  @impl true
  def display_name, do: "Anthropic"

  @impl true
  def capabilities do
    %{tools: true, native_tools: true, streaming: false, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider_settings: settings} = context) do
    if HTTPHelpers.blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      {system, conversation} = split_messages(messages, context[:instructions])

      body =
        %{
          model: context[:model] || settings.model || @default_model,
          messages: serialize_messages(conversation),
          max_tokens: @default_max_tokens
        }
        |> maybe_put(:system, system)
        |> maybe_put(:tools, tools(context))

      url = String.trim_trailing(settings.api_base || @api_base, "/") <> "/messages"
      headers = [{"x-api-key", settings.api_key}, {"anthropic-version", @anthropic_version}]

      with {:ok, response} <- HTTPHelpers.post_json(url, headers, body, settings) do
        blocks = blocks(response)
        tool_calls = tool_calls(blocks)

        if tool_calls != [] and response["stop_reason"] == "max_tokens" do
          {:error, :incomplete_tool_call}
        else
          {:ok,
           %{
             content: blocks |> text() |> HTTPHelpers.reply_text(tool_calls),
             tool_calls: tool_calls,
             # Thinking blocks have to be sent back unchanged with the tool results.
             replay: blocks,
             usage: response["usage"],
             mode: :live
           }}
        end
      end
    end
  end

  @impl true
  def status(settings, _definition) do
    if HTTPHelpers.blank?(settings.api_key) do
      %{
        code: :missing_api_key,
        message: "Set ANTHROPIC_API_KEY to enable Anthropic.",
        ready?: false
      }
    else
      %{code: :ready, message: "Anthropic is configured.", ready?: true}
    end
  end

  # Separates the system prompt from conversation messages.
  # The system prompt comes from context[:instructions] or the first :system message.
  defp split_messages(messages, instructions) do
    {system_messages, conversation} =
      Enum.split_with(messages, fn message -> to_string(message[:role]) == "system" end)

    if HTTPHelpers.blank?(instructions) do
      {List.first(system_messages)[:content], conversation}
    else
      {instructions, conversation}
    end
  end

  defp tools(%{tool_calling: :native, tools: [_ | _] = tools}),
    do: Enum.map(tools, &Tools.function_spec/1)

  defp tools(_context), do: nil

  # All results for one assistant turn must be in the single user message after it.
  defp serialize_messages(messages) do
    messages
    |> Enum.chunk_by(&tool_result?/1)
    |> Enum.flat_map(fn [first | _rest] = chunk ->
      if tool_result?(first) do
        [%{role: "user", content: Enum.map(chunk, &tool_result/1)}]
      else
        Enum.map(chunk, &serialize_message/1)
      end
    end)
  end

  defp tool_result?(message), do: is_binary(message[:tool_call_id])

  defp tool_result(message) do
    block = %{
      type: "tool_result",
      tool_use_id: call_id(message.tool_call_id),
      content: message[:content] || ""
    }

    if message[:status] == :error, do: Map.put(block, :is_error, true), else: block
  end

  defp serialize_message(%{replay: [_ | _] = blocks}), do: %{role: "assistant", content: blocks}

  defp serialize_message(%{tool_calls: [_ | _] = tool_calls} = message) do
    text =
      if HTTPHelpers.blank?(message[:content]),
        do: [],
        else: [%{type: "text", text: message.content}]

    calls =
      Enum.map(tool_calls, fn call ->
        %{type: "tool_use", id: call_id(call.id), name: call.name, input: call.arguments}
      end)

    %{role: "assistant", content: text ++ calls}
  end

  defp serialize_message(message) do
    case message[:role] do
      role when role in [:tool, "tool"] ->
        %{role: "user", content: HTTPHelpers.render_tool_message(message)}

      role when role in [:assistant, "assistant"] ->
        %{role: "assistant", content: message[:content] || ""}

      _role ->
        %{role: "user", content: message[:content] || ""}
    end
  end

  # After a fallback, ids can come from a provider that allows more characters.
  defp call_id(id), do: String.replace(id, ~r/[^a-zA-Z0-9_-]/, "_")

  defp blocks(%{"content" => blocks}) when is_list(blocks), do: blocks
  defp blocks(_response), do: []

  defp text(blocks) do
    for(
      %{"type" => "text", "text" => text} when is_binary(text) and text != "" <- blocks,
      do: text
    )
    |> Enum.join("\n\n")
  end

  defp tool_calls(blocks) do
    for %{"type" => "tool_use", "id" => id, "name" => name} = block <- blocks do
      %{id: id, name: name, arguments: block["input"] || %{}}
    end
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end
