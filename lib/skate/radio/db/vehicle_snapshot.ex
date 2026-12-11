defmodule Skate.Radio.Db.VehicleSnapshot do
  @moduledoc """
  Ecto model for the `vehicle_snapshots` database table.
  """

  use Skate.Schema

  typed_schema "vehicle_snapshots" do
    field :route_id, :string
    field :route_name, :string
    field :garage, :string
    field :direction, :string
    field :variant, :string
    field :current_location, :string
    field :operator_badge, :string
    field :operator_name, :string
    field :run_number, :string
    field :adherence, :string

    timestamps()
  end
end
