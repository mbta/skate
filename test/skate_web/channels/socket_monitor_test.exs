defmodule SkateWeb.SocketMonitorTest do
  @moduledoc false
  use SkateWeb.ChannelCase

  import ExUnit.CaptureLog
  import Test.Support.Helpers, only: [set_log_level: 1]

  alias Phoenix.Socket
  alias SkateWeb.{Endpoint, SocketMonitor, UserSocket}

  @capture_log_options [
    level: :info,
    colors: [enabled: false]
  ]

  @user_socket_initial_state {
    %{},
    %Socket{transport: :websocket, endpoint: Endpoint, handler: UserSocket}
  }

  setup do
    set_log_level(:info)
  end

  describe "SocketMonitor" do
    test "logs exactly once after UserSocket.init/1 and UserSocket.terminate/2" do
      log =
        capture_log(@capture_log_options, fn ->
          {:ok, user_socket_state} = UserSocket.init(@user_socket_initial_state)
          assert SocketMonitor |> :sys.get_state() |> Map.has_key?(self())

          :ok = UserSocket.terminate({:error, :closed}, user_socket_state)
          refute SocketMonitor |> :sys.get_state() |> Map.has_key?(self())
        end)

      assert [log] = String.split(log, "\n", trim: true)

      assert log =~
               ~r/event=phoenix\.socket_disconnected reason='\{:error, :closed\}' duration_ms=\d+/
    end

    test "monitor/2 does nothing when transport PID is not self()" do
      {:ok, user_socket_state} = UserSocket.init(@user_socket_initial_state)
      assert {:ok, timestamp} = SocketMonitor |> :sys.get_state() |> Map.fetch(self())

      other_pid =
        spawn(fn ->
          Process.sleep(:infinity)
        end)

      on_exit(fn ->
        if Process.alive?(other_pid) do
          Process.exit(other_pid, :kill)
        end
      end)

      {_, %Phoenix.Socket{} = socket} = user_socket_state
      :ok = SocketMonitor.monitor(%Phoenix.Socket{socket | transport_pid: other_pid})
      refute SocketMonitor |> :sys.get_state() |> Map.has_key?(other_pid)
      assert {:ok, ^timestamp} = SocketMonitor |> :sys.get_state() |> Map.fetch(self())

      :ok = UserSocket.terminate({:error, :closed}, user_socket_state)
      refute SocketMonitor |> :sys.get_state() |> Map.has_key?(self())
    end

    test "multiple calls to monitor/2 update reference and timestamp" do
      {:ok, user_socket_state} = UserSocket.init(@user_socket_initial_state)

      assert {:ok, {previous_ref, previous_timestamp}} =
               SocketMonitor |> :sys.get_state() |> Map.fetch(self())

      {_, %Phoenix.Socket{} = socket} = user_socket_state
      SocketMonitor.monitor(socket)

      assert {:ok, {current_ref, current_timestamp}} =
               SocketMonitor |> :sys.get_state() |> Map.fetch(self())

      refute current_ref == previous_ref
      assert current_timestamp > previous_timestamp

      :ok = UserSocket.terminate({:error, :closed}, user_socket_state)
      refute SocketMonitor |> :sys.get_state() |> Map.has_key?(self())
    end

    test "demonitor/3 is idempotent" do
      {:ok, user_socket_state} = UserSocket.init(@user_socket_initial_state)
      assert SocketMonitor |> :sys.get_state() |> Map.has_key?(self())

      :ok = UserSocket.terminate({:error, :closed}, user_socket_state)
      refute SocketMonitor |> :sys.get_state() |> Map.has_key?(self())

      {_, %Phoenix.Socket{} = socket} = user_socket_state
      :ok = SocketMonitor.demonitor(socket, {:error, :closed})
      refute SocketMonitor |> :sys.get_state() |> Map.has_key?(self())
    end

    test "logs exactly once when a monitored process is killed" do
      pid = self()

      socket_pid =
        spawn(fn ->
          {:ok, _} = UserSocket.init(@user_socket_initial_state)
          send(pid, :ready)
          Process.sleep(:infinity)
        end)

      assert_receive :ready
      assert SocketMonitor |> :sys.get_state() |> Map.has_key?(socket_pid)

      socket_monitor_pid = Process.whereis(SocketMonitor)
      :erlang.trace(socket_monitor_pid, true, [:receive])

      on_exit(fn ->
        if Process.alive?(socket_monitor_pid) do
          :erlang.trace(socket_monitor_pid, false, [:receive])
        end
      end)

      log =
        capture_log(@capture_log_options, fn ->
          Process.exit(socket_pid, :kill)

          assert_receive {
            :trace,
            ^socket_monitor_pid,
            :receive,
            {:DOWN, _, :process, ^socket_pid, :killed}
          }

          refute SocketMonitor |> :sys.get_state() |> Map.has_key?(socket_pid)
        end)

      assert [log] = String.split(log, "\n", trim: true)

      assert log =~
               ~r/event=phoenix\.socket_disconnected reason=':killed' duration_ms=\d+/
    end
  end
end
