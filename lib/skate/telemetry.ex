defmodule Skate.Telemetry do
  @moduledoc """
  Telemetry listeners for Skate business logic.
  """
  require Logger

  def setup_telemetry do
    Skate.Detours.S3Exporter.Telemetry.attach_handler()
    Skate.Detours.Autoclosing.Telemetry.attach_handler()

    :telemetry.attach(
      "skate",
      [:skate, :repo, :query],
      &Skate.Telemetry.repo_query_telemetry/4,
      %{}
    )
  end

  @spec repo_query_telemetry(
          :telemetry.event_name(),
          :telemetry.event_measurements(),
          :telemetry.event_metadata(),
          :telemetry.handler_config()
        ) :: :ok
  def repo_query_telemetry(
        event_name,
        event_measurements,
        event_metadata,
        handler_config
      )

  def repo_query_telemetry(
        [:skate, :repo, :query],
        %{decode_time: decode_time, query_time: query_time, total_time: total_time},
        %{
          options: [function: function],
          result: {:ok, %{connection_id: connection_id, num_rows: num_rows}},
          source: "detours" = source
        },
        _
      ) do
    Logger.info(fn ->
      "Database query " <>
        "source=#{source} " <>
        "function=#{function} " <>
        "connection_id=#{connection_id} " <>
        "num_rows=#{num_rows} " <>
        "decode_time_ms=#{System.convert_time_unit(decode_time, :native, :microsecond) / 1_000} " <>
        "query_time_ms=#{System.convert_time_unit(query_time, :native, :microsecond) / 1_000} " <>
        "total_time_ms=#{System.convert_time_unit(total_time, :native, :microsecond) / 1_000}"
    end)
  end

  def repo_query_telemetry(_, _, _, _), do: :ok
end
