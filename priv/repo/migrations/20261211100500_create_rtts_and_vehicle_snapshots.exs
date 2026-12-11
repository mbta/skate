defmodule Skate.Repo.Migrations.CreateRttsAndVehicleSnapshots do
  use Ecto.Migration

  def change do
    # The new RTT table is empty until this transaction commits; the user reference
    # still briefly locks the existing users table.
    # excellent_migrations:safety-assured-for-this-file column_reference_added check_constraint_added index_not_concurrently
    create table(:vehicle_snapshots) do
      add :route_id, :text
      add :route_name, :text
      add :garage, :text
      add :direction, :text
      add :variant, :text
      add :current_location, :text
      add :operator_badge, :text
      add :operator_name, :text
      add :run_number, :text
      add :adherence, :text
      timestamps()
    end

    create table(:rtts) do
      add :call_type, :text, null: false
      add :talk_group, :text
      add :vehicle_id, :text, null: false
      add :vehicle_snapshot_id, references(:vehicle_snapshots)
      add :received_at, :utc_datetime_usec, null: false
      add :responded_by_id, references(:users, on_delete: :nilify_all)
      add :answered_at, :utc_datetime_usec
      add :marked_done_at, :utc_datetime_usec
      add :status, :text, null: false, default: "unassigned"
      add :sqs_message_group_id, :text
      add :last_sequence_number, :decimal, precision: 39, scale: 0, null: false
      timestamps()
    end

    create constraint(:rtts, :rtts_call_type_check,
             check: "call_type IN ('Emergency', 'PRTT', 'RTT')"
           )

    create constraint(:rtts, :rtts_status_check,
             check: "status IN ('unassigned', 'active', 'done')"
           )

    create index(:rtts, [:vehicle_id, :received_at])
  end
end
