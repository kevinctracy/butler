defmodule Butler.Providers.HTTPTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Butler.StubServer

  @replies %{
    openai: %{"output_text" => "ok"},
    anthropic: %{"content" => [%{"type" => "text", "text" => "ok"}]},
    groq: %{"choices" => [%{"message" => %{"content" => "ok"}}]}
  }

  defp chat(provider, reply, options \\ [], opts \\ []) do
    url = start_supervised!({StubServer, [reply]}) |> StubServer.url()
    options = Keyword.merge([api_key: "secret", model: "model", api_base: url], options)

    Butler.chat(
      [%{role: :user, content: "Hello"}],
      [provider: provider, provider_options: [{provider, options}]] ++ opts
    )
  end

  for {provider, path, auth} <- [
        {:openai, "/responses", {"authorization", "Bearer secret"}},
        {:anthropic, "/messages", {"x-api-key", "secret"}},
        {:groq, "/chat/completions", {"authorization", "Bearer secret"}}
      ] do
    test "#{provider} sends the model, credentials and custom headers" do
      assert {:ok, %{content: "ok"}} =
               chat(unquote(provider), @replies[unquote(provider)],
                 headers: [{"x-trace", "abc"}],
                 request_options: [params: [team: "a"]]
               )

      assert_received {:request, request}
      assert request.path == unquote(path) <> "?team=a"
      assert request.body["model"] == "model"
      assert unquote(auth) in request.headers
      assert {"x-trace", "abc"} in request.headers
    end

    test "#{provider} classifies failures so that only useful ones fall back" do
      error = fn status -> {status, %{"error" => %{"message" => "nope"}}} end
      no_retry = [request_options: [retry: false]]

      assert {:error, {:http_error, 404, "nope"}} = chat(unquote(provider), error.(404), no_retry)
      assert {:error, {:http_error, 429, "nope"}} = chat(unquote(provider), error.(429), no_retry)

      assert {:error, {:server_error, 503, "nope"}} =
               chat(unquote(provider), error.(503), no_retry)

      # A bad key or a malformed request fails the same way everywhere.
      assert {:error, "nope"} = chat(unquote(provider), error.(401), no_retry)
    end

    test "#{provider} explains an empty reply" do
      assert {:ok, %{content: "The provider returned an empty response."}} =
               chat(unquote(provider), %{})
    end
  end

  test "a custom header replaces the provider's own" do
    assert {:ok, _response} =
             chat(:anthropic, @replies.anthropic, headers: %{"Anthropic-Version" => "2030-01-01"})

    assert_received {:request, %{headers: headers}}

    assert for({"anthropic-version", version} <- headers, do: version) == ["2030-01-01"]
  end

  test "headers from a provider definition and from options are combined" do
    assert {:ok, _response} =
             chat(:groq, @replies.groq, [headers: [{"x-b", "2"}]],
               providers: [groq: [headers: [{"x-a", "1"}, {"x-b", "1"}]]]
             )

    assert_received {:request, %{headers: headers}}
    assert {"x-a", "1"} in headers
    assert for({"x-b", value} <- headers, do: value) == ["2"]
  end

  test "an error body of an unexpected shape is logged and described" do
    log =
      capture_log(fn ->
        assert {:error, "The provider returned an unexpected response."} =
                 chat(:groq, {400, %{"detail" => "strange"}})
      end)

    assert log =~ "strange"
  end
end
