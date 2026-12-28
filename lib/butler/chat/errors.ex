defmodule Butler.Chat.Errors do
  @moduledoc false

  @doc "Whether another provider might succeed where this one failed."
  def retryable?(reason) when reason in [:timeout, :econnrefused, :rate_limited, :server_error],
    do: true

  def retryable?({kind, _detail}) when kind in [:request_failed, :timeout, :rate_limited],
    do: true

  def retryable?({:server_error, _status, _message}), do: true

  # 404 is what a provider returns for a model it has retired.
  def retryable?({:http_error, status, _message}) when status in [404, 408, 409, 425, 429],
    do: true

  def retryable?({:http_error, status, _message}) when is_integer(status), do: status >= 500
  def retryable?(_reason), do: false

  def format(:missing_api_key), do: "The selected provider is missing its API key."
  def format(:missing_model), do: "The selected provider is missing its model."
  def format(:missing_api_base), do: "The selected provider is missing its API base."
  def format(:no_provider_selected), do: "No AI provider is configured for Butler."
  def format(:no_provider_available), do: "No reachable AI provider is currently available."
  def format(:invalid_tool_plan), do: "The model returned an invalid tool plan."
  def format(:invalid_extraction), do: "The model returned an invalid intent extraction."
  def format(:not_implemented), do: "The selected provider adapter is not implemented yet."

  def format(:incomplete_tool_call),
    do: "The model reached its output limit before its tool call was complete."

  def format({kind, status, message})
      when kind in [:http_error, :server_error] and is_binary(message),
      do: "HTTP #{status}: #{message}"

  def format({:timeout, message}) when is_binary(message), do: message
  def format({:request_failed, message}) when is_binary(message), do: message
  def format(reason) when is_binary(reason), do: reason
  def format(reason), do: "Reason: #{inspect(reason)}."
end
