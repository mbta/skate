defmodule Skate.Radio.Db.RadioRTT do
  @moduledoc """
  Ecto model for the `radio_rtts` database table.
  """

  use Skate.Schema

  typed_schema "radio_rtts" do
    field :call_type, :string
    field :talk_group, :string
    field :route_id, :string
    field :route_name, :string
    field :vehicle_id, :string
    field :garage, :string
    field :received_at, :naive_datetime_usec
    field :direction, :string
    field :variant, :string
    field :current_location, :string
    field :operator_badge, :string
    field :operator_name, :string
    field :run_number, :string
    field :adherence, :string
    field :responded_by, :string
    field :answered_at, :naive_datetime_usec
    field :marked_done_at, :naive_datetime_usec
    field :status, :string, default: "unassigned"
    field :sqs_message_group_id, :string
    field :last_sequence_number, :decimal

    timestamps()
  end
end
