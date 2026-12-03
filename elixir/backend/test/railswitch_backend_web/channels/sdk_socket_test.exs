defmodule RailswitchBackendWeb.SdkSocketTest do
  use RailswitchBackendWeb.ChannelCase, async: true

  import Ash.Generator
  import Ecto.Query

  alias RailswitchBackend.AccountsGenerator
  alias RailswitchBackend.Flags
  alias RailswitchBackend.Flags.EnvironmentApiKey
  alias RailswitchBackend.FlagsGenerator
  alias RailswitchBackend.OrgsGenerator
  alias RailswitchBackend.Repo
  alias RailswitchBackendWeb.SdkSocket

  setup do
    user = generate(AccountsGenerator.user())
    org = generate(OrgsGenerator.organization(actor: user))
    project = generate(FlagsGenerator.project(tenant: org.id))

    environment =
      generate(FlagsGenerator.environment(tenant: org.id, project_id: project.id))

    api_key = generate(FlagsGenerator.api_key(tenant: org.id, environment_id: environment.id))

    %{
      user: user,
      org: org,
      environment: environment,
      api_key: api_key,
      plaintext_key: api_key.__metadata__.plaintext_api_key
    }
  end

  describe "connect/3" do
    test "connects with a valid API key and assigns the environment context", ctx do
      assert {:ok, socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})
      assert socket.assigns.environment_id == ctx.environment.id
      assert socket.assigns.organization_id == ctx.org.id
      assert socket.assigns.api_key_id == ctx.api_key.id
      refute Map.has_key?(socket.assigns, :project_id)
    end

    test "assigns the key type of a server key", ctx do
      {:ok, socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})

      assert socket.assigns.key_type == :server
    end

    test "assigns the key type of a client key", ctx do
      client_key =
        generate(
          FlagsGenerator.api_key(
            tenant: ctx.org.id,
            environment_id: ctx.environment.id,
            type: :client
          )
        )

      {:ok, socket} =
        connect(SdkSocket, %{"api_key" => client_key.__metadata__.plaintext_api_key})

      assert socket.assigns.key_type == :client
    end

    test "skips updating last_used when the key was used recently", ctx do
      recent = DateTime.utc_now() |> DateTime.add(-10, :second) |> DateTime.truncate(:second)

      Repo.update_all(
        from(k in EnvironmentApiKey, where: k.id == ^ctx.api_key.id),
        set: [last_used: recent]
      )

      {:ok, _socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})

      api_key =
        Flags.get_environment_api_key_by_id!(ctx.api_key.id, tenant: ctx.org.id, actor: ctx.user)

      assert api_key.last_used == recent
    end

    test "updates last_used again once it is stale", ctx do
      stale = DateTime.utc_now() |> DateTime.add(-120, :second) |> DateTime.truncate(:second)

      Repo.update_all(
        from(k in EnvironmentApiKey, where: k.id == ^ctx.api_key.id),
        set: [last_used: stale]
      )

      {:ok, _socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})

      api_key =
        Flags.get_environment_api_key_by_id!(ctx.api_key.id, tenant: ctx.org.id, actor: ctx.user)

      assert DateTime.after?(api_key.last_used, stale)
    end

    test "refuses connection without an API key" do
      assert :error = connect(SdkSocket, %{})
    end

    test "refuses connection with a garbage API key" do
      assert :error = connect(SdkSocket, %{"api_key" => "railswitch_not_a_real_key"})
    end

    test "refuses connection with a deleted API key", ctx do
      :ok = Flags.delete_environment_api_key!(ctx.api_key, tenant: ctx.org.id, actor: ctx.user)

      assert :error = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})
    end

    test "marks the API key as used", ctx do
      assert ctx.api_key.last_used == nil

      {:ok, _socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})

      api_key =
        Flags.get_environment_api_key_by_id!(ctx.api_key.id, tenant: ctx.org.id, actor: ctx.user)

      assert %DateTime{} = api_key.last_used
    end

    test "does not mark the API key as used when the connection is refused", ctx do
      :error = connect(SdkSocket, %{"api_key" => "railswitch_not_a_real_key"})

      api_key =
        Flags.get_environment_api_key_by_id!(ctx.api_key.id, tenant: ctx.org.id, actor: ctx.user)

      assert api_key.last_used == nil
    end
  end

  describe "id/1" do
    test "is keyed by the API key id so key deletion can force a disconnect", ctx do
      {:ok, socket} = connect(SdkSocket, %{"api_key" => ctx.plaintext_key})

      assert SdkSocket.id(socket) == "api_key:#{ctx.api_key.id}"
    end
  end
end
