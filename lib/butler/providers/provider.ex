defmodule Butler.Providers.Provider do
  @moduledoc """
  Behaviour for model provider adapters.
  """

  @type message :: %{required(:role) => atom() | String.t(), required(:content) => String.t()}
  @type context :: map()
  @type capabilities :: %{
          tools: boolean(),
          streaming: boolean(),
          reasoning: boolean()
        }
  @type status :: %{code: atom(), message: String.t(), ready?: boolean()}

  @callback display_name() :: String.t()
  @callback capabilities() :: capabilities()
  @callback chat([message()], context()) :: {:ok, map()} | {:error, term()}
  @callback status(map(), map()) :: status()

  @optional_callbacks status: 2
end
