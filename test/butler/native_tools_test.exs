defmodule Butler.NativeToolsTest do
  use ExUnit.Case, async: true

  alias Butler.StubServer

  @get_project %{
    name: :get_project,
    description: "Look up a project",
    scope: :read,
    input_schema: %{
      type: "object",
      properties: %{id: %{type: "integer", description: "The project id"}},
      required: ["id"]
    }
  }
  @archive_project %{name: :archive_project, description: "Archive a project", scope: :write}

  # Runs a whole conversation against scripted HTTP replies and returns the response
  # and the body of every request.
  defp converse(provider, replies, opts \\ []) do
    url = start_supervised!({StubServer, replies}) |> StubServer.url()
    test = self()

    execute_tool = fn name, arguments, _context ->
      send(test, {:executed, name, arguments})
      if arguments["id"] == 404, do: {:error, "No such project"}, else: {:ok, %{name: "Apollo"}}
    end

    defaults = [
      provider: provider,
      instructions: "Host rules",
      tools: [@get_project, @archive_project],
      execute_tool: execute_tool,
      provider_options: [{provider, [api_key: "key", model: "model", api_base: url]}]
    ]

    assert {:ok, response} =
             Butler.chat([%{role: :user, content: "Go"}], Keyword.merge(defaults, opts))

    bodies =
      for _reply <- replies do
        assert_received {:request, %{body: body}}
        body
      end

    {response, bodies}
  end

  # One reply in each provider's own format.
  defp reply(:anthropic, text, calls) do
    blocks =
      for {id, name, input} <- calls do
        %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}
      end

    %{
      "content" => [
        %{"type" => "thinking", "thinking" => "", "signature" => "sig"},
        %{"type" => "text", "text" => text} | blocks
      ],
      "stop_reason" => if(calls == [], do: "end_turn", else: "tool_use"),
      "usage" => %{"input_tokens" => 100, "output_tokens" => 10}
    }
  end

  defp reply(:openai, text, calls) do
    items =
      for {id, name, input} <- calls do
        %{
          "type" => "function_call",
          "id" => "fc_#{id}",
          "call_id" => id,
          "name" => name,
          "arguments" => Jason.encode!(input)
        }
      end

    %{
      "output" => [
        %{"type" => "reasoning", "id" => "rs_1", "encrypted_content" => "secret"},
        %{
          "type" => "message",
          "role" => "assistant",
          "content" => [%{"type" => "output_text", "text" => text}]
        }
        | items
      ],
      "usage" => %{"input_tokens" => 100, "output_tokens" => 10, "total_tokens" => 110}
    }
  end

  defp reply(:groq, text, calls) do
    tool_calls =
      for {id, name, input} <- calls do
        %{
          "id" => id,
          "type" => "function",
          "function" => %{"name" => name, "arguments" => Jason.encode!(input)}
        }
      end

    %{
      "choices" => [
        %{"message" => %{"role" => "assistant", "content" => text, "tool_calls" => tool_calls}}
      ],
      "usage" => %{"prompt_tokens" => 100, "completion_tokens" => 10, "total_tokens" => 110}
    }
  end

  for provider <- [:anthropic, :openai, :groq] do
    test "#{provider}: runs a call and answers from its result" do
      {response, _bodies} =
        converse(unquote(provider), [
          reply(unquote(provider), "Looking.", [{"c1", "get_project", %{"id" => 7}}]),
          reply(unquote(provider), "It is Apollo.", [])
        ])

      assert_received {:executed, "get_project", %{"id" => 7}}
      assert response.content == "It is Apollo."
      assert response.warning == nil

      assert response.steps == [
               %{
                 tool: "get_project",
                 arguments: %{"id" => 7},
                 status: :ok,
                 result: %{"name" => "Apollo"}
               }
             ]
    end

    test "#{provider}: adds up the usage of every model call" do
      {response, _bodies} =
        converse(unquote(provider), [
          reply(unquote(provider), "", [{"c1", "get_project", %{"id" => 7}}]),
          reply(unquote(provider), "", [{"c2", "get_project", %{"id" => 8}}]),
          reply(unquote(provider), "Done", [])
        ])

      assert %{"prompt_tokens" => 300, "completion_tokens" => 30, "total_tokens" => 330} =
               response.usage
    end

    test "#{provider}: lets the model correct a failed read and an invalid call" do
      {response, _bodies} =
        converse(unquote(provider), [
          reply(unquote(provider), "", [{"c1", "get_project", %{"id" => 404}}]),
          reply(unquote(provider), "", [{"c2", "get_project", %{}}]),
          reply(unquote(provider), "", [{"c3", "get_projects", %{}}]),
          reply(unquote(provider), "", [{"c4", "get_project", %{"id" => "7"}}]),
          reply(unquote(provider), "It is Apollo.", [])
        ])

      assert response.content == "It is Apollo."
      assert Enum.map(response.steps, & &1.status) == [:error, :error, :error, :ok]

      assert ["No such project", "Invalid arguments: id is required", "Unknown tool" <> _rest] =
               for(%{error: error} <- response.steps, do: error)

      assert_received {:executed, "get_project", %{"id" => 404}}
      assert_received {:executed, "get_project", %{"id" => 7}}
      refute_received {:executed, _name, _arguments}
    end

    test "#{provider}: holds a write for approval" do
      {response, [body]} =
        converse(
          unquote(provider),
          [reply(unquote(provider), "Archiving it.", [{"c1", "archive_project", %{"id" => 7}}])],
          hold_writes: true
        )

      assert response.content == "Archiving it."

      assert response.pending_tool_calls == [
               %{name: "archive_project", arguments: %{"id" => 7}, scope: :write}
             ]

      refute_received {:executed, _name, _arguments}
      assert Jason.encode!(body) =~ "holds each call until the user approves it"
    end

    test "#{provider}: does not run a call that was cut off" do
      cut_off =
        unquote(provider)
        |> reply("", [{"c1", "archive_project", %{}}])
        |> Map.merge(%{"stop_reason" => "max_tokens", "status" => "incomplete"})
        |> then(fn
          %{"choices" => [choice]} = reply ->
            %{reply | "choices" => [Map.put(choice, "finish_reason", "length")]}

          reply ->
            reply
        end)

      url = start_supervised!({StubServer, [cut_off]}) |> StubServer.url()

      assert {:error, :incomplete_tool_call} =
               Butler.chat([%{role: :user, content: "Go"}],
                 provider: unquote(provider),
                 tools: [@archive_project],
                 execute_tool: fn _name, _arguments, _context -> flunk("ran the tool") end,
                 provider_options: [
                   {unquote(provider), [api_key: "key", model: "model", api_base: url]}
                 ]
               )
    end
  end

  test "anthropic: sends the turn back unchanged, with every result in one message" do
    first =
      reply(:anthropic, "Looking.", [
        {"c1", "get_project", %{"id" => 7}},
        {"c2", "get_project", %{"id" => 404}},
        {"c3", "get_project", %{"id" => 9}}
      ])

    {_response, [first_body, second_body]} =
      converse(:anthropic, [first, reply(:anthropic, "Done", [])])

    assert first_body["tools"] == [
             %{
               "name" => "get_project",
               "description" => "Look up a project",
               "input_schema" => %{
                 "type" => "object",
                 "properties" => %{
                   "id" => %{"type" => "integer", "description" => "The project id"}
                 },
                 "required" => ["id"]
               }
             },
             %{
               "name" => "archive_project",
               "description" => "Archive a project",
               "input_schema" => %{"type" => "object", "properties" => %{}}
             }
           ]

    assert first_body["system"] =~ "Host rules"
    refute first_body["system"] =~ "assistant_message"

    # Everything before a thinking block has to stay the same.
    assert Map.take(second_body, ["system", "tools"]) == Map.take(first_body, ["system", "tools"])

    assert [%{"role" => "user"}, assistant, results] = second_body["messages"]
    assert assistant == %{"role" => "assistant", "content" => first["content"]}

    assert %{
             "role" => "user",
             "content" => [
               %{"type" => "tool_result", "tool_use_id" => "c1", "content" => ok} = first_result,
               %{"tool_use_id" => "c2", "is_error" => true, "content" => failed},
               %{"tool_use_id" => "c3", "is_error" => true, "content" => skipped}
             ]
           } = results

    refute Map.has_key?(first_result, "is_error")
    assert ok =~ "Apollo"
    assert failed =~ "No such project"
    assert skipped =~ "Not run, because an earlier call failed"
  end

  test "openai: sends reasoning and calls back with their results" do
    first = reply(:openai, "Looking.", [{"c1", "get_project", %{"id" => 7}}])

    {_response, [first_body, second_body]} =
      converse(:openai, [first, reply(:openai, "Done", [])])

    assert %{"type" => "function", "name" => "get_project", "parameters" => %{"type" => "object"}} =
             hd(first_body["tools"])

    assert first_body["store"] == false
    assert [%{"role" => "user"} | rest] = second_body["input"]
    {sent_back, [result]} = Enum.split(rest, -1)
    assert sent_back == first["output"]
    assert %{"type" => "function_call_output", "call_id" => "c1", "output" => output} = result
    assert output =~ "Apollo"
  end

  test "openai: rebuilds the calls when reasoning cannot be sent back" do
    first =
      reply(:openai, "Looking.", [{"c1", "get_project", %{"id" => 7}}])
      |> update_in(["output"], fn [reasoning | rest] ->
        [Map.delete(reasoning, "encrypted_content") | rest]
      end)

    {_response, [_first_body, second_body]} =
      converse(:openai, [first, reply(:openai, "Done", [])])

    assert [
             %{"role" => "user"},
             %{"role" => "assistant", "content" => "Looking."},
             %{"type" => "function_call", "call_id" => "c1", "arguments" => ~s({"id":7})},
             %{"type" => "function_call_output", "call_id" => "c1"}
           ] = second_body["input"]
  end

  test "compatible: sends calls and results in the Chat Completions format" do
    {_response, [first_body, second_body]} =
      converse(:groq, [
        reply(:groq, nil, [{"c1", "get_project", %{"id" => 7}}]),
        reply(:groq, "Done", [])
      ])

    assert %{"type" => "function", "function" => %{"name" => "get_project"}} =
             hd(first_body["tools"])

    assert [
             %{"role" => "system"},
             %{"role" => "user"},
             %{
               "role" => "assistant",
               "tool_calls" => [%{"id" => "c1", "function" => %{"arguments" => ~s({"id":7})}}]
             },
             %{"role" => "tool", "tool_call_id" => "c1", "content" => content}
           ] = second_body["messages"]

    assert content =~ "Apollo"
  end

  test "a failed write ends the loop, because it may have partly happened" do
    {response, _bodies} =
      converse(:anthropic, [
        reply(:anthropic, "Archiving.", [
          {"c1", "archive_project", %{"id" => 404}},
          {"c2", "archive_project", %{"id" => 8}}
        ])
      ])

    assert response.warning == "Tool execution failed: No such project"
    assert [%{status: :error, arguments: %{"id" => 404}}] = response.steps
    refute_received {:executed, "archive_project", %{"id" => 8}}
  end

  test "an invalid call stops the rest of its turn from running" do
    {response, [_first_body, second_body]} =
      converse(:anthropic, [
        reply(:anthropic, "", [{"c1", "archive_project", %{}}, {"c2", "get_project", %{}}]),
        reply(:anthropic, "Which project?", [])
      ])

    refute_received {:executed, _name, _arguments}
    assert [%{tool: "get_project", status: :error}] = response.steps

    assert [
             %{"tool_use_id" => "c1", "content" => not_run},
             %{"tool_use_id" => "c2", "content" => invalid}
           ] = List.last(second_body["messages"])["content"]

    assert not_run =~ "Not run"
    assert invalid =~ "id is required"
  end

  test "stops at the step limit" do
    turn = reply(:groq, "", [{"c1", "get_project", %{"id" => 7}}])
    {response, _bodies} = converse(:groq, [turn, turn, turn], max_steps: 2)

    assert length(response.steps) == 2
    assert response.warning =~ "max step limit"
  end

  test "understands a model that answers with the text envelope anyway" do
    envelope =
      Jason.encode!(%{
        assistant_message: "Looking.",
        tool_calls: [%{name: "get_project", arguments: %{id: 7}}]
      })

    done = Jason.encode!(%{assistant_message: "It is Apollo.", tool_calls: [], done: true})

    {response, [_first_body, second_body]} =
      converse(:anthropic, [reply(:anthropic, envelope, []), reply(:anthropic, done, [])])

    assert_received {:executed, "get_project", %{"id" => 7}}
    assert response.content == "It is Apollo."

    # The raw turn has no tool_use block for the result to refer to, so it is rebuilt.
    assert [_user, %{"content" => blocks}, %{"content" => [result]}] = second_body["messages"]
    assert [%{"type" => "text"}, %{"type" => "tool_use", "id" => id}] = blocks
    assert result["tool_use_id"] == id
  end

  test "leaves JSON that the user asked for alone" do
    json = ~s({"message": "hello", "done": true})
    {response, _bodies} = converse(:anthropic, [reply(:anthropic, json, [])])

    assert response.content == json
  end

  test "tool_calling: :text describes the tools in the instructions instead" do
    url =
      start_supervised!({StubServer, [reply(:groq, ~s({"assistant_message": "Hi"}), [])]})
      |> StubServer.url()

    assert {:ok, %{content: "Hi"}} =
             Butler.chat([%{role: :user, content: "Go"}],
               provider: :groq,
               tools: [@get_project],
               provider_options: [
                 groq: [api_key: "key", model: "model", api_base: url, tool_calling: :text]
               ]
             )

    assert_received {:request, %{body: body}}
    refute Map.has_key?(body, "tools")
    assert hd(body["messages"])["content"] =~ "Available host tools:"
  end

  test "moves a conversation to a fallback provider part way through" do
    primary =
      start_supervised!(
        {StubServer,
         [
           reply(:groq, "Looking.", [{"functions.get:0", "get_project", %{"id" => 7}}]),
           {404, %{"error" => %{"message" => "model retired"}}}
         ]}
      )
      |> StubServer.url()

    backup =
      start_supervised!(
        {StubServer,
         [
           reply(:anthropic, "Checking.", [{"c2", "get_project", %{"id" => 8}}]),
           reply(:anthropic, "Done", [])
         ]}
      )
      |> StubServer.url()

    assert {:ok, response} =
             Butler.chat([%{role: :user, content: "Go"}],
               provider: :groq,
               fallback_providers: [:anthropic],
               tools: [@get_project],
               execute_tool: fn _name, _arguments, _context -> {:ok, %{name: "Apollo"}} end,
               provider_options: [
                 groq: [api_key: "key", model: "model", api_base: primary],
                 anthropic: [api_key: "key", model: "model", api_base: backup]
               ]
             )

    assert response.content == "Done"
    assert response.provider == :anthropic
    assert response.warning =~ "HTTP 404: model retired"
    assert length(response.steps) == 2

    assert_received {:request, %{path: "/chat/completions"}}
    assert_received {:request, %{path: "/chat/completions"}}
    assert_received {:request, %{path: "/messages", body: body}}

    assert [
             _user,
             %{"content" => [_text, %{"type" => "tool_use", "id" => "functions_get_0"}]},
             %{"content" => [%{"tool_use_id" => "functions_get_0"}]}
           ] = body["messages"]
  end
end
