defmodule RailswitchBackend.Flags.PubSubTest do
  @moduledoc """
  Tests for the Ash pub_sub notifier configuration on the Flags resources.

  These broadcasts are the internal topics consumed by the SDK websocket
  channels (and, for `api_key:<id>` / `"disconnect"`, by Phoenix socket
  transports directly).
  """
  use RailswitchBackend.DataCase, async: true

  import Ash.Generator

  alias Ash.Notifier.Notification
  alias Phoenix.Socket.Broadcast
  alias RailswitchBackend.AccountsGenerator
  alias RailswitchBackend.Flags
  alias RailswitchBackend.Flags.FlagEnvironment.Defaults
  alias RailswitchBackend.FlagsGenerator
  alias RailswitchBackend.Orgs
  alias RailswitchBackend.OrgsGenerator

  setup do
    user = generate(AccountsGenerator.user())
    org = generate(OrgsGenerator.organization(actor: user))
    project = generate(FlagsGenerator.project(tenant: org.id))

    environment =
      generate(FlagsGenerator.environment(tenant: org.id, project_id: project.id, name: "production"))

    %{user: user, org: org, project: project, environment: environment}
  end

  defp subscribe(topic), do: :ok = Phoenix.PubSub.subscribe(RailswitchBackend.PubSub, topic)

  defp create_flag!(ctx, name \\ "checkout") do
    Flags.create_flag!(%{name: name, project_id: ctx.project.id},
      tenant: ctx.org.id,
      actor: ctx.user
    )
  end

  defp flag_environment!(ctx) do
    [flag_environment] =
      Flags.list_flag_environments!(
        query: [filter: [environment_id: ctx.environment.id]],
        tenant: ctx.org.id,
        actor: ctx.user
      )

    flag_environment
  end

  describe "FlagEnvironment publications" do
    test "creating a flag publishes create on the environment topic", ctx do
      subscribe("flag_environments:#{ctx.environment.id}")

      flag = create_flag!(ctx)
      flag_environment = flag_environment!(ctx)

      assert_receive %Broadcast{event: "create", payload: %Notification{data: data}}
      assert data.id == flag_environment.id
      assert data.flag_id == flag.id
      assert data.environment_id == ctx.environment.id
      assert data.rules == Defaults.rules()
      assert data.flag_client_visible == false
      assert to_string(data.flag_name) == "checkout"
    end

    test "updating rules publishes update on the environment topic", ctx do
      _flag = create_flag!(ctx)
      flag_environment = flag_environment!(ctx)
      subscribe("flag_environments:#{ctx.environment.id}")

      Flags.update_flag_environment!(flag_environment, %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      assert_receive %Broadcast{event: "update", payload: %Notification{data: data}}
      assert data.id == flag_environment.id
      assert data.rules == FlagsGenerator.disabled_rules()
      assert to_string(data.flag_name) == "checkout"
      assert data.flag_client_visible == false
    end
  end

  describe "Flag publications" do
    test "updating a flag publishes update on the project topic with flag_environments loaded",
         ctx do
      flag = create_flag!(ctx)
      subscribe("flags:#{ctx.project.id}")

      Flags.update_flag!(flag, %{client_visible: true}, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{event: "update", payload: %Notification{data: data}}
      assert data.id == flag.id
      assert data.client_visible == true
      assert [%{environment_id: env_id}] = data.flag_environments
      assert env_id == ctx.environment.id
    end

    test "destroying a flag publishes destroy on the project topic", ctx do
      flag = create_flag!(ctx)
      subscribe("flags:#{ctx.project.id}")

      Flags.delete_flag!(flag, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{event: "destroy", payload: %Notification{data: data}}
      assert to_string(data.name) == "checkout"
    end
  end

  describe "Environment publications" do
    test "destroying an environment publishes destroy on its topic", ctx do
      subscribe("environments:#{ctx.environment.id}")

      Flags.delete_environment!(ctx.environment, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{event: "destroy", payload: %Notification{}}
    end

    test "destroying an environment disconnects the sockets holding its api keys", ctx do
      api_key =
        generate(FlagsGenerator.api_key(tenant: ctx.org.id, environment_id: ctx.environment.id))

      subscribe("api_key:#{api_key.id}")

      Flags.delete_environment!(ctx.environment, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{event: "disconnect"}
    end
  end

  describe "EnvironmentApiKey publications" do
    test "destroying an api key publishes disconnect on the socket id topic", ctx do
      api_key =
        generate(FlagsGenerator.api_key(tenant: ctx.org.id, environment_id: ctx.environment.id))

      subscribe("api_key:#{api_key.id}")

      Flags.delete_environment_api_key!(api_key, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{event: "disconnect"}
    end
  end

  describe "Project publications" do
    test "destroying a project publishes for each of its children", ctx do
      flag = create_flag!(ctx)

      api_key =
        generate(FlagsGenerator.api_key(tenant: ctx.org.id, environment_id: ctx.environment.id))

      subscribe("environments:#{ctx.environment.id}")
      subscribe("flags:#{ctx.project.id}")
      subscribe("api_key:#{api_key.id}")

      Flags.delete_project!(ctx.project, tenant: ctx.org.id, actor: ctx.user)

      assert_receive %Broadcast{topic: "environments:" <> _, event: "destroy"}

      assert_receive %Broadcast{
        topic: "flags:" <> _,
        event: "destroy",
        payload: %Notification{data: data}
      }

      assert_receive %Broadcast{topic: "api_key:" <> _, event: "disconnect"}
      assert data.id == flag.id
    end
  end

  describe "Organization publications" do
    test "destroying an organization chains the publications through its projects", ctx do
      create_flag!(ctx)

      api_key =
        generate(FlagsGenerator.api_key(tenant: ctx.org.id, environment_id: ctx.environment.id))

      subscribe("environments:#{ctx.environment.id}")
      subscribe("flags:#{ctx.project.id}")
      subscribe("api_key:#{api_key.id}")

      Orgs.delete_organization!(ctx.org, actor: ctx.user)

      assert_receive %Broadcast{topic: "environments:" <> _, event: "destroy"}
      assert_receive %Broadcast{topic: "flags:" <> _, event: "destroy"}
      assert_receive %Broadcast{topic: "api_key:" <> _, event: "disconnect"}
    end
  end
end
