defmodule SkateWeb.Plugs.SupportedRequest do
  @moduledoc """
  Classifies requests against the deployed router before dispatch.
  """

  @behaviour Plug

  import Plug.Conn, only: [put_private: 3]

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    path = Enum.map(conn.path_info, &URI.decode/1)

    classification =
      case Phoenix.Router.route_info(SkateWeb.Router, conn.method, path, conn.host) do
        %{route: pattern} ->
          %{supported_request: 1, route_pattern: pattern, reason: "router_match"}

        :error ->
          %{supported_request: 0, route_pattern: nil, reason: "no_router_match"}
      end

    put_private(conn, :supported_request_classification, classification)
  end
end
