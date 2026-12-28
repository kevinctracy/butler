defmodule Butler.Telemetry do
  @moduledoc """
  Events Butler emits through `:telemetry`.

  The first three are spans, so each has `:start`, `:stop` and `:exception` events
  with the usual `duration` and `system_time` measurements.

  | Event | When | Metadata |
  | --- | --- | --- |
  | `[:butler, :chat, _]` | One `Butler.chat/2` or `Butler.extract_intent/2` call | `stage`, `surface`. On stop also `status`, `provider`, `model`, `usage`, `steps` and `pending`, or `error` |
  | `[:butler, :model, _]` | One request to a provider | `stage`, `provider`, `model`, `tool_calling`. On stop also `status` and `usage`, or `error` |
  | `[:butler, :tool, _]` | One tool run by the host's executor | `tool`, `scope`. On stop also `status` |
  | `[:butler, :provider, :fallback]` | Butler gives up on a provider and tries the next | `stage`, `from`, `to`, `reason`. Measures `count` |

  Metadata never includes messages, instructions, tool arguments or tool results.
  `error` and `reason` can contain the provider's own error message, and an
  `:exception` event carries the exception, which can contain anything.
  """

  @doc false
  def span(event, metadata, fun) do
    :telemetry.span([:butler, event], metadata, fn ->
      {result, stop_metadata} = fun.()
      {result, Map.merge(metadata, stop_metadata)}
    end)
  end

  @doc false
  def fallback(metadata) do
    :telemetry.execute([:butler, :provider, :fallback], %{count: 1}, metadata)
  end
end
