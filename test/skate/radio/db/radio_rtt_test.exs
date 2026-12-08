defmodule Skate.Radio.Db.RadioRTTTest do
  use Skate.DataCase, async: true

  alias Skate.Radio.Db.RadioRTT

  setup do
    %{
      attrs: %{
        call_type: "RTT",
        vehicle_id: "y0501",
        received_at: ~N[2026-12-04 22:00:00.123456],
        last_sequence_number: Decimal.new(340_282_366_920_938_463_463_374_607_431_768_211_455)
      }
    }
  end

  test "round trips a complete snapshot without losing precision", %{attrs: attrs} do
    snapshot =
      Map.merge(attrs, %{
        call_type: "PRTT",
        talk_group: "Cabot",
        route_id: "39",
        route_name: "39",
        garage: "Cabot",
        direction: "Outbound",
        variant: "Standard Route",
        current_location: "Washington St @ Mass Ave",
        operator_badge: "05001",
        operator_name: "Operator Smith",
        run_number: "R-100",
        adherence: "7 min late",
        responded_by: "Dispatcher Smith",
        answered_at: ~N[2026-12-04 22:01:00.654321],
        marked_done_at: ~N[2026-12-04 22:02:00.987654],
        status: "done",
        sqs_message_group_id: "radio"
      })

    call = Repo.insert!(struct!(RadioRTT, snapshot))
    reloaded = Repo.get!(RadioRTT, call.id)

    assert Map.take(Map.from_struct(reloaded), Map.keys(snapshot)) == snapshot
  end

  test "generates IDs without requiring unique vehicle/time pairs", %{attrs: attrs} do
    first = Repo.insert!(struct!(RadioRTT, attrs))
    second = Repo.insert!(struct!(RadioRTT, attrs))

    assert is_integer(first.id)
    assert second.id > first.id

    assert %RadioRTT{
             status: "unassigned",
             route_id: nil,
             route_name: nil,
             responded_by: nil,
             answered_at: nil,
             marked_done_at: nil
           } = Repo.get!(RadioRTT, first.id)
  end

  test "rejects an unsupported call type at the database boundary", %{attrs: attrs} do
    changeset =
      %RadioRTT{}
      |> change(Map.put(attrs, :call_type, "unknown"))
      |> check_constraint(:call_type, name: :radio_rtts_call_type_check)

    assert {:error, changeset} = Repo.insert(changeset)
    assert %{call_type: ["is invalid"]} = errors_on(changeset)
  end

  test "rejects an unsupported status at the database boundary", %{attrs: attrs} do
    changeset =
      %RadioRTT{}
      |> change(Map.put(attrs, :status, "unknown"))
      |> check_constraint(:status, name: :radio_rtts_status_check)

    assert {:error, changeset} = Repo.insert(changeset)
    assert %{status: ["is invalid"]} = errors_on(changeset)
  end
end
