defmodule Butler.ChatTest do
  use ExUnit.Case, async: true

  alias Butler.Chat

  defmodule CreateTournamentTool do
    @behaviour Butler.Tool

    @impl true
    def definition do
      %{
        name: :create_tournament,
        description: "Create a tournament for an organization the current user manages",
        scope: :write
      }
    end
  end

  defmodule TimeoutProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Timeout Provider"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, _context), do: {:error, {:timeout, "request timed out"}}
  end

  defmodule BackupProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Backup Provider"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, _context) do
      {:ok, %{content: "Backup provider answered", suggested_tools: []}}
    end
  end

  defmodule EchoInstructionsProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Echo Instructions"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, context) do
      {:ok, %{content: context.instructions, suggested_tools: []}}
    end
  end

  test "internal provider suggests relevant host tools for write requests" do
    tools = [
      CreateTournamentTool,
      %{
        name: :list_live_tournaments,
        description: "List tournaments that are currently in progress",
        scope: :read
      }
    ]

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament for our robotics team"}],
               provider: :internal,
               tools: tools
             )

    assert response.provider == :internal
    assert response.content =~ "write-capable workflow"
    assert "create_tournament" in response.suggested_tools
  end

  test "internal provider reports when no matching tools are available" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "List the events happening today"}],
               provider: :internal,
               tools: []
             )

    assert response.provider == :internal
    assert response.content =~ "No matching host tools were provided"
    assert response.suggested_tools == []
  end

  test "falls through retryable provider errors to the next configured provider" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Ping the assistant"}],
               provider: :private_llama,
               fallback_providers: [:backup_cloud],
               providers: [
                 private_llama: [
                   name: "Private Llama",
                   adapter: TimeoutProvider,
                   requires_api_key: false,
                   requires_model: false
                 ],
                 backup_cloud: [
                   name: "Backup Cloud",
                   adapter: BackupProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.provider == :backup_cloud
    assert response.provider_name == "Backup Cloud"
    assert response.content == "Backup provider answered"
    assert response.warning =~ "Private Llama failed at runtime"
    assert response.warning =~ "Trying the next provider"
  end

  test "adds an MCP-style tool guide to provider instructions" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament"}],
               provider: :echo_tools,
               tools: [CreateTournamentTool],
               providers: [
                 echo_tools: [
                   name: "Echo Tools",
                   adapter: EchoInstructionsProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content =~ "Available host tools:"
    assert response.content =~ "create_tournament"
    assert response.content =~ "Create a tournament for an organization the current user manages"
  end
end
