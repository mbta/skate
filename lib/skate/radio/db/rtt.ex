defmodule Skate.Radio.Db.Rtt do
  @moduledoc """
  Ecto schema for the `rtts` database table.
  """

  use Skate.Schema

  typed_schema "rtts" do
    field :call_type, :string
    field :talk_group, :string
    field :received_at, :utc_datetime_usec
    field :vehicle_id, :string
    field :answered_at, :utc_datetime_usec
    field :marked_done_at, :utc_datetime_usec
    field :status, :string, default: "unassigned"
    field :sqs_message_group_id, :string
    field :last_sequence_number, :decimal

    belongs_to :responded_by, Skate.Settings.Db.User
    belongs_to :vehicle_snapshot, Skate.Radio.Db.VehicleSnapshot

    timestamps()
  end
end
