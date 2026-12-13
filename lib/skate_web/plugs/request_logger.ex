defmodule SkateWeb.Plugs.RequestLogger do
  @moduledoc """
  Adds router classification to the existing Logster request event.
  """

  @behaviour Plug

  import Plug.Conn, only: [put_private: 3, register_before_send: 2]
  require Logger

  @impl Plug
  def init(opts),
    do: Logster.Plugs.Logger.init(Keyword.put(opts, :formatter, __MODULE__.Formatter))

  @impl Plug
  def call(conn, opts) do
    conn
    |> register_before_send(&restore_metadata/1)
    |> Logster.Plugs.Logger.call(opts)
    |> register_before_send(&set_metadata/1)
  end

  # Callbacks run in reverse registration order, surrounding Logster's callback.
  defp set_metadata(conn) do
    previous = Logger.metadata()[:skate_request_classification]
    classification = conn.private[:supported_request_classification]
    Logger.metadata(skate_request_classification: classification)
    put_private(conn, :previous_request_classification_metadata, previous)
  end

  defp restore_metadata(conn) do
    Logger.metadata(
      skate_request_classification: conn.private[:previous_request_classification_metadata]
    )

    conn
  end

  defmodule Formatter do
    @moduledoc false

    @version Application.compile_env(:skate, :version)

    def format(fields) do
      classification = Logger.metadata()[:skate_request_classification]

      {supported, pattern, reason} =
        case classification do
          %{supported_request: supported, route_pattern: pattern, reason: reason} ->
            {supported, pattern || "null", reason}

          nil ->
            {"null", "null", "classification_not_run"}
        end

      fields
      |> Keyword.put(:supported_request, supported)
      |> Keyword.put(:request_support_reason, reason)
      |> Keyword.put(:route_pattern, pattern)
      |> Keyword.put(:deployment_id, @version)
      |> Logster.StringFormatter.format()
    end
  end
end
