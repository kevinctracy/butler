defmodule Butler.Providers.OpenAI do
  @moduledoc """
  OpenAI Responses API adapter for Butler.
  """

  alias Butler.Providers.HTTPHelpers
  alias Butler.Tools

  @behaviour Butler.Providers.Provider

  @api_base "https://api.openai.com/v1"

  @impl true
  def display_name, do: "OpenAI"

  @impl true
  def capabilities do
    %{tools: true, native_tools: true, streaming: false, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider_settings: settings} = context) do
    if HTTPHelpers.blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      body =
        %{
          model: context[:model] || settings.model,
          input: Enum.flat_map(messages, &serialize_message/1),
          instructions: context[:instructions],
          tools: tools(context),
          store: false
        }
        |> Map.reject(fn {_key, value} -> is_nil(value) end)

      url = String.trim_trailing(settings.api_base || @api_base, "/") <> "/responses"
      headers = [{"authorization", "Bearer #{settings.api_key}"}]

      with {:ok, response} <- HTTPHelpers.post_json(url, headers, body, settings) do
        tool_calls = tool_calls(response)

        if tool_calls != [] and response["status"] == "incomplete" do
          {:error, :incomplete_tool_call}
        else
          {:ok,
           %{
             content: response |> text() |> HTTPHelpers.reply_text(tool_calls),
             tool_calls: tool_calls,
             replay: replay(response),
             usage: response["usage"],
             mode: :live
           }}
        end
      end
    end
  end

  # `strict` is off because it would require every property to be mandatory. Butler
  # checks the arguments itself.
  defp tools(%{tool_calling: :native, tools: [_ | _] = tools}) do
    Enum.map(tools, fn tool ->
      spec = Tools.function_spec(tool)

      %{
        type: "function",
        name: spec.name,
        description: spec.description,
        parameters: spec.input_schema,
        strict: false
      }
    end)
  end

  defp tools(_context), do: nil

  defp serialize_message(%{tool_call_id: id} = message) when is_binary(id) do
    [%{type: "function_call_output", call_id: id, output: message[:content] || ""}]
  end

  defp serialize_message(%{replay: [_ | _] = items}), do: items

  defp serialize_message(%{tool_calls: [_ | _] = tool_calls} = message) do
    text =
      if HTTPHelpers.blank?(message[:content]),
        do: [],
        else: [%{role: "assistant", content: message.content}]

    calls =
      Enum.map(tool_calls, fn call ->
        %{
          type: "function_call",
          call_id: call.id,
          name: call.name,
          arguments: Jason.encode!(call.arguments)
        }
      end)

    text ++ calls
  end

  defp serialize_message(message) do
    case message[:role] do
      role when role in [:tool, "tool"] ->
        [%{role: "user", content: HTTPHelpers.render_tool_message(message)}]

      role ->
        [%{role: to_string(role), content: message[:content] || ""}]
    end
  end

  # Butler does not store responses with OpenAI, so reasoning can only be sent back
  # when it came with its encrypted content. Otherwise the calls are rebuilt without it.
  defp replay(%{"output" => items}) when is_list(items) do
    replayable? =
      Enum.all?(items, fn
        %{"type" => "reasoning"} = item -> is_binary(item["encrypted_content"])
        _item -> true
      end)

    if replayable?, do: items
  end

  defp replay(_response), do: nil

  defp text(%{"output_text" => text}) when is_binary(text) and text != "", do: text

  defp text(%{"output" => items}) when is_list(items) do
    for(
      %{"type" => "message", "content" => parts} when is_list(parts) <- items,
      %{"text" => text} when is_binary(text) and text != "" <- parts,
      do: text
    )
    |> Enum.join("\n\n")
  end

  defp text(_response), do: ""

  defp tool_calls(%{"output" => items}) when is_list(items) do
    for %{"type" => "function_call", "call_id" => id, "name" => name} = item <- items do
      %{id: id, name: name, arguments: item["arguments"]}
    end
  end

  defp tool_calls(_response), do: []
end
