defmodule Skate.Radio.Db.RttTest do
  use Skate.DataCase

  alias Skate.Radio.Db.{Rtt, VehicleSnapshot}
  alias Skate.Repo
  alias Skate.Settings.Db.User

  test "an RTT can reference a vehicle snapshot" do
    snapshot = Repo.insert!(%VehicleSnapshot{route_id: "1", garage: "Albany"})

    rtt =
      Repo.insert!(%Rtt{
        call_type: "RTT",
        vehicle_id: "y501",
        received_at: ~U[2026-09-22 19:51:24.879028Z],
        answered_at: ~U[2026-09-22 19:52:24.123456Z],
        marked_done_at: ~U[2026-09-22 19:53:24.654321Z],
        last_sequence_number: Decimal.new(1),
        vehicle_snapshot_id: snapshot.id
      })

    assert Repo.preload(rtt, :vehicle_snapshot).vehicle_snapshot == snapshot
    stored = Repo.get!(Rtt, rtt.id)
    assert stored.received_at == ~U[2026-09-22 19:51:24.879028Z]
    assert stored.answered_at == ~U[2026-09-22 19:52:24.123456Z]
    assert stored.marked_done_at == ~U[2026-09-22 19:53:24.654321Z]
  end

  test "an RTT retains its vehicle ID without a snapshot" do
    rtt =
      Repo.insert!(%Rtt{
        call_type: "RTT",
        vehicle_id: "y501",
        received_at: ~U[2026-09-22 19:51:24.879028Z],
        last_sequence_number: Decimal.new(1)
      })

    assert Repo.preload(rtt, :vehicle_snapshot).vehicle_snapshot == nil
    assert rtt.vehicle_id == "y501"
  end

  test "an RTT cannot reference a nonexistent snapshot" do
    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert!(%Rtt{
        call_type: "RTT",
        vehicle_id: "y501",
        received_at: ~U[2026-09-22 19:51:24.879028Z],
        last_sequence_number: Decimal.new(1),
        vehicle_snapshot_id: -1
      })
    end
  end

  test "deleting a responding user clears the association without deleting the RTT" do
    user = Repo.insert!(%User{username: "rtt-responder"})

    rtt =
      Repo.insert!(%Rtt{
        call_type: "RTT",
        vehicle_id: "y501",
        received_at: ~U[2026-09-22 19:51:24.879028Z],
        last_sequence_number: Decimal.new(1),
        responded_by_id: user.id
      })

    assert Repo.preload(rtt, :responded_by).responded_by.id == user.id
    Repo.delete!(user)
    assert Repo.get!(Rtt, rtt.id).responded_by_id == nil
  end

  test "an RTT cannot reference a nonexistent responding user" do
    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert!(%Rtt{
        call_type: "RTT",
        vehicle_id: "y501",
        received_at: ~U[2026-09-22 19:51:24.879028Z],
        last_sequence_number: Decimal.new(1),
        responded_by_id: -1
      })
    end
  end
end
