defmodule SkateWeb.RadioChannelTest do
  use SkateWeb.ChannelCase

  import Test.Support.Helpers

  alias Skate.Radio.SQS.Commands
  alias Skate.Radio.Store
  alias SkateWeb.{RadioChannel, UserSocket}

  @queue_url "https://sqs.us-east-2.amazonaws.com/123456789012/FakeCommandsQueue"
  @send_message_response """
  <SendMessageResponse xmlns="http://amazonaws.com">
    <SendMessageResult>
      <MessageId>12345678-1234-1234-1234-123456789012</MessageId>
    </SendMessageResult>
    <ResponseMetadata>
      <RequestId>00000000-0000-0000-0000-000000000000</RequestId>
    </ResponseMetadata>
  </SendMessageResponse>
  """

  setup do
    reassign_env(:skate, :valid_token_fn, fn _socket -> true end)

    cleanup_store()

    on_exit(fn -> cleanup_store() end)

    %{socket: socket(UserSocket, "", %{})}
  end

  # Update to reset db state between tests when migrating to persistent store
  defp cleanup_store do
    Enum.each(Store.types(), fn type ->
      Enum.each(Store.all(type), fn {id, _entity} ->
        Store.delete(type, id)
      end)
    end)
  end

  test "joins collection and individual topics and pushes updates", %{socket: socket} do
    for type <- Store.types() do
      assert {:ok, %{data: %{}}, _} = subscribe_and_join(socket, "radio:#{type}")
      assert {:ok, %{data: nil}, _} = subscribe_and_join(socket, "radio:#{type}:1")

      entity = %{"status" => "active"}
      # Replace with db insert
      Store.set(type, "1", entity)

      assert {:ok, %{data: %{"1" => ^entity}}, _} =
               subscribe_and_join(socket, "radio:#{type}")

      assert {:ok, %{data: ^entity}, _} =
               subscribe_and_join(socket, "radio:#{type}:1")

      {:ok, _, _} = subscribe_and_join(socket, "radio:#{type}")
      {:ok, _, _} = subscribe_and_join(socket, "radio:#{type}:1")

      replacement = %{"status" => "updated"}
      # Replace with db update
      Store.set(type, "1", replacement)

      assert_push("radio_updated", %{data: %{"1" => ^replacement}})
      assert_push("radio_updated", %{data: ^replacement})
    end
  end

  test "pushes nil when an individual radio entity is deleted", %{socket: socket} do
    Store.set("rtts", "1", %{"status" => "active"})
    {:ok, _, _} = subscribe_and_join(socket, "radio:rtts:1")

    # Replace with db row deactivation
    Store.delete("rtts", "1")

    assert_push("radio_updated", %{data: nil})
  end

  test "rejects unsupported and malformed topics", %{socket: socket} do
    for topic <- ["radio", "radio:unknown", "radio:rtts:", "radio:rtts:1:extra"] do
      assert {:error, %{message: "no such topic \"#{topic}\""}} ==
               subscribe_and_join(socket, RadioChannel, topic)
    end
  end

  test "rejects unauthenticated subscriptions", %{socket: socket} do
    reassign_env(:skate, :valid_token_fn, fn _socket -> false end)

    topics =
      ["radio:commands"] ++
        for type <- Store.types(), topic <- ["radio:#{type}", "radio:#{type}:1"], do: topic

    for topic <- topics do
      assert {:error, %{reason: :not_authenticated}} = subscribe_and_join(socket, topic)
    end
  end

  test "stops delivering updates when authentication expires", %{socket: socket} do
    {:ok, _, socket} = subscribe_and_join(socket, "radio:rtts")
    monitor = Process.monitor(socket.channel_pid)
    reassign_env(:skate, :valid_token_fn, fn _socket -> false end)

    # Replace with db insert
    Store.set("rtts", "1", %{"status" => "active"})
    assert_push("auth_expired", %{})
    assert_receive {:DOWN, ^monitor, :process, _, :normal}
    refute_push("radio_updated", _)
  end

  describe "radio commands" do
    setup do
      reassign_env(:skate, Skate.Radio.SQS.Config, commands_queue_url: @queue_url)
      pid = start_supervised!(Commands)
      Mox.allow(ExAws.Request.HttpMock, self(), pid)
      :ok
    end

    test "sends command payloads unchanged to SQS", %{socket: socket} do
      test_pid = self()

      Mox.stub(ExAws.Request.HttpMock, :request, fn _, _, body, _, _ ->
        send(test_pid, {:sqs_request, body})
        {:ok, %{status_code: 200, body: @send_message_response}}
      end)

      {:ok, _, socket} = subscribe_and_join(socket, "radio:commands")
      payload = %{"id" => "123", "nested" => %{"value" => [1, nil]}}

      for event <- ["claim_rtt", "clear_rtt"] do
        ref = Phoenix.ChannelTest.push(socket, event, payload)
        assert_reply(ref, :ok)
        assert_receive {:sqs_request, body}

        assert %{"name" => ^event, "data" => ^payload} =
                 body |> URI.decode_query() |> Map.fetch!("MessageBody") |> Jason.decode!()
      end
    end

    test "reports SQS errors", %{socket: socket} do
      Mox.stub(ExAws.Request.HttpMock, :request, fn _, _, _, _, _ ->
        {:ok,
         %{
           status_code: 400,
           body: "<ErrorResponse><Error><Code>InvalidRequest</Code></Error></ErrorResponse>"
         }}
      end)

      {:ok, _, socket} = subscribe_and_join(socket, "radio:commands")
      ref = Phoenix.ChannelTest.push(socket, "claim_rtt", %{})
      assert_reply(ref, :error, %{reason: :command_send_failed})
    end

    test "reports when the command sender is unavailable", %{socket: socket} do
      stop_supervised!(Commands)
      {:ok, _, socket} = subscribe_and_join(socket, "radio:commands")

      ref = Phoenix.ChannelTest.push(socket, "clear_rtt", %{})
      assert_reply(ref, :error, %{reason: :command_send_failed})
    end

    test "rejects unknown command events", %{socket: socket} do
      {:ok, _, socket} = subscribe_and_join(socket, "radio:commands")
      ref = Phoenix.ChannelTest.push(socket, "unknown", %{})
      assert_reply(ref, :error, %{reason: :unknown_command})
    end

    test "does not send commands after authentication expires", %{socket: socket} do
      {:ok, _, socket} = subscribe_and_join(socket, "radio:commands")
      monitor = Process.monitor(socket.channel_pid)
      reassign_env(:skate, :valid_token_fn, fn _socket -> false end)

      Phoenix.ChannelTest.push(socket, "claim_rtt", %{})
      assert_push("auth_expired", %{})
      assert_receive {:DOWN, ^monitor, :process, _, :normal}
    end
  end
end
