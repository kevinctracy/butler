defmodule Butler.ToolsTest do
  use ExUnit.Case, async: true

  alias Butler.Tools

  defmodule ListLiveTournamentsTool do
    @behaviour Butler.Tool

    @impl true
    def definition do
      %{
        name: :list_live_tournaments,
        description: "List tournaments that are currently in progress",
        scope: :read
      }
    end
  end

  test "normalizes map tools" do
    tool =
      Tools.normalize(%{
        id: :find_tournament,
        description: "Find a tournament by follow code",
        scope: :read
      })

    assert tool.name == "find_tournament"
    assert tool.scope == :read
  end

  test "normalizes tool modules" do
    tool = Tools.normalize(ListLiveTournamentsTool)

    assert tool.name == "list_live_tournaments"
    assert tool.scope == :read
    assert tool.module == ListLiveTournamentsTool
  end
end
