defmodule Butler.Providers.OpenAICompatible do
  @moduledoc """
  Generic Chat Completions adapter for OpenAI-compatible providers.

  Butler uses this for vendors that expose an OpenAI-style `/chat/completions`
  interface, including custom providers registered through config.
  """

  @behaviour Butler.Providers.Provider

  @impl true
  def display_name, do: "OpenAI Compatible"

  @impl true
  def capabilities do
    %{tools: false, streaming: false, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider: provider, provider_settings: settings} = context) do
    if provider_requires_api_key?(provider) and blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      request_body =
        %{
          model: context[:model] || settings.model,
          messages: serialize_messages(messages, context[:instructions])
        }
        |> Enum.reject(fn {_key, value} -> is_nil(value) end)
        |> Map.new()

      url =
        String.trim_trailing(settings.api_base || "", "/") <>
          "/chat/completions"

      request_options =
        settings.request_options
        |> Keyword.merge(
          url: url,
          headers: authorization_headers(settings),
          json: request_body
        )

      case Req.post(request_options) do
        {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
          {:ok,
           %{
             content: extract_output_text(body),
             usage: body["usage"],
             mode: :live
           }}

        {:ok, %Req.Response{status: status, body: body}} ->
          {:error, classify_http_error(status, body)}

        {:error, exception} ->
          {:error, classify_request_error(exception)}
      end
    end
  end

  @impl true
  def status(settings, definition) do
    cond do
      definition.requires_api_key and blank?(settings.api_key) ->
        %{
          code: :missing_api_key,
          message: missing_api_key_message(definition),
          ready?: false
        }

      blank?(settings.model) ->
        %{
          code: :missing_model,
          message: "Set a model for #{definition.name} to enable it.",
          ready?: false
        }

      blank?(settings.api_base) ->
        %{
          code: :missing_api_base,
          message: "Set an API base for #{definition.name} to enable it.",
          ready?: false
        }

      true ->
        %{code: :ready, message: "#{definition.name} is configured.", ready?: true}
    end
  end

  defp serialize_messages(messages, instructions) do
    instruction_messages =
      case blank?(instructions) do
        true -> []
        false -> [%{role: "system", content: instructions}]
      end

    instruction_messages ++ Enum.map(messages, &serialize_message/1)
  end

  defp serialize_message(message) do
    case message[:role] do
      role when role in [:tool, "tool"] ->
        %{
          role: "system",
          content: render_tool_message(message)
        }

      role ->
        %{
          role: role |> to_string(),
          content: message[:content] || ""
        }
    end
  end

  defp render_tool_message(message) do
    """
    Tool result for #{message[:name] || "unknown_tool"}:
    #{message[:content] || ""}
    """
  end

  defp authorization_headers(settings) do
    auth_headers =
      if blank?(settings.api_key), do: [], else: [{"authorization", "Bearer #{settings.api_key}"}]

    Keyword.merge(auth_headers, settings.headers || [])
  end

  defp provider_requires_api_key?(%{requires_api_key: false}), do: false
  defp provider_requires_api_key?(_provider), do: true

  defp extract_output_text(%{"choices" => [%{"message" => %{"content" => content}} | _rest]})
       when is_binary(content) and content != "",
       do: content

  defp extract_output_text(%{"choices" => [%{"message" => %{"content" => content}} | _rest]})
       when is_list(content) do
    content
    |> Enum.flat_map(fn
      %{"type" => "text", "text" => text} when is_binary(text) and text != "" -> [text]
      %{"text" => text} when is_binary(text) and text != "" -> [text]
      _part -> []
    end)
    |> Enum.join("\n\n")
    |> case do
      "" -> "The provider returned an empty response."
      text -> text
    end
  end

  defp extract_output_text(_body), do: "The provider returned an empty response."

  defp extract_error_message(%{"error" => %{"message" => message}}) when is_binary(message),
    do: message

  defp extract_error_message(body), do: "Provider request failed: #{inspect(body)}"

  defp classify_http_error(status, body) when status in [408, 409, 425, 429] do
    {:http_error, status, extract_error_message(body)}
  end

  defp classify_http_error(status, body) when status >= 500 do
    {:server_error, status, extract_error_message(body)}
  end

  defp classify_http_error(_status, body), do: extract_error_message(body)

  defp classify_request_error(%Req.TransportError{reason: :timeout}),
    do: {:timeout, "request timed out"}

  defp classify_request_error(%Req.TransportError{reason: :econnrefused}),
    do: {:request_failed, :econnrefused}

  defp classify_request_error(exception), do: {:request_failed, Exception.message(exception)}

  defp missing_api_key_message(%{api_key_env: nil, name: name}) do
    "Set an API key for #{name} to enable it."
  end

  defp missing_api_key_message(%{api_key_env: env_name, name: name}) do
    "Set #{env_name} to enable #{name}."
  end

  defp blank?(value), do: value in [nil, ""]
end
