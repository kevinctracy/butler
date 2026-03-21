defmodule Butler.Providers.HTTPHelpers do
  @moduledoc false

  require Logger

  def classify_http_error(status, body) when status in [408, 409, 425, 429] do
    {:http_error, status, extract_error_message(body)}
  end

  def classify_http_error(status, body) when status >= 500 do
    {:server_error, status, extract_error_message(body)}
  end

  def classify_http_error(_status, body), do: extract_error_message(body)

  def classify_request_error(%Req.TransportError{reason: :timeout}),
    do: {:timeout, "request timed out"}

  def classify_request_error(%Req.TransportError{reason: :econnrefused}),
    do: {:request_failed, :econnrefused}

  def classify_request_error(exception), do: {:request_failed, Exception.message(exception)}

  def extract_error_message(%{"error" => %{"message" => message}}) when is_binary(message),
    do: message

  def extract_error_message(body) do
    Logger.warning("Unexpected response body from provider: #{inspect(body)}")
    "The provider returned an unexpected response."
  end

  def blank?(value), do: value in [nil, ""]
end
