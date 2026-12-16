defmodule Skate.Radio.StoreTest do
  # Migrate tests to cover these actions when migrating to persistent store
  use ExUnit.Case

  alias Skate.Radio.Store

  setup do
    store = start_supervised!({Store, name: __MODULE__})
    %{store: store}
  end

  test "stores, replaces, deletes, and publishes updates for every radio type", %{store: store} do
    for type <- Store.types() do
      entity = %{"status" => "active"}
      replacement = %{"status" => "updated"}

      assert Store.all(type, store) == %{}
      assert Store.get(type, "1", store) == nil

      Phoenix.PubSub.subscribe(Skate.PubSub, "radio:#{type}")
      Phoenix.PubSub.subscribe(Skate.PubSub, "radio:#{type}:1")

      assert :ok = Store.set(type, "1", entity, store)
      assert Store.get(type, "1", store) == entity
      assert_receive {:radio_updated, _, %{"1" => ^entity}}
      assert_receive {:radio_updated, _, ^entity}

      assert :ok = Store.set(type, "1", replacement, store)
      assert Store.all(type, store) == %{"1" => replacement}
      assert_receive {:radio_updated, _, %{"1" => ^replacement}}
      assert_receive {:radio_updated, _, ^replacement}

      for other_type <- Store.types() -- [type] do
        assert Store.all(other_type, store) == %{}
      end

      assert :ok = Store.delete(type, "1", store)
      assert Store.all(type, store) == %{}
      assert_receive {:radio_updated, _, %{}}
      assert_receive {:radio_updated, _, nil}
    end
  end

  test "identifies collection notifications for different radio types", %{store: store} do
    Phoenix.PubSub.subscribe(Skate.PubSub, "radio:rtts")
    Phoenix.PubSub.subscribe(Skate.PubSub, "radio:calls")
    entity = %{"status" => "active"}

    Store.set("rtts", "1", entity, store)
    Store.set("calls", "2", entity, store)

    assert_receive {:radio_updated, "radio:rtts", %{"1" => ^entity}}
    assert_receive {:radio_updated, "radio:calls", %{"2" => ^entity}}
  end
end
