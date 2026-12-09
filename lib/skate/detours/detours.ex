defmodule Skate.Detours.Detours do
  @moduledoc """
  The Detours.Db context.
  """

  import Ecto.Query, warn: false
  alias Skate.Repo
  alias Skate.Detours.Db.Detour
  alias Skate.Detours.SnapshotSerde
  alias Skate.Detours.S3Exporter
  alias Skate.Detours.Detour.Simple, as: SimpleDetour
  alias Skate.Detours.Detour.WithState, as: DetourWithState
  alias Skate.Notifications
  alias Skate.Settings.{TestGroup, User}
  alias Skate.Settings.Db.User, as: DbUser
  require Logger

  @doc """
  Returns the list of detours with author, sorted by updated_at

  ## Examples

      iex> list_detours()
      [%Detour{}, ...]
  """

  def list_detours do
    Repo.all(
      Skate.Detours.Db.Detour.Queries.select_detour_list_info(),
      telemetry_options: [function: :list_detours]
    )
  end

  def list_detours(fields) do
    Skate.Detours.Db.Detour.Queries.select_fields(fields)
    |> Skate.Detours.Db.Detour.Queries.sorted_by_last_updated()
    |> Repo.all(telemetry_options: [function: :list_detours__with_fields])
  end

  def detours_for_route(route_id, status, limit \\ nil, offset \\ nil, filters \\ %{})

  def detours_for_route("all", status, limit, offset, filters) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_status_filter(status)
    |> apply_filters(filters)
    |> apply_pagination(limit, offset)
    |> Repo.all(telemetry_options: [function: :detours_for_route__all])
    |> Enum.map(&db_detour_to_detour/1)
    |> Enum.reject(&is_nil/1)
  end

  def detours_for_route(route_id, status, limit, offset, filters) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_status_filter(status)
    |> apply_route_id_filter(route_id)
    |> apply_filters(filters)
    |> apply_pagination(limit, offset)
    |> Repo.all(telemetry_options: [function: :detours_for_route])
    |> Enum.map(&db_detour_to_detour/1)
    |> Enum.reject(&is_nil/1)
  end

  def count_detours_for_route(route_id, status, filters \\ %{})

  def count_detours_for_route("all", status, filters) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_status_filter(status)
    |> apply_filters(filters)
    |> Repo.aggregate(
      :count,
      :id,
      telemetry_options: [function: :count_detours_for_route__all]
    )
  end

  def count_detours_for_route(route_id, status, filters) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_status_filter(status)
    |> apply_route_id_filter(route_id)
    |> apply_filters(filters)
    |> Repo.aggregate(
      :count,
      :id,
      telemetry_options: [function: :count_detours_for_route]
    )
  end

  defp apply_status_filter(query, status) do
    mode =
      if Skate.Detours.Autoclosing.enabled?() do
        :autoclosing
      else
        :default
      end

    apply_status_filter(query, status, mode)
  end

  defp apply_status_filter(query, status, :default = _mode) do
    where(query, [detour: d], d.status == ^status)
  end

  defp apply_status_filter(query, status, :autoclosing = _mode) do
    Skate.Detours.Autoclosing.apply_status_filter(query, status)
  end

  defp apply_route_id_filter(query, route_id) do
    where(query, [detour: d], d.route_id == ^route_id)
  end

  defp apply_filters(query, filters) when is_map(filters) do
    query
    |> apply_intersection_filter(Map.get(filters, :intersection))
    |> apply_reason_filter(Map.get(filters, :reason))
    |> apply_updated_at_filter(Map.get(filters, :updated_at))
  end

  defp apply_filters(query, _), do: query

  defp apply_intersection_filter(query, nil), do: query
  defp apply_intersection_filter(query, ""), do: query

  defp apply_intersection_filter(query, text) do
    where(query, [detour: d], ilike(d.nearest_intersection, ^"%#{text}%"))
  end

  defp apply_reason_filter(query, nil), do: query
  defp apply_reason_filter(query, ""), do: query
  defp apply_reason_filter(query, reason), do: where(query, [detour: d], d.reason == ^reason)

  defp apply_updated_at_filter(query, nil), do: query
  defp apply_updated_at_filter(query, []), do: query

  defp apply_updated_at_filter(query, dates) when is_list(dates) do
    where(query, [detour: d], fragment("?::date", d.updated_at) in ^dates)
  end

  # Fetches a certain range of detours, determined by limit and offset
  defp apply_pagination(query, nil, nil), do: query

  defp apply_pagination(query, limit, nil) when is_integer(limit) do
    limit(query, ^limit)
  end

  defp apply_pagination(query, nil, offset) when is_integer(offset) do
    offset(query, ^offset)
  end

  defp apply_pagination(query, limit, offset) when is_integer(limit) and is_integer(offset) do
    query
    |> offset(^offset)
    |> limit(^limit)
  end

  def detours_for_user(user_id, status, limit \\ nil, offset \\ nil, filters \\ %{}) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_user_and_status_filter(user_id, status)
    |> apply_filters(filters)
    |> apply_pagination(limit, offset)
    |> Repo.all(telemetry_options: [function: :detours_for_user])
    |> Enum.map(&db_detour_to_detour/1)
    |> Enum.reject(&is_nil/1)
  end

  def count_detours_for_user(user_id, status, filters \\ %{}) do
    Skate.Detours.Db.Detour.Queries.select_detour_list_info()
    |> apply_user_and_status_filter(user_id, status)
    |> apply_filters(filters)
    |> Repo.aggregate(
      :count,
      :id,
      telemetry_options: [function: :count_detours_for_user]
    )
  end

  defp apply_user_and_status_filter(query, user_id, :draft) do
    apply_status_filter(
      where(query, [detour: d], d.author_id == ^user_id),
      :draft
    )
  end

  defp apply_user_and_status_filter(query, _user_id, status) do
    apply_status_filter(query, status)
  end

  def db_detour_to_detour(%{status: status} = db_detour) do
    SimpleDetour.from(status, db_detour)
  end

  @doc """
  Gets a single detour.

  Raises `Ecto.NoResultsError` if the Detour does not exist.

  ## Examples

      iex> get_detour!(123)
      %Detour{}

      iex> get_detour!(456)
      ** (Ecto.NoResultsError)

  """
  def get_detour!(id),
    do:
      Repo.get!(
        Detour,
        id,
        telemetry_options: [function: :get_detour!]
      )

  @doc """
  Gets a single detour.

  Returns `nil` if the Detour does not exist.

  Raises `ArgumentError` if `id` is `nil`

  ## Examples

      iex> get_detour(123)
      %Detour{}

      iex> get_detour(456)
      nil

      iex> get_detour(nil)
      ** (ArgumentError)

  """
  def get_detour(id),
    do:
      Repo.get(
        Detour,
        id,
        telemetry_options: [function: :get_detour]
      )

  @doc """
  Gets a single detour authored by the provided user_id.

  Raises `Ecto.NoResultsError` if the Detour does not exist.

  ## Examples

      iex> get_detour_for_user!(123, 123)
      %Detour{}

      iex> get_detour_for_user!(456, 123)
      ** (Ecto.NoResultsError)

  """
  def get_detour_for_user!(id, user_id),
    do:
      Repo.get_by!(
        Detour,
        [id: id, author_id: user_id],
        telemetry_options: [function: :get_detour_for_user!]
      )

  @doc """
  Gets a single detour with state intact.

  Raises `Ecto.NoResultsError` if the Detour does not exist.

  ## Examples

      iex> get_detour_with_state!(123)
      %DetourWithState{}

      iex> get_detour_with_state!(456)
      ** (Ecto.NoResultsError)

  """
  @spec get_detour_with_state!(integer()) :: DetourWithState.t()
  def get_detour_with_state!(id) do
    detour =
      (detour in Skate.Detours.Db.Detour)
      |> from(where: detour.id == ^id, preload: [:author])
      |> Repo.one!(telemetry_options: [function: :get_detour_with_state!])

    %DetourWithState{
      state: SnapshotSerde.serialize(detour),
      updated_at: timestamp_to_unix(detour.updated_at),
      author: detour.author.email
    }
  end

  @doc """
  Update or insert a detour given a user id and a XState Snapshot.
  """
  def upsert_from_snapshot(author_id, %{} = snapshot) do
    changeset =
      Skate.Detours.SnapshotSerde.deserialize(author_id, snapshot)

    do_upsert_from_snapshot(changeset, author_id)
  end

  defp do_upsert_from_snapshot(%Ecto.Changeset{changes: changes} = changeset, _author_id)
       when map_size(changes) == 0 do
    {:ok, Ecto.Changeset.apply_changes(changeset)}
  end

  defp do_upsert_from_snapshot(changeset, author_id) do
    detour = Ecto.Changeset.apply_changes(changeset)

    with swiftly_response <- update_swiftly(changeset, detour),
         enriched_changeset <- Detour.put_change_from_swiftly(swiftly_response, changeset),
         {:ok, %Detour{} = new_record} <-
           Skate.Repo.insert(
             enriched_changeset,
             returning: true,
             conflict_target: [:id],
             on_conflict: {:replace, Map.keys(enriched_changeset.changes)},
             telemetry_options: [function: :do_upsert_from_snapshot]
           ) do
      handle_detour_updated(enriched_changeset, new_record, author_id)
      {:ok, new_record}
    end
  end

  @spec autoclose_detour(Detour.t()) :: {:ok, nil} | {:error, any()}
  def autoclose_detour(%Detour{} = detour) do
    partial_changeset = build_deactivation_changeset(detour)
    swiftly_response = update_swiftly(partial_changeset, detour)
    changeset = Detour.put_change_from_swiftly(swiftly_response, partial_changeset)

    with {:ok, new_record} <-
           Repo.update(
             changeset,
             telemetry_options: [function: :autoclose_detour]
           ) do
      handle_detour_updated(changeset, new_record, new_record.author_id)
      {:ok, nil}
    end
  end

  # Side-effects from updating a detour
  defp handle_detour_updated(changeset, new_record, author_id) do
    broadcast_detour(new_record, author_id)
    schedule_autoclose_job(changeset, new_record)
    process_notifications(changeset, new_record)
    trigger_active_detour_s3_export_job(changeset, new_record)
    log_metadata(changeset, new_record)
  end

  defp schedule_autoclose_job(
         %Ecto.Changeset{
           data: %Detour{status: :active},
           changes: %{autoclose_on: _}
         },
         detour
       ) do
    Skate.Detours.Autoclosing.Job.reschedule(detour)
  end

  defp schedule_autoclose_job(
         %Ecto.Changeset{
           data: %Detour{status: :draft},
           changes: %{status: :active}
         },
         detour
       ) do
    Skate.Detours.Autoclosing.Job.schedule(detour)
  end

  defp schedule_autoclose_job(_, _), do: nil

  @spec delete_draft_detour(Detour.t(), DbUser.id()) :: :ok
  def delete_draft_detour(detour, author_id) do
    author_uuid =
      author_id
      |> User.get_by_id!()
      |> Map.get(:uuid)

    {:ok, _} = delete_detour(detour)

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:draft:" <> author_uuid,
      {:draft_detour_deleted, detour.id}
    )
  end

  @spec activate_detour(String.t(), DbUser.id(), String.t(), String.t()) ::
          {:ok, Detour.t()} | {:error, :not_found | :unauthorized | :invalid_status}
  def activate_detour(detour_id, author_id, selected_duration, selected_reason) do
    with {:ok, detour} <- fetch_detour_for_activation(detour_id, author_id),
         :ok <- validate_detour_status(detour),
         partial_changeset <-
           build_activation_changeset(detour, selected_duration, selected_reason),
         swiftly_response <- update_swiftly(partial_changeset, detour),
         changeset <-
           Skate.Detours.Db.Detour.put_change_from_swiftly(swiftly_response, partial_changeset),
         {:ok, new_record} <-
           Repo.update(changeset, telemetry_options: [function: :activate_detour]) do
      handle_detour_updated(changeset, new_record, author_id)
      {:ok, new_record}
    end
  end

  def manual_deactivate_detour(detour_id) do
    get_detour!(detour_id)
    |> build_deactivation_changeset()
    |> Repo.update!(telemetry_options: [function: :manual_deactivate_detour])
  end

  defp fetch_detour_for_activation(detour_id, user_id) do
    case Repo.get(
           Detour,
           detour_id,
           telemetry_options: [function: :fetch_detour_for_activation]
         ) do
      nil ->
        {:error, :not_found}

      %Detour{author_id: ^user_id} = detour ->
        {:ok, detour}

      %Detour{} ->
        {:error, :unauthorized}
    end
  end

  defp validate_detour_status(%Detour{status: :draft}), do: :ok
  defp validate_detour_status(_), do: {:error, :invalid_status}

  defp build_activation_changeset(detour, selected_duration, selected_reason) do
    Detour.changeset(detour, %{
      state_value: %{"SaveState" => "Saved", "Detour Drawing" => %{"Active" => "Reviewing"}},
      status: :active,
      estimated_duration: selected_duration,
      reason: selected_reason,
      activated_at: DateTime.utc_now(:millisecond),
      autoclose_on:
        if(Skate.Detours.Autoclosing.enabled?(),
          do: Skate.Detours.Autoclosing.calculate_autoclose_on(selected_duration),
          else: nil
        )
    })
  end

  defp build_deactivation_changeset(detour) do
    Detour.changeset(
      detour,
      %{
        state_value: %{"SaveState" => "Saved", "Detour Drawing" => "Past"},
        status: :past
      }
    )
  end

  def copy_to_draft_detour(%{status: :past} = detour, author_id) do
    with {:ok, new_draft_detour} <-
           %Detour{author_id: author_id, copied_from: detour}
           |> Detour.copy_to_draft_changeset(detour)
           |> Repo.insert(telemetry_options: [function: :copy_to_draft_detour]) do
      broadcast_detour(new_draft_detour, author_id)
      {:ok, new_draft_detour}
    end
  end

  def copy_to_draft_detour(_detour, _author_id), do: {:error, :not_a_past_detour}

  @spec broadcast_detour(Detour.t(), DbUser.id()) :: :ok
  defp broadcast_detour(%Detour{status: :draft} = detour, author_id) do
    author_uuid =
      author_id
      |> User.get_by_id!()
      |> Map.get(:uuid)

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:draft:" <> author_uuid,
      {:detour_drafted, db_detour_to_detour(detour)}
    )
  end

  defp broadcast_detour(%Detour{status: :active, route_id: route_id} = detour, author_id) do
    author_uuid =
      author_id
      |> User.get_by_id!()
      |> Map.get(:uuid)

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:draft:" <> author_uuid,
      {:detour_activated, db_detour_to_detour(detour)}
    )

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:active:" <> route_id,
      {:detour_activated, db_detour_to_detour(detour)}
    )

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:active",
      {:detour_activated, db_detour_to_detour(detour)}
    )
  end

  defp broadcast_detour(%Detour{status: :past, route_id: route_id} = detour, _author_id) do
    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:active:" <> route_id,
      {:detour_deactivated, db_detour_to_detour(detour)}
    )

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:active",
      {:detour_deactivated, db_detour_to_detour(detour)}
    )

    Phoenix.PubSub.broadcast(
      Skate.PubSub,
      "detours:past",
      {:detour_deactivated, db_detour_to_detour(detour)}
    )
  end

  defp process_notifications(
         %Ecto.Changeset{
           data: %Detour{status: :draft},
           changes: %{status: :active}
         },
         %Detour{} = detour
       ) do
    Notifications.Notification.create_activated_detour_notification_from_detour(detour)

    %SimpleDetour{estimated_duration: estimated_duration} = db_detour_to_detour(detour)
    expires_at = calculate_expiration_timestamp(detour, estimated_duration)

    Skate.Detours.NotificationScheduler.detour_activated(detour, expires_at)
  end

  defp process_notifications(
         %Ecto.Changeset{
           data: %Detour{status: :active},
           changes: %{status: :past}
         },
         %Detour{} = detour
       ) do
    Notifications.Notification.create_deactivated_detour_notification_from_detour(detour)
    Skate.Detours.NotificationScheduler.detour_deactivated(detour)
  end

  defp process_notifications(
         %Ecto.Changeset{
           changes: %{estimated_duration: selected_duration} = changes,
           data: %Detour{
             status: :active,
             estimated_duration: previous_duration
           }
         },
         %Detour{} = detour
       ) do
    maybe_notify_detour_updated(changes, detour)

    if previous_duration != selected_duration do
      %SimpleDetour{estimated_duration: estimated_duration} = db_detour_to_detour(detour)
      expires_at = calculate_expiration_timestamp(detour, estimated_duration)

      Skate.Detours.NotificationScheduler.detour_duration_changed(detour, expires_at)
    end
  end

  defp process_notifications(
         %Ecto.Changeset{
           changes: changes,
           data: %Detour{status: :active}
         },
         %Detour{} = detour
       ) do
    maybe_notify_detour_updated(changes, detour)
  end

  defp process_notifications(_, _), do: nil

  defp maybe_notify_detour_updated(changes, detour) do
    if is_map_key(changes, :end_point) or
         is_map_key(changes, :start_point) or
         is_map_key(changes, :waypoints) do
      Notifications.Notification.create_updated_detour_notification_from_detour(detour)
    end
  end

  @spec trigger_active_detour_s3_export_job(
          Ecto.Changeset.t(),
          Detour.t()
        ) :: {:ok, Oban.Job.t()} | {:ok, nil} | {:error, Oban.Job.changeset() | term()}
  defp trigger_active_detour_s3_export_job(changeset, detour) do
    reason =
      case Ecto.Changeset.fetch_change(changeset, :status) do
        # ignore when detour status changes to ':draft'
        {:ok, :draft} ->
          nil

        # trigger when the detour status changes to either ':active' or ':past'
        {:ok, new_status} ->
          "detour #{detour.id} status changed to ':#{new_status}'"

        # if the detour status did not change...
        :error ->
          # ...but the detour is active...
          if detour.status == :active do
            cond do
              # ...trigger when the estimated duration changed...
              !is_nil(Ecto.Changeset.get_change(changeset, :estimated_duration)) ->
                "active detour #{detour.id} estimated duration changed"

              # ...or when saving active detour edits (via updated_at changes)...
              !is_nil(Ecto.Changeset.get_change(changeset, :updated_at)) ->
                "active detour #{detour.id} changed"

              # ...ignore otherwise
              true ->
                nil
            end
          end
      end

    if is_binary(reason) do
      case Application.fetch_env(:skate, :s3_bucket) do
        {:ok, s3_bucket} when is_binary(s3_bucket) ->
          %{
            reason: reason,
            filter: %{"status" => "active"},
            bucket: s3_bucket
          }
          |> S3Exporter.new()
          |> Oban.insert()

        _ ->
          {:ok, nil}
      end
    else
      {:ok, nil}
    end
  end

  defp test_group_enabled?() do
    case TestGroup.get_by_name("send-detours-to-swiftly-enabled") do
      %TestGroup{override: :enabled} -> true
      _ -> false
    end
  end

  defp update_swiftly(changeset, detour) do
    update_swiftly_fn = fn ->
      update_swiftly(changeset, detour, test_group_enabled?())
    end

    Helpers.retry(update_swiftly_fn, 1)
  end

  # Create adjustment in swiftly when activating drawn detours
  defp update_swiftly(
         %Ecto.Changeset{
           data: %Detour{status: :draft},
           changes: %{status: :active}
         },
         %Detour{is_text_only: false} = detour,
         true
       ) do
    {:ok, adjustment_request} = Swiftly.API.Requests.to_swiftly(detour)

    service_adjustments_module().create_adjustment_v1(
      adjustment_request,
      build_swiftly_opts()
    )
  end

  # Create adjustment in swiftly when updating active text-only detours to drawn
  defp update_swiftly(
         %Ecto.Changeset{
           data: %Detour{is_text_only: true, status: :active},
           changes: %{is_text_only: false}
         },
         %Detour{} = detour,
         true
       ) do
    {:ok, adjustment_request} = Swiftly.API.Requests.to_swiftly(detour)

    service_adjustments_module().create_adjustment_v1(
      adjustment_request,
      build_swiftly_opts()
    )
  end

  # Remove adjustment from swiftly when an activated drawn detour is updated to be text-only
  defp update_swiftly(
         %Ecto.Changeset{data: %Detour{swiftly_id: swiftly_id}, changes: %{is_text_only: true}},
         %Detour{},
         true
       )
       when is_binary(swiftly_id) do
    service_adjustments_module().delete_adjustment_v1(swiftly_id, build_swiftly_opts())
  end

  # Remove adjustment from swiftly when a drawn detour is deactivated
  defp update_swiftly(
         %Ecto.Changeset{
           data: %Detour{status: :active, swiftly_id: swiftly_id},
           changes: %{status: :past}
         },
         %Detour{},
         true
       )
       when is_binary(swiftly_id) do
    service_adjustments_module().delete_adjustment_v1(swiftly_id, build_swiftly_opts())
  end

  # Update swiftly when an active detour has relevant fields updated
  defp update_swiftly(
         %Ecto.Changeset{
           data: %Detour{status: :active},
           changes: %{updated_at: _} = changes
         },
         %Detour{} = detour,
         true
       )
       when is_map_key(changes, :end_point) or
              is_map_key(changes, :start_point) or
              is_map_key(changes, :waypoints) do
    {:ok, adjustment_request} = Swiftly.API.Requests.to_swiftly(detour)

    case Map.get(detour, :swiftly_id) do
      nil ->
        {:error, :not_found}

      adjustment_id ->
        service_adjustments_module().create_adjustment_v1(
          adjustment_request,
          Keyword.put(build_swiftly_opts(), :adjustment_id, adjustment_id)
        )
    end
  end

  defp update_swiftly(_, _, _), do: :ok

  defp log_metadata(
         %Ecto.Changeset{
           changes: %{status: :past},
           data: %{status: :active}
         },
         %Detour{} = detour
       ) do
    now = DateTime.utc_now()

    minutes_active =
      if detour.activated_at,
        do: DateTime.diff(now, detour.activated_at, :minute),
        else: "unknown"

    Logger.info(
      "deactivate_detour id=#{detour.id} " <>
        "activated_at=#{format_datetime(detour.activated_at)} " <>
        "deactivated_at=#{format_datetime(now)} " <>
        "minutes_active=#{minutes_active} " <>
        "estimated_duration=#{format_str(detour.estimated_duration)} " <>
        "copied_from_id=#{detour.copied_from_id || "none"} " <>
        "reason=#{format_str(detour.reason)}"
    )
  end

  defp log_metadata(
         %Ecto.Changeset{
           changes: %{status: :active},
           data: %{status: :draft}
         },
         %Detour{} = detour
       ) do
    Logger.info(
      "activate_detour id=#{detour.id} " <>
        "activated_at=#{format_datetime(detour.activated_at)} " <>
        "estimated_duration=#{format_str(detour.estimated_duration)} " <>
        "autoclose_on=#{format_str(detour.autoclose_on)} " <>
        "copied_from_id=#{detour.copied_from_id || "none"} " <>
        "reason=#{format_str(detour.reason)}"
    )
  end

  defp log_metadata(
         %Ecto.Changeset{
           changes: %{updated_at: _} = changes,
           data: %{status: :active}
         },
         %Detour{} = detour
       ) do
    Logger.info(
      "update_detour id=#{detour.id} " <>
        "activated_at=#{format_datetime(detour.activated_at)} " <>
        "estimated_duration=#{format_str(detour.estimated_duration)} " <>
        "autoclose_on=#{format_str(detour.autoclose_on)} " <>
        "copied_from_id=#{detour.copied_from_id || "none"} " <>
        "reason=#{format_str(detour.reason)} " <>
        "changed_fields=#{inspect(Map.keys(changes))}"
    )
  end

  defp log_metadata(_, _), do: nil

  defp format_datetime(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp format_datetime(_), do: "none"

  defp format_str(str) when is_binary(str), do: String.replace(str, " ", "_")
  defp format_str(_), do: "none"

  def sync_swiftly_with_skate(
        adjustments_module \\ service_adjustments_module(),
        enabled? \\ test_group_enabled?()
      )

  def sync_swiftly_with_skate(adjustments_module, enabled?) do
    do_sync_swiftly_with_skate(adjustments_module, enabled?)
  end

  defp do_sync_swiftly_with_skate(_adjustments_module, false), do: :ok

  defp do_sync_swiftly_with_skate(adjustments_module, true) do
    Logger.info("event=swiftly_sync starting")

    skate_detour_ids =
      Skate.Detours.Db.Detour.Queries.select_detour_list_info()
      |> where([detour: d], d.status == :active and d.is_text_only != true)
      |> Repo.all(telemetry_options: [function: :do_sync_swiftly_with_skate])
      |> Enum.map(fn detour -> detour.id end)
      |> MapSet.new()

    Logger.info("event=swiftly_sync skate_active_detours=#{MapSet.size(skate_detour_ids)}")

    swiftly_adjustments =
      case get_swiftly_adjustments(adjustments_module) do
        {:ok, adjustments} ->
          Logger.info("event=swiftly_sync fetched_adjustments=#{length(adjustments)}")
          adjustments

        {:error, reason} = error ->
          Logger.error("event=swiftly_sync get_adjustments_failed reason=#{inspect(reason)}")
          error
      end

    case swiftly_adjustments do
      {:error, _} ->
        Logger.error("event=swiftly_sync aborting due to failed adjustment fetch")
        :error

      adjustments when is_list(adjustments) ->
        do_sync_adjustments(adjustments_module, skate_detour_ids, adjustments)
    end
  end

  defp do_sync_adjustments(adjustments_module, skate_detour_ids, swiftly_adjustments) do
    swiftly_adjustments_map =
      swiftly_adjustments
      |> Enum.filter(fn adjustment ->
        notes = Map.get(adjustment, :notes) || ""

        adjustment.feedId == service_adjustments_feed_id() and
          case Integer.parse(notes, 10) do
            :error ->
              Logger.warning(
                "invalid_adjustment_note id=#{adjustment.id} notes=#{inspect(adjustment.notes)}"
              )

              false

            _ ->
              true
          end
      end)
      |> Map.new(fn adjustment ->
        {String.to_integer(adjustment.notes), adjustment}
      end)

    swiftly_detour_ids =
      swiftly_adjustments_map
      |> Map.keys()
      |> MapSet.new()

    extra_in_swiftly =
      swiftly_detour_ids |> MapSet.difference(skate_detour_ids) |> MapSet.to_list()

    missing_in_swiftly =
      skate_detour_ids |> MapSet.difference(swiftly_detour_ids) |> MapSet.to_list()

    Logger.info(
      "event=swiftly_sync swiftly_matched_adjustments=#{MapSet.size(swiftly_detour_ids)} extra_in_swiftly=#{length(extra_in_swiftly)} missing_in_swiftly=#{length(missing_in_swiftly)}"
    )

    Enum.each(extra_in_swiftly, fn extra_detour_id ->
      adjustment_id =
        swiftly_adjustments_map
        |> Map.get(extra_detour_id)
        |> Map.get(:id)

      sync_delete_extra(adjustments_module, extra_detour_id, adjustment_id)
    end)

    Enum.each(missing_in_swiftly, fn missing_detour_id ->
      sync_create_missing(adjustments_module, missing_detour_id)
    end)

    Logger.info("event=swiftly_sync completed")
  end

  defp sync_delete_extra(_adjustments_module, _detour_id, nil), do: :noop

  defp sync_delete_extra(adjustments_module, detour_id, adjustment_id) do
    result = adjustments_module.delete_adjustment_v1(adjustment_id, build_swiftly_opts())

    case result do
      {:error, reason} ->
        Logger.error(
          "event=swiftly_sync delete_extra_failed detour_id=#{detour_id} adjustment_id=#{adjustment_id} reason=#{inspect(reason)}"
        )

      _ ->
        Logger.info(
          "event=swiftly_sync deleted_extra detour_id=#{detour_id} adjustment_id=#{adjustment_id}"
        )
    end
  end

  defp sync_create_missing(adjustments_module, detour_id) do
    result = create_in_swiftly(detour_id, adjustments_module)

    case result do
      {:error, reason} ->
        Logger.error(
          "event=swiftly_sync create_missing_failed detour_id=#{detour_id} reason=#{inspect(reason)}"
        )

      _ ->
        Logger.info("event=swiftly_sync created_missing detour_id=#{detour_id}")
    end
  end

  def get_swiftly_adjustments(
        adjustments_module \\ service_adjustments_module(),
        retry_count \\ 5
      ) do
    retry_function = fn ->
      adjustments_module.get_adjustments_v1(
        Keyword.put(build_swiftly_opts(), :adjustmentTypes, "DETOUR_V0")
      )
    end

    with {:ok, response} <- Helpers.retry(retry_function, retry_count) do
      adjustments =
        response
        |> Map.get(:adjustments, [])
        |> Enum.filter(fn adjustment -> adjustment.feedId == service_adjustments_feed_id() end)

      {:ok, adjustments}
    end
  end

  def get_swiftly_adjustment_for_detour(
        detour_id,
        adjustments_module \\ service_adjustments_module()
      ) do
    {:ok, swiftly_adjustments} = get_swiftly_adjustments(adjustments_module)

    Enum.find(swiftly_adjustments, fn adjustment ->
      notes = Map.get(adjustment, :notes) || ""

      case Integer.parse(notes, 10) do
        :error ->
          Logger.warning(
            "invalid_adjustment_note id=#{adjustment.id} notes=#{inspect(adjustment.notes)}"
          )

          false

        {_parsed_note, _} ->
          notes == detour_id
      end
    end)
  end

  def delete_in_swiftly(detour_id, adjustments_module \\ service_adjustments_module()) do
    swiftly_adjustment = get_swiftly_adjustment_for_detour(detour_id, adjustments_module)

    if swiftly_adjustment do
      adjustments_module.delete_adjustment_v1(
        Map.get(swiftly_adjustment, :id),
        build_swiftly_opts()
      )
    else
      Logger.warning("swiftly adjustment not found")
    end
  end

  def create_in_swiftly(detour_id, adjustments_module \\ service_adjustments_module()) do
    detour = get_detour!(detour_id)

    {:ok, adjustment_request} = Swiftly.API.Requests.to_swiftly(detour)

    adjustments_module.create_adjustment_v1(
      adjustment_request,
      build_swiftly_opts()
    )
  end

  defp build_swiftly_opts() do
    Application.get_env(:skate, Swiftly.API.ServiceAdjustments)
  end

  defp service_adjustments_module() do
    Application.get_env(:skate, :swiftly)[:adjustments_module]
  end

  defp service_adjustments_feed_id() do
    build_swiftly_opts()[:feed_id]
  end

  @doc """
  Deletes a detour.

  ## Examples

      iex> delete_detour(detour)
      {:ok, %Detour{}}

      iex> delete_detour(detour)
      {:error, %Ecto.Changeset{}}

  """
  def delete_detour(%Detour{} = detour) do
    Repo.delete(detour, telemetry_options: [function: :delete_detour])
  end

  @doc """
  Deletes all detours.
  """
  def delete_all_detours() do
    Repo.delete_all(Detour, telemetry_options: [function: :delete_all_detours])
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking detour changes.

  ## Examples

      iex> change_detour(detour)
      %Ecto.Changeset{data: %Detour{}}

  """
  def change_detour(%Detour{} = detour, attrs \\ %{}) do
    Detour.changeset(detour, attrs)
  end

  # Converts the db timestamp to unix
  defp timestamp_to_unix(db_date) do
    db_date
    |> DateTime.from_naive!("Etc/UTC")
    |> DateTime.to_unix()
  end

  def calculate_expiration_timestamp(%{status: :active} = detour, estimated_duration),
    do: do_calculate_expiration_timestamp(detour, estimated_duration)

  def calculate_expiration_timestamp(_, _), do: nil

  defp do_calculate_expiration_timestamp(
         _detour,
         "Until further notice"
       ) do
    nil
  end

  defp do_calculate_expiration_timestamp(
         detour,
         "Until end of service"
       ) do
    Util.Time.end_of_service(detour.activated_at)
  end

  defp do_calculate_expiration_timestamp(
         detour,
         duration
       )
       when is_binary(duration) do
    cond do
      duration =~ ~r/\d+ hour/ ->
        hours =
          duration
          |> String.split()
          |> Enum.at(0)
          |> String.to_integer()

        detour
        |> Map.get(:activated_at)
        |> DateTime.add(hours, :hour)

      duration =~ ~r/\d{4}-\d{2}-\d{2}/ ->
        duration
        |> Date.from_iso8601!()
        |> Util.Time.end_of_service()

      true ->
        nil
    end
  end
end
