defmodule Skate.Radio.SQS.Events do
  @moduledoc """
  Consumes radio events with one producer, processor, and batch processor per pipeline.

  Each message contains an RTTMessages list. All entries are enriched in order;
  an invalid entry fails the entire SQS message.
  """

  use Broadway

  alias Broadway.Message

  alias Skate.Radio.VehicleData
  alias Skate.Radio.SQS.Config

  require Logger

  @spec start_link(GenServer.options()) :: GenServer.on_start()
  def start_link(_options \\ []) do
    case Config.queue_url(:events) do
      {:ok, queue_url} ->
        Broadway.start_link(__MODULE__,
          name: __MODULE__,
          producer: [
            module:
              {BroadwaySQS.Producer,
               queue_url: queue_url,
               config: [region: "us-east-1"],
               attribute_names: [:message_group_id, :sequence_number]},
            concurrency: 1
          ],
          processors: [
            default: [concurrency: 1]
          ],
          batchers: [
            default: [
              concurrency: 1,
              batch_size: 10,
              batch_timeout: 2000
            ]
          ]
        )

      :error ->
        {:error, "radio events queue url is invalid or missing"}
    end
  end

  @impl Broadway
  @spec handle_message(atom(), Message.t(), term()) :: Message.t()
  def handle_message(_processor, %Message{data: body} = message, _context)
      when is_binary(body) do
    with {:ok, event} <- decode_body(body),
         {:ok, rtts} <- enrich_rtts_vehicle_data(event) do
      Message.put_data(message, rtts)
    else
      {:error, reason} ->
        Logger.warning("Radio event processing failed: #{inspect(reason)}")
        Message.failed(message, reason)
    end
  end

  def handle_message(_processor, message, _context) do
    Logger.warning("Radio event processing failed: invalid message body")
    Message.failed(message, :invalid_message_body)
  end

  defp decode_body(body) do
    case Jason.decode(body) do
      {:ok, event} -> {:ok, event}
      {:error, _error} -> {:error, :invalid_json}
    end
  end

  defp enrich_rtts_vehicle_data(%{"RTTMessages" => rtts}) when is_list(rtts) do
    rtts
    |> Enum.reduce_while({:ok, []}, fn rtt, {:ok, acc} ->
      case VehicleData.merge_and_validate_data(rtt) do
        {:ok, data} -> {:cont, {:ok, [data | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, data} -> {:ok, Enum.reverse(data)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp enrich_rtts_vehicle_data(_event), do: {:error, :invalid_rtt_data}

  @impl Broadway
  @spec handle_batch(atom(), [Message.t()], Broadway.BatchInfo.t(), term()) :: [Message.t()]
  def handle_batch(_batcher, messages, _batch_info, _context) do
    Enum.map(
      messages,
      fn %Message{data: rtts, metadata: metadata} = message ->
        attributes = Map.get(metadata, :attributes, %{})

        Logger.info(
          "received radio event: rtt_count=#{length(rtts)} " <>
            "message_group_id=#{Map.get(attributes, "message_group_id")} " <>
            "sequence_number=#{Map.get(attributes, "sequence_number")}"
        )

        message
      end
    )
  end
end
