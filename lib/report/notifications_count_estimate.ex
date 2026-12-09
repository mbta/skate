defmodule Report.NotificationsCountEstimate do
  @moduledoc """
  Returns the Postgres estimated count of entries in the notifications table,
  for evaluating options to delete old entries
  """
  import Ecto.Query

  @behaviour Report

  @impl Report
  def run() do
    [count] =
      Skate.Repo.all(
        from(p in "pg_class", where: p.relname == "notifications", select: p.reltuples),
        telemetry_options: [function: :report_notifications_count_estimate]
      )

    {:ok, [%{count: count}]}
  end

  @impl Report
  def short_name(), do: "notifications_count_estimate"

  @impl Report
  def description(), do: "Estimated count of notifications"
end
