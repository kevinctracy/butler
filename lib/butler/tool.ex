defmodule Butler.Tool do
  @moduledoc """
  Optional behaviour for host-defined Butler tools.

  Tools may be passed to Butler as plain maps or as modules implementing
  this behaviour.
  """

  @type definition :: %{
          required(:name) => atom() | String.t(),
          required(:description) => String.t(),
          optional(:scope) => atom() | String.t(),
          optional(:input_schema) => map()
        }

  @callback definition() :: definition()
  @callback execute(map(), map()) :: {:ok, term()} | {:error, term()}

  @optional_callbacks execute: 2
end
