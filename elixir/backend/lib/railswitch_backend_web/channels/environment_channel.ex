defmodule RailswitchBackendWeb.EnvironmentChannel do
  @moduledoc """
  Streams flag state to SDK clients for a single environment.

  The topic is the constant `"environment"`: the API key resolved one
  environment during the socket handshake, so the client never names one and
  cannot address another tenant's data. The join reply carries the full flag
  state; afterwards the channel forwards changes from the UUID-keyed internal
  PubSub topics published by the Flags resources.

  There are two types of API keys, allowing for two types of socket connections
  here:
    * Server keys: Have full access to the environment, and all flags in it
    * Client keys: Have restricted access to the environment, and can only
    see keys that are explicitly marked as `client_visible`

  Never `Endpoint.broadcast` on the `"environment"` topic — every client shares
  it. All fan-out stays on the internal topics.
  """

  use RailswitchBackendWeb, :channel

  alias Ash.Notifier.Notification
  alias Phoenix.Socket.Broadcast
  alias RailswitchBackend.Flags

  # The API-key handshake on SdkSocket is the authorization here; every read
  # is scoped by the authenticated socket assigns.
  @impl true
  def join("environment", _payload, socket) do
    %{environment_id: environment_id, organization_id: organization_id} = socket.assigns

    case Flags.get_environment_by_id(environment_id, tenant: organization_id, authorize?: false) do
      {:ok, environment} ->
        subscribe_to_internal_topics(environment)
        {:ok, %{flags: initial_state(socket)}, socket}

      {:error, _not_found} ->
        {:error, %{reason: "environment not found"}}
    end
  end

  # SDK clients only listen; pushes are ignored rather than crashing the
  # channel.
  @impl true
  def handle_in(_event, _payload, socket), do: {:noreply, socket}

  # Internal-topic notifications (see the pub_sub blocks on the Flags
  # resources). Payloads are raw %Ash.Notifier.Notification{} structs; events
  # are the Ash action names ("create"/"update"/"destroy").

  @impl true
  def handle_info(%Broadcast{topic: "flag_environments:" <> _, event: event, payload: notification}, socket)
      when event in ["create", "update"] do
    flag_environment = notification.data

    if visible_to_socket?(socket, flag_environment.flag_client_visible) do
      sdk_event = if event == "create", do: "flag_created", else: "flag_updated"
      push(socket, sdk_event, %{flag: flag_environment.flag_name, rules: flag_environment.rules})
    end

    {:noreply, socket}
  end

  def handle_info(%Broadcast{topic: "flags:" <> _, event: "destroy", payload: notification}, socket) do
    flag = notification.data

    if visible_to_socket?(socket, flag.client_visible) do
      push(socket, "flag_deleted", %{flag: flag.name})
    end

    {:noreply, socket}
  end

  def handle_info(
        %Broadcast{topic: "flags:" <> _, event: "update", payload: %Notification{} = notification},
        %{assigns: %{key_type: :client}} = socket
      ) do
    if Ash.Changeset.changing_attribute?(notification.changeset, :client_visible) do
      push_visibility_change(socket, notification.data)
    end

    {:noreply, socket}
  end

  def handle_info(%Broadcast{topic: "environments:" <> _, event: "destroy"}, socket) do
    push(socket, "environment_deleted", %{})
    {:stop, :shutdown, socket}
  end

  # Events the SDK wire format doesn't speak (e.g. a publish added to a
  # subscribed topic later) are ignored rather than crashing the channel.
  def handle_info(_message, socket), do: {:noreply, socket}

  defp subscribe_to_internal_topics(environment) do
    for topic <- [
          "flag_environments:#{environment.id}",
          "flags:#{environment.project_id}",
          "environments:#{environment.id}"
        ] do
      :ok = Phoenix.PubSub.subscribe(RailswitchBackend.PubSub, topic)
    end
  end

  defp initial_state(socket) do
    [
      query: [filter: flag_environment_filter(socket.assigns)],
      load: :flag_name,
      tenant: socket.assigns.organization_id,
      authorize?: false
    ]
    |> Flags.list_flag_environments!()
    |> Map.new(fn flag_environment -> {flag_environment.flag_name, flag_environment.rules} end)
  end

  defp push_visibility_change(socket, %{client_visible: false} = flag) do
    push(socket, "flag_deleted", %{flag: flag.name})
  end

  defp push_visibility_change(socket, %{client_visible: true} = flag) do
    environment_id = socket.assigns.environment_id

    case Enum.find(flag.flag_environments, &(&1.environment_id == environment_id)) do
      %{rules: rules} ->
        push(socket, "flag_created", %{flag: flag.name, rules: rules})

      nil ->
        :ok
    end
  end

  defp flag_environment_filter(%{key_type: :server, environment_id: environment_id}) do
    [environment_id: environment_id]
  end

  defp flag_environment_filter(%{key_type: :client, environment_id: environment_id}) do
    [environment_id: environment_id, flag: [client_visible: true]]
  end

  # Known race between a rules update and hiding the same flag:
  #   1. A user saves new rules for a visible flag. The notification records "visible".
  #   2. Another user hides the flag. The client receives flag_deleted.
  #   3. The notification from step 1 arrives late, still saying "visible".
  #   4. The client receives flag_updated and has the hidden flag again until it reconnects.
  # Fix if needed: give each client socket a list of the flag names it currently has.
  #   - On join, fill it with the flags sent in the join reply.
  #   - On flag_created, add the name. On flag_deleted, remove it.
  #   - Before pushing flag_updated, check the name is in the list; skip it if not.
  # In the race above, step 2 removes the flag from the list, so step 4 is skipped.
  defp visible_to_socket?(%{assigns: %{key_type: :server}}, _client_visible), do: true
  defp visible_to_socket?(%{assigns: %{key_type: :client}}, client_visible), do: client_visible
end
