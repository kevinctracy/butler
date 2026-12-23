defmodule Butler.Providers.Anthropic do
  @moduledoc """
  Anthropic Messages API adapter for Butler.

  Sends normalized Butler messages to `/messages` and returns the extracted
  text output plus usage metadata.

  Requires an `ANTHROPIC_API_KEY` environment variable or an `api_key` in
  provider options. The `anthropic-version` header is set automatically.
  """

  alias Butler.Providers.HTTPHelpers

  @behaviour Butler.Providers.Provider

  @api_base "https://api.anthropic.com/v1"
  @anthropic_version "2023-06-01"
  @default_model "claude-sonnet-5-6"

  # Current Claude models always think, and thinking counts toward `max_tokens`.
  # The response is not streamed, so no bytes arrive until the model finishes;
  # Req's 15s default receive timeout is too short for that.
  @default_max_tokens 16_000
  @receive_timeout 120_000

  @impl true
  def display_name, do: "Anthropic"

  @impl true
  def capabilities do
    %{tools: true, streaming: true, reasoning: true}
  end

  @impl true
  def chat(messages, %{provider_settings: settings} = context) do
    if blank?(settings.api_key) do
      {:error, :missing_api_key}
    else
      {system, conversation} = split_messages(messages, context[:instructions])

      request_body =
        %{
          model: context[:model] || settings.model || @default_model,
          messages: conversation,
          max_tokens: @default_max_tokens
        }
        |> maybe_put(:system, system)

      url = String.trim_trailing(settings.api_base || @api_base, "/") <> "/messages"

      case Req.post(
             url: url,
             headers: [
               {"x-api-key", settings.api_key},
               {"anthropic-version", @anthropic_version}
             ],
             json: request_body,
             receive_timeout: @receive_timeout
           ) do
        {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
          {:ok,
           %{
             content: extract_output_text(body),
             usage: normalize_usage(body["usage"]),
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
  def status(settings, _definition) do
    cond do
      blank?(settings.api_key) ->
        %{
          code: :missing_api_key,
          message: "Set ANTHROPIC_API_KEY to enable Anthropic.",
          ready?: false
        }

      true ->
        %{code: :ready, message: "Anthropic is configured.", ready?: true}
    end
  end

  # Separates the system prompt from conversation messages.
  # The system prompt comes from context[:instructions] or the first :system message.
  defp split_messages(messages, instructions) do
    system =
      case blank?(instructions) do
        false ->
          instructions

        true ->
          case Enum.find(messages, fn m -> to_string(m[:role]) == "system" end) do
            nil -> nil
            msg -> msg[:content]
          end
      end

    conversation =
      messages
      |> Enum.reject(fn m -> to_string(m[:role]) == "system" end)
      |> Enum.map(&serialize_message/1)

    {system, conversation}
  end

  defp serialize_message(message) do
    case message[:role] do
      role when role in [:tool, "tool"] ->
        %{role: "user", content: render_tool_message(message)}

      role when role in [:assistant, "assistant"] ->
        %{role: "assistant", content: message[:content] || ""}

      _role ->
        %{role: "user", content: message[:content] || ""}
    end
  end

  defp render_tool_message(message) do
    """
    Tool result for #{message[:name] || "unknown_tool"}:
    #{message[:content] || ""}
    """
  end

  defp extract_output_text(%{"content" => content}) when is_list(content) do
    content
    |> Enum.flat_map(fn
      %{"type" => "text", "text" => text} when is_binary(text) and text != "" -> [text]
      _block -> []
    end)
    |> Enum.join("\n\n")
    |> case do
      "" -> "The provider returned an empty response."
      text -> text
    end
  end

  defp extract_output_text(_body), do: "The provider returned an empty response."

  # Normalizes Anthropic usage (input_tokens/output_tokens) to the shape
  # Butler expects (prompt_tokens/completion_tokens) for consistency.
  defp normalize_usage(nil), do: nil

  defp normalize_usage(usage) do
    %{
      "prompt_tokens" => usage["input_tokens"],
      "completion_tokens" => usage["output_tokens"],
      "total_tokens" => (usage["input_tokens"] || 0) + (usage["output_tokens"] || 0)
    }
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp classify_http_error(status, body), do: HTTPHelpers.classify_http_error(status, body)
  defp classify_request_error(exception), do: HTTPHelpers.classify_request_error(exception)
  defp blank?(value), do: HTTPHelpers.blank?(value)
end
