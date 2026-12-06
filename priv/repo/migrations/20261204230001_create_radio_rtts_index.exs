defmodule Skate.Repo.Migrations.CreateRadioRttsIndex do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(:radio_rtts, [:vehicle_id, :received_at], concurrently: true)
  end
end
