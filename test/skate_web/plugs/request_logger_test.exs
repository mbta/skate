defmodule SkateWeb.Plugs.RequestLoggerTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Test.Support.Helpers, only: [set_log_level: 1]

  alias SkateWeb.Plugs.{LogsterProbePathFilter, RequestLogger, SupportedRequest}

  setup do
    set_log_level(:info)
  end

  setup_all do
    if is_nil(Process.whereis(SkateWeb.Endpoint)) do
      start_supervised!(SkateWeb.Endpoint)
    end

    :ok
  end

  defp request(method, path, status, opts \\ []) do
    conn =
      method
      |> Plug.Test.conn(path)
      |> RequestLogger.call(RequestLogger.init([]))
      |> LogsterProbePathFilter.call([])

    conn =
      if body_params = opts[:body_params] do
        %{conn | body_params: body_params}
      else
        conn
      end

    conn
    |> Plug.MethodOverride.call([])
    |> Plug.Head.call([])
    |> SupportedRequest.call([])
    |> Plug.Conn.send_resp(status, "")
  end

  test "logs matching routes independently of response status" do
    for status <- [404, 500] do
      log =
        capture_log([level: :info], fn ->
          request(:get, "/api/%72outes/123", status)
        end)

      assert log =~ "supported_request=1"
      assert log =~ "request_support_reason=router_match"
      assert log =~ "route_pattern=/api/routes/:route_id"
      assert log =~ "status=#{status}"
      assert Regex.match?(~r/\bduration=\d+\.\d+/, log)
    end
  end

  test "distinguishes nonexistent routes and wrong methods" do
    for {method, path} <- [get: "/scanner-probe", post: "/api/routes"] do
      log =
        capture_log([level: :info], fn ->
          request(method, path, 404)
        end)

      assert log =~ "supported_request=0"
      assert log =~ "request_support_reason=no_router_match"
      assert log =~ "route_pattern=null"
    end
  end

  test "classifies HEAD and overridden POST using the effective method" do
    head_log = capture_log([level: :info], fn -> request(:head, "/api/routes", 200) end)

    override_log =
      capture_log([level: :info], fn ->
        request(:post, "/api/user_settings", 200, body_params: %{"_method" => "PUT"})
      end)

    assert head_log =~ "supported_request=1"
    assert head_log =~ "route_pattern=/api/routes"
    assert override_log =~ "method=PUT"
    assert override_log =~ "supported_request=1"
    assert override_log =~ "route_pattern=/api/user_settings"
  end

  test "logs unclassified requests as unknown and restores existing logger metadata" do
    Logger.metadata(skate_request_classification: :previous)
    on_exit(fn -> Logger.metadata(skate_request_classification: nil) end)

    log =
      capture_log([level: :info], fn ->
        :get
        |> Plug.Test.conn("/api/routes")
        |> RequestLogger.call(RequestLogger.init([]))
        |> Plug.Conn.send_resp(400, "")
      end)

    assert log =~ "supported_request=null"
    assert log =~ "request_support_reason=classification_not_run"
    assert log =~ "status=400"
    assert Logger.metadata()[:skate_request_classification] == :previous
  end

  test "preserves scanner log level and existing filtered parameters" do
    log =
      capture_log([level: :info], fn ->
        conn =
          :get
          |> Plug.Test.conn("/vendor/phpunit/phpunit/src/Util/PHP/test")
          |> RequestLogger.call(RequestLogger.init([]))
          |> LogsterProbePathFilter.call([])
          |> SupportedRequest.call([])

        conn
        |> Map.put(:params, %{"password" => "secret"})
        |> Plug.Conn.send_resp(404, "")
      end)

    assert log =~ "[info]"
    assert log =~ "supported_request=0"
    assert log =~ "status=404"
    assert log =~ "[FILTERED]"
    refute log =~ "secret"
  end

  test "endpoint logs a supported redirect and an unmatched 404" do
    log =
      capture_log([level: :info], fn ->
        conn = SkateWeb.Endpoint.call(Plug.Test.conn(:get, "/user-guide"), [])
        assert conn.status in 300..399

        conn = SkateWeb.Endpoint.call(Plug.Test.conn(:get, "/no-such-route"), [])
        assert conn.status == 404
      end)

    assert log =~ "route_pattern=/user-guide"
    assert log =~ "supported_request=1"
    assert log =~ "supported_request=0"
    assert log =~ "status=404"
  end

  test "parser failures can bypass the request log" do
    log =
      capture_log([level: :info], fn ->
        conn =
          :post
          |> Plug.Test.conn("/api/user_settings", "{")
          |> Plug.Conn.put_req_header("content-type", "application/json")

        assert_raise Plug.Parsers.ParseError, fn -> SkateWeb.Endpoint.call(conn, []) end
      end)

    refute log =~ "supported_request="
  end
end
