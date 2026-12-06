defmodule Skate.Repo.Migrations.CreateRadioRtts do
  use Ecto.Migration

  def change do
    # This table and its constraints are created together before it is accessible.
    # excellent_migrations:safety-assured-for-this-file check_constraint_added
    create table(:radio_rtts) do
      add :call_type, :text, null: false
      add :talk_group, :text
      add :route_id, :text
      add :route_name, :text
      add :vehicle_id, :text, null: false
      add :garage, :text
      add :received_at, :naive_datetime_usec, null: false
      add :direction, :text
      add :variant, :text
      add :current_location, :text
      add :operator_badge, :text
      add :operator_name, :text
      add :run_number, :text
      add :adherence, :text
      add :responded_by, :text
      add :answered_at, :naive_datetime_usec
      add :marked_done_at, :naive_datetime_usec
      add :status, :text, null: false, default: "unassigned"
      add :sqs_message_group_id, :text
      add :last_sequence_number, :decimal, precision: 39, scale: 0, null: false
      timestamps()
    end

    create constraint(:radio_rtts, :radio_rtts_call_type_check,
             check: "call_type IN ('Emergency', 'PRTT', 'RTT')"
           )

    create constraint(:radio_rtts, :radio_rtts_status_check,
             check: "status IN ('unassigned', 'active', 'done')"
           )
  end
end
