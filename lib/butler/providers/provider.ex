defmodule Butler.Providers.Provider do
  @moduledoc """
  Behaviour for model provider adapters.

  `c:chat/2` receives the conversation and a context with `:instructions`,
  `:provider_settings` and `:tool_calling`, and returns a map with `:content` and
  optionally `:usage`.

  ## Tool calling

  With `tool_calling: :text`, which is the default, tools are described in
  `:instructions` and every message has plain text `:content`. An adapter needs to do
  nothing special.

  An adapter that supports a provider's tool API sets `native_tools: true` in
  `c:capabilities/0`. When the provider is also configured with
  `tool_calling: :native`, the adapter:

  - sends the tools in `context.tools`, using `Butler.Tools.function_spec/1`
  - returns `:tool_calls`, a list of `%{id: id, name: name, arguments: arguments}`
  - may return `:replay`, the raw output of the turn. Butler hands it back unchanged on
    the same assistant message for as long as this provider is in use.
  - accepts assistant messages with `:tool_calls`, and `:tool` messages with
    `:tool_call_id` and a `:status` of `:ok` or `:error`. A `:tool` message without a
    `:tool_call_id` came from the host and should be sent as text.
  """

  @type message :: %{
          required(:role) => atom() | String.t(),
          required(:content) => String.t(),
          optional(:name) => String.t(),
          optional(:tool_calls) => [tool_call()],
          optional(:tool_call_id) => String.t(),
          optional(:status) => :ok | :error,
          optional(:replay) => term()
        }
  @type tool_call :: %{id: String.t(), name: String.t(), arguments: map()}
  @type context :: map()
  @type capabilities :: %{
          required(:tools) => boolean(),
          required(:streaming) => boolean(),
          required(:reasoning) => boolean(),
          optional(:native_tools) => boolean()
        }
  @type status :: %{code: atom(), message: String.t(), ready?: boolean()}

  @callback display_name() :: String.t()
  @callback capabilities() :: capabilities()
  @callback chat([message()], context()) :: {:ok, map()} | {:error, term()}
  @callback status(map(), map()) :: status()

  @optional_callbacks status: 2
end
