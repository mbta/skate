defmodule Skate.Radio.SQS.EventsTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Skate.Factory
  import Test.Support.Helpers, only: [reassign_env: 3]

  alias Broadway.Message
  alias Realtime.Server
  alias Skate.Radio.SQS.Events

  setup do
    start_supervised!({Phoenix.PubSub, name: Server.pubsub_name()})
    start_supervised!({Server, name: Server.default_name()})

    missing = make_ref()
    previous_schedule = :persistent_term.get(Schedule, missing)

    on_exit(fn ->
      if previous_schedule == missing do
        :persistent_term.erase(Schedule)
      else
        :persistent_term.put(Schedule, previous_schedule)
      end
    end)

    :persistent_term.put(
      Schedule,
      {:loaded,
       %Schedule.Data{
         routes: [
           build(:gtfs_route, id: "39", name: "39", direction_names: %{0 => "Outbound"})
         ]
       }}
    )

    %{
      event: %{
        "Initiator" => %{"UnitID" => 501},
        "CurrentGroup" => %{"Alias" => "Test1"},
        "MessagePriority" => 0,
        "InitialTimeStamp" => "2026-09-22T15:51:24.8790282-04:00"
      }
    }
  end

  test "starts with one producer, processor, and batch processor" do
    bypass = Bypass.open()
    Bypass.stub(bypass, "POST", "/events.fifo", fn conn -> Plug.Conn.resp(conn, 200, "{}") end)

    reassign_env(:skate, Skate.Radio.SQS.Config,
      events_queue_url: "http://localhost:#{bypass.port}/events.fifo"
    )

    start_supervised!(Events)

    assert [
             producers: [%{concurrency: 1}],
             processors: [%{concurrency: 1}],
             batchers: [%{concurrency: 1}]
           ] = Broadway.topology(Events)

    [producer] = Broadway.producer_names(Events)

    assert %GenStage{
             state: %{
               module_state: %{
                 sqs_client:
                   {_,
                    %{
                      attribute_names: [:message_group_id, :sequence_number],
                      config: [region: "us-east-1"]
                    }}
               }
             }
           } = :sys.get_state(producer)
  end

  test "maps each RTT in order and enriches it with its realtime data", %{event: event} do
    vehicle =
      build(:vehicle,
        id: "y501",
        route_id: "39",
        direction_id: 0,
        block_id: "B36-173",
        stop_status: nil,
        operator_first_name: "First",
        operator_last_name: "Last"
      )

    other_vehicle = %{vehicle | id: "y502", operator_first_name: "Other"}
    Server.update_vehicles({%{"39" => [vehicle, other_vehicle]}, [], []})

    other_event =
      event
      |> put_in(["Initiator", "UnitID"], 502)
      |> put_in(["CurrentGroup", "Alias"], "Albany")

    message =
      message(
        Jason.encode!(%{
          "BaseID" => %{"ID" => 100},
          "RSMMessages" => [],
          "RTTMessages" => [event, other_event],
          "MessageType" => 2
        })
      )

    assert %Message{
             status: :ok,
             metadata: %{
               message_id: "sqs-id",
               attributes: %{"message_group_id" => "radio", "sequence_number" => 123}
             },
             data: [rtt, other_rtt]
           } =
             Events.handle_message(:default, message, nil)

    assert %{
             "vehicleId" => "y501",
             "callType" => "PRTT",
             "talkGroup" => "Test1",
             "receivedAt" => "2026-09-22T15:51:24.8790282-04:00",
             "status" => "unassigned",
             "routeId" => "39",
             "routeName" => "39",
             "direction" => "Outbound",
             "garage" => "Arborway",
             "operatorName" => "First Last"
           } = rtt

    assert %{
             "vehicleId" => "y502",
             "talkGroup" => "Albany",
             "routeId" => "39",
             "operatorName" => "Other Last"
           } = other_rtt
  end

  test "maps a message when the vehicle is absent", %{event: event} do
    assert capture_log(fn ->
             assert %Message{status: :ok, data: [rtt]} =
                      Events.handle_message(:default, envelope([event]), nil)

             assert rtt["vehicleId"] == "y501"
             refute Map.has_key?(rtt, "routeId")
           end) =~ "vehicle not found"
  end

  test "accepts an empty RTT list" do
    assert %Message{status: :ok, data: []} =
             Events.handle_message(:default, envelope([]), nil)
  end

  test "fails malformed JSON and non-string bodies" do
    assert capture_log(fn ->
             assert %Message{status: {:failed, :invalid_json}} =
                      Events.handle_message(:default, message("{"), nil)

             assert %Message{status: {:failed, :invalid_message_body}} =
                      Events.handle_message(:default, message(%{}), nil)
           end) =~ "Radio event processing failed"
  end

  test "fails invalid event data and mapped field types", %{event: event} do
    assert capture_log(fn ->
             for invalid <- [[], %{}, %{"RTTMessages" => nil}, %{"RTTMessages" => %{}}] do
               assert %Message{status: {:failed, :invalid_rtt_data}} =
                        Events.handle_message(:default, message(Jason.encode!(invalid)), nil)
             end

             assert %Message{status: {:failed, :invalid_rtt_data}} =
                      Events.handle_message(
                        :default,
                        envelope([event, Map.delete(event, "Initiator")]),
                        nil
                      )

             invalid = put_in(event, ["CurrentGroup", "Alias"], 123)

             assert %Message{
                      status: {:failed, {:invalid_rtt_data, {:invalid_field, "talkGroup"}}}
                    } = Events.handle_message(:default, envelope([invalid]), nil)
           end) =~ "Radio event processing failed"
  end

  test "batch logs omit operator PII", %{} do
    old_level = Logger.level()
    on_exit(fn -> Logger.configure(level: old_level) end)
    Logger.configure(level: :info)

    message =
      message([
        %{
          "operatorName" => "Private Operator Name",
          "operatorBadge" => "Private Badge",
          "vehicleId" => "y501"
        }
      ])

    log =
      capture_log([level: :info], fn ->
        assert [^message] = Events.handle_batch(:default, [message], nil, nil)
      end)

    assert log =~ "rtt_count=1"
    assert log =~ "message_group_id=radio"
    assert log =~ "sequence_number=123"
    refute log =~ "Private Operator Name"
    refute log =~ "Private Badge"
    refute log =~ "operatorName"
    refute log =~ "operatorBadge"
  end

  defp envelope(rtts), do: message(Jason.encode!(%{"RTTMessages" => rtts}))

  defp message(data) do
    %Message{
      data: data,
      metadata: %{
        message_id: "sqs-id",
        attributes: %{"message_group_id" => "radio", "sequence_number" => 123}
      },
      acknowledger: Broadway.NoopAcknowledger.init()
    }
  end
end
