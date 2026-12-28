defmodule Butler.HoldWritesTest do
  use ExUnit.Case, async: true

  alias Butler.Chat

  defmodule ScriptedProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Scripted"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: false}

    @impl true
    def chat(messages, context) do
      send(self(), {:model_called, messages, context.instructions})
      [reply | rest] = Process.get(__MODULE__)
      Process.put(__MODULE__, rest)
      {:ok, %{content: Jason.encode!(reply)}}
    end
  end

  @tools [
    %{name: :list_projects, description: "List projects", scope: :read},
    %{name: :archive_project, description: "Archive a project", scope: :write},
    %{name: :rename_project, description: "Rename a project", scope: "Write"},
    %{name: :no_scope, description: "A tool that forgot its scope"}
  ]

  defp chat(replies, opts \\ []) do
    Process.put(ScriptedProvider, replies)
    test = self()

    execute_tool = fn name, arguments, _context ->
      send(test, {:executed, name, arguments})
      {:ok, %{}}
    end

    defaults = [
      provider: :scripted,
      providers: [
        scripted: [adapter: ScriptedProvider, requires_api_key: false, requires_model: false]
      ],
      tools: @tools,
      execute_tool: execute_tool,
      hold_writes: true
    ]

    assert {:ok, response} =
             Chat.chat([%{role: :user, content: "Go"}], Keyword.merge(defaults, opts))

    response
  end

  defp calls(calls, extra \\ %{}) do
    tool_calls = Enum.map(calls, fn {name, arguments} -> %{name: name, arguments: arguments} end)
    Map.merge(%{assistant_message: "On it.", tool_calls: tool_calls}, extra)
  end

  test "returns a write as pending instead of running it" do
    response = chat([calls([{"archive_project", %{"id" => 7}}])])

    assert response.pending_tool_calls == [
             %{name: "archive_project", arguments: %{"id" => 7}, scope: :write}
           ]

    assert response.content == "On it."
    assert response.steps == []
    assert response.warning == nil
    refute_received {:executed, _name, _arguments}
  end

  test "holds any tool that is not explicitly a read" do
    for name <- ["rename_project", "no_scope"] do
      response = chat([calls([{name, %{}}])])

      assert [%{name: ^name}] = response.pending_tool_calls
      refute_received {:executed, _name, _arguments}
    end
  end

  test "runs reads before the first write and holds everything after it" do
    response =
      chat([
        calls([
          {"list_projects", %{}},
          {"archive_project", %{"id" => 7}},
          {"list_projects", %{}},
          {"archive_project", %{"id" => 8}}
        ])
      ])

    assert [%{tool: "list_projects", status: :ok}] = response.steps

    assert Enum.map(response.pending_tool_calls, &{&1.name, &1.arguments}) == [
             {"archive_project", %{"id" => 7}},
             {"list_projects", %{}},
             {"archive_project", %{"id" => 8}}
           ]

    assert_received {:executed, "list_projects", %{}}
    refute_received {:executed, _name, _arguments}
  end

  test "keeps looping through reads and keeps their steps when a later turn writes" do
    response =
      chat([calls([{"list_projects", %{}}]), calls([{"archive_project", %{"id" => 7}}])])

    assert [%{tool: "list_projects"}] = response.steps
    assert [%{name: "archive_project"}] = response.pending_tool_calls
  end

  test "does not depend on the model's own requires_confirmation flag" do
    for flag <- [true, false] do
      response =
        chat([calls([{"archive_project", %{}}], %{requires_confirmation: flag})])

      assert [%{name: "archive_project"}] = response.pending_tool_calls
      refute_received {:executed, _name, _arguments}
    end
  end

  test "never passes a tool outside the catalog to the executor" do
    response =
      chat([
        calls([{"delete_everything", %{}}]),
        %{assistant_message: "I cannot do that.", tool_calls: []}
      ])

    assert [%{status: :error, error: "Unknown tool" <> _rest}] = response.steps
    assert response.content == "I cannot do that."
    assert response.pending_tool_calls == []
    refute_received {:executed, _name, _arguments}
  end

  test "does not hold a write with invalid arguments" do
    tool = %{
      name: "archive_project",
      description: "Archive a project",
      scope: :write,
      input_schema: %{type: "object", properties: %{id: %{type: "integer"}}, required: ["id"]}
    }

    response =
      chat(
        [
          calls([{"archive_project", %{}}]),
          calls([{"archive_project", %{"id" => "7"}}])
        ],
        tools: [tool]
      )

    assert [%{status: :error, error: "Invalid arguments: id is required"}] = response.steps

    # What the user approves is what will run, so it has already been converted.
    assert [%{name: "archive_project", arguments: %{"id" => 7}}] = response.pending_tool_calls
  end

  test "shows a text-only model its own earlier calls and lets it retry" do
    response =
      chat([
        calls([{"list_project", %{"page" => 2}}]),
        calls([{"list_projects", %{"page" => 2}}]),
        %{assistant_message: "Here they are.", tool_calls: []}
      ])

    assert response.content == "Here they are."
    assert Enum.map(response.steps, & &1.status) == [:error, :ok]

    assert_received {:model_called, [_user], _instructions}
    assert_received {:model_called, [_user, call, result], _instructions}

    assert %{"tool_calls" => [%{"name" => "list_project", "arguments" => %{"page" => 2}}]} =
             Jason.decode!(call.content)

    assert %{role: :tool, content: content} = result
    assert content =~ "Available tools: list_projects, archive_project"
  end

  test "tells the model to call writes directly rather than ask first" do
    chat([%{assistant_message: "Hi", tool_calls: []}])

    assert_received {:model_called, _messages, instructions}
    assert instructions =~ "holds every write tool until the user approves it"
    refute instructions =~ "to ask the user first"
  end

  test "runs writes as before when the option is off" do
    response =
      chat(
        [
          calls([{"archive_project", %{"id" => 7}}]),
          %{assistant_message: "Done", tool_calls: []}
        ],
        hold_writes: false
      )

    assert response.content == "Done"
    assert response.pending_tool_calls == []
    assert_received {:executed, "archive_project", %{"id" => 7}}
    assert_received {:model_called, _messages, instructions}
    assert instructions =~ "to ask the user first"
  end

  test "reports the model's request for confirmation" do
    response =
      chat([%{assistant_message: "Archive it?", tool_calls: [], requires_confirmation: true}],
        hold_writes: false
      )

    assert response.requires_confirmation == true
  end
end
