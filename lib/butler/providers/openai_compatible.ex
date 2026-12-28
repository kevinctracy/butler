defmodule Butler.Providers.OpenAICompatible do
  @moduledoc """
  Generic Chat Completions adapter for OpenAI-compatible providers.

  Butler uses this for vendors that expose an OpenAI-style `/chat/completions`
  interface, including custom providers registered through config.
  """

  alias Butler.Providers.HTTPHelpers
  alias Butler.Tools

  @behaviour Butler.Providers.Provider

  @impl true
  def display_name, do: "OpenAI Compatible"

  @impl true
  def capabilities do
    %{tools: true, native_tools: true, streaming: false, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider: provider, provider_settings: settings} = context) do
    if provider_requires_api_key?(provider) and HTTPHelpers.blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      body =
        %{
          model: context[:model] || settings.model,
          messages: serialize_messages(messages, context[:instructions]),
          tools: tools(context)
        }
        |> Map.reject(fn {_key, value} -> is_nil(value) end)

      url = String.trim_trailing(settings.api_base || "", "/") <> "/chat/completions"

      with {:ok, response} <-
             HTTPHelpers.post_json(url, authorization(settings), body, settings) do
        {message, finish_reason} = first_choice(response)
        tool_calls = tool_calls(message)

        if tool_calls != [] and finish_reason == "length" do
          {:error, :incomplete_tool_call}
        else
          {:ok,
           %{
             content: message |> text() |> HTTPHelpers.reply_text(tool_calls),
             tool_calls: tool_calls,
             usage: response["usage"],
             mode: :live
           }}
        end
      end
    end
  end

  @impl true
  def status(settings, definition) do
    cond do
      definition.requires_api_key and HTTPHelpers.blank?(settings.api_key) ->
        %{
          code: :missing_api_key,
          message: missing_api_key_message(definition),
          ready?: false
        }

      HTTPHelpers.blank?(settings.model) ->
        %{
          code: :missing_model,
          message: "Set a model for #{definition.name} to enable it.",
          ready?: false
        }

      HTTPHelpers.blank?(settings.api_base) ->
        %{
          code: :missing_api_base,
          message: "Set an API base for #{definition.name} to enable it.",
          ready?: false
        }

      true ->
        %{code: :ready, message: "#{definition.name} is configured.", ready?: true}
    end
  end

  defp tools(%{tool_calling: :native, tools: [_ | _] = tools}) do
    Enum.map(tools, fn tool ->
      spec = Tools.function_spec(tool)

      %{
        type: "function",
        function: %{
          name: spec.name,
          description: spec.description,
          parameters: spec.input_schema
        }
      }
    end)
  end

  defp tools(_context), do: nil

  defp serialize_messages(messages, instructions) do
    instruction_messages =
      if HTTPHelpers.blank?(instructions),
        do: [],
        else: [%{role: "system", content: instructions}]

    instruction_messages ++ Enum.map(messages, &serialize_message/1)
  end

  defp serialize_message(%{tool_call_id: id} = message) when is_binary(id) do
    %{role: "tool", tool_call_id: id, content: message[:content] || ""}
  end

  defp serialize_message(%{tool_calls: [_ | _] = tool_calls} = message) do
    %{
      role: "assistant",
      content: message[:content] || "",
      tool_calls:
        Enum.map(tool_calls, fn call ->
          %{
            id: call.id,
            type: "function",
            function: %{name: call.name, arguments: Jason.encode!(call.arguments)}
          }
        end)
    }
  end

  defp serialize_message(message) do
    case message[:role] do
      role when role in [:tool, "tool"] ->
        %{role: "user", content: HTTPHelpers.render_tool_message(message)}

      role ->
        %{role: to_string(role), content: message[:content] || ""}
    end
  end

  defp authorization(settings) do
    if HTTPHelpers.blank?(settings.api_key),
      do: [],
      else: [{"authorization", "Bearer #{settings.api_key}"}]
  end

  defp provider_requires_api_key?(%{requires_api_key: false}), do: false
  defp provider_requires_api_key?(_provider), do: true

  defp first_choice(%{"choices" => [%{"message" => %{} = message} = choice | _rest]}),
    do: {message, choice["finish_reason"]}

  defp first_choice(_response), do: {%{}, nil}

  defp text(%{"content" => content}) when is_binary(content), do: content

  defp text(%{"content" => parts}) when is_list(parts) do
    for(%{"text" => text} when is_binary(text) and text != "" <- parts, do: text)
    |> Enum.join("\n\n")
  end

  defp text(_message), do: ""

  defp tool_calls(%{"tool_calls" => tool_calls}) when is_list(tool_calls) do
    for %{"function" => %{"name" => name} = function} = tool_call <- tool_calls do
      %{id: tool_call["id"], name: name, arguments: function["arguments"]}
    end
  end

  defp tool_calls(_message), do: []

  defp missing_api_key_message(%{api_key_env: nil, name: name}) do
    "Set an API key for #{name} to enable it."
  end

  defp missing_api_key_message(%{api_key_env: env_name, name: name}) do
    "Set #{env_name} to enable #{name}."
  end
end
