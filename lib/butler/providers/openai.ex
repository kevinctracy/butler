defmodule Butler.Providers.OpenAI do
  @moduledoc """
  OpenAI Responses API adapter for Butler.

  This adapter sends normalized Butler messages to `/responses` and returns the
  extracted text output plus usage metadata.
  """

  alias Butler.Providers.HTTPHelpers

  @behaviour Butler.Providers.Provider

  @impl true
  def display_name, do: "OpenAI"

  @impl true
  def capabilities do
    %{tools: true, streaming: true, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider_settings: settings} = context) do
    if blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      request_body =
        %{
          model: context[:model] || settings.model,
          input: Enum.map(messages, &serialize_message/1),
          instructions: context[:instructions],
          store: false
        }
        |> Enum.reject(fn {_key, value} -> is_nil(value) end)
        |> Map.new()

      url =
        String.trim_trailing(settings.api_base || "https://api.openai.com/v1", "/") <>
          "/responses"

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
    [{"authorization", "Bearer #{settings.api_key}"}] ++ (settings.headers || [])
  end

  defp extract_output_text(%{"output_text" => text}) when is_binary(text) and text != "", do: text

  defp extract_output_text(%{"output" => output}) when is_list(output) do
    output
    |> Enum.flat_map(fn item ->
      case item do
        %{"type" => "message", "content" => content} when is_list(content) ->
          Enum.flat_map(content, fn
            %{"text" => text} when is_binary(text) and text != "" -> [text]
            _part -> []
          end)

        _item ->
          []
      end
    end)
    |> Enum.join("\n\n")
    |> case do
      "" -> "The provider returned an empty response."
      text -> text
    end
  end

  defp extract_output_text(_body), do: "The provider returned an empty response."

  defp classify_http_error(status, body), do: HTTPHelpers.classify_http_error(status, body)
  defp classify_request_error(exception), do: HTTPHelpers.classify_request_error(exception)
  defp blank?(value), do: HTTPHelpers.blank?(value)
end
