defmodule RailswitchBackendWeb.EnvironmentChannelTest do
  use RailswitchBackendWeb.ChannelCase, async: true

  import Ash.Generator

  alias RailswitchBackend.AccountsGenerator
  alias RailswitchBackend.Flags
  alias RailswitchBackend.Flags.FlagEnvironment.Defaults
  alias RailswitchBackend.FlagsGenerator
  alias RailswitchBackend.OrgsGenerator
  alias RailswitchBackendWeb.SdkSocket

  setup do
    user = generate(AccountsGenerator.user())
    org = generate(OrgsGenerator.organization(actor: user))
    project = generate(FlagsGenerator.project(tenant: org.id))

    environment =
      generate(FlagsGenerator.environment(tenant: org.id, project_id: project.id, name: "production"))

    api_key = generate(FlagsGenerator.api_key(tenant: org.id, environment_id: environment.id))

    {:ok, socket} = connect(SdkSocket, %{"api_key" => api_key.__metadata__.plaintext_api_key})

    %{user: user, org: org, project: project, environment: environment, socket: socket}
  end

  defp create_flag!(ctx, name, attrs \\ %{}) do
    Flags.create_flag!(Map.merge(%{name: name, project_id: ctx.project.id}, attrs),
      tenant: ctx.org.id,
      actor: ctx.user
    )
  end

  defp join_as_client!(ctx) do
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

    {:ok, reply, socket} = subscribe_and_join(socket, "environment")

    {reply, socket}
  end

  defp flag_environment!(ctx, flag) do
    [flag_environment] =
      Flags.list_flag_environments!(
        query: [filter: [environment_id: ctx.environment.id, flag_id: flag.id]],
        tenant: ctx.org.id,
        actor: ctx.user
      )

    flag_environment
  end

  describe "join" do
    test "replies with the environment's full flag state", ctx do
      flag = create_flag!(ctx, "checkout")
      flag_environment = flag_environment!(ctx, flag)

      Flags.update_flag_environment!(flag_environment, %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      create_flag!(ctx, "search")

      assert {:ok, reply, _socket} = subscribe_and_join(ctx.socket, "environment")

      assert %{flags: flags} = reply

      assert Map.new(flags, fn {name, rules} -> {to_string(name), rules} end) == %{
               "checkout" => FlagsGenerator.disabled_rules(),
               "search" => Defaults.rules()
             }
    end

    test "replies with an empty flag map when the project has no flags", ctx do
      assert {:ok, %{flags: %{}}, _socket} =
               subscribe_and_join(ctx.socket, "environment")
    end

    test "replies with only the key's own environment, not its siblings", ctx do
      staging =
        generate(
          FlagsGenerator.environment(
            tenant: ctx.org.id,
            project_id: ctx.project.id,
            name: "staging"
          )
        )

      flag = create_flag!(ctx, "checkout")

      [staging_flag_environment] =
        Flags.list_flag_environments!(
          query: [filter: [environment_id: staging.id, flag_id: flag.id]],
          tenant: ctx.org.id,
          actor: ctx.user
        )

      Flags.update_flag_environment!(
        staging_flag_environment,
        %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      assert {:ok, %{flags: flags}, _socket} = subscribe_and_join(ctx.socket, "environment")

      assert Map.new(flags, fn {name, rules} -> {to_string(name), rules} end) == %{
               "checkout" => Defaults.rules()
             }
    end
  end

  describe "event forwarding" do
    setup ctx do
      {:ok, _reply, socket} = subscribe_and_join(ctx.socket, "environment")
      %{socket: socket}
    end

    test "pushes flag_created when a flag is created", ctx do
      create_flag!(ctx, "checkout")

      default_rules = Defaults.rules()
      assert_push "flag_created", %{flag: name, rules: ^default_rules}
      assert to_string(name) == "checkout"
    end

    test "pushes flag_updated when a flag environment's rules change", ctx do
      flag = create_flag!(ctx, "checkout")
      flag_environment = flag_environment!(ctx, flag)

      Flags.update_flag_environment!(flag_environment, %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      disabled_rules = FlagsGenerator.disabled_rules()
      assert_push "flag_updated", %{flag: name, rules: ^disabled_rules}
      assert to_string(name) == "checkout"
    end

    test "pushes flag_deleted when the flag itself is destroyed", ctx do
      flag = create_flag!(ctx, "checkout")

      Flags.delete_flag!(flag, tenant: ctx.org.id, actor: ctx.user)

      assert_push "flag_deleted", %{flag: name}
      assert to_string(name) == "checkout"
    end

    test "pushes nothing to a server key when a flag's visibility changes", ctx do
      flag = create_flag!(ctx, "checkout")
      assert_push "flag_created", %{}

      flag =
        Flags.update_flag!(flag, %{client_visible: true}, tenant: ctx.org.id, actor: ctx.user)

      Flags.update_flag!(flag, %{client_visible: false}, tenant: ctx.org.id, actor: ctx.user)

      refute_push "flag_created", %{}
      refute_push "flag_deleted", %{}
    end

    test "does not push events from other environments", ctx do
      generate(
        FlagsGenerator.environment(
          tenant: ctx.org.id,
          project_id: ctx.project.id,
          name: "staging"
        )
      )

      flag = create_flag!(ctx, "checkout")
      assert_push "flag_created", %{flag: name}
      assert to_string(name) == "checkout"

      [staging_flag_environment] =
        [query: [filter: [flag_id: flag.id]], tenant: ctx.org.id, actor: ctx.user]
        |> Flags.list_flag_environments!()
        |> Enum.reject(&(&1.environment_id == ctx.environment.id))

      Flags.update_flag_environment!(
        staging_flag_environment,
        %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      refute_push "flag_updated", %{}
    end

    test "pushes environment_deleted and stops when the environment is destroyed", ctx do
      Process.flag(:trap_exit, true)
      ref = Process.monitor(ctx.socket.channel_pid)

      Flags.delete_environment!(ctx.environment, tenant: ctx.org.id, actor: ctx.user)

      assert_push "environment_deleted", %{}
      assert_receive {:DOWN, ^ref, :process, _pid, :shutdown}
    end

    test "pushes environment_deleted and stops when the project is destroyed", ctx do
      Process.flag(:trap_exit, true)
      ref = Process.monitor(ctx.socket.channel_pid)

      Flags.delete_project!(ctx.project, tenant: ctx.org.id, actor: ctx.user)

      assert_push "environment_deleted", %{}
      assert_receive {:DOWN, ^ref, :process, _pid, :shutdown}
    end
  end

  describe "client keys" do
    test "pushes flag_created with the current rules when a flag becomes visible", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "checkout")

      Flags.update_flag_environment!(
        flag_environment!(ctx, flag),
        %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      Flags.update_flag!(flag, %{client_visible: true}, tenant: ctx.org.id, actor: ctx.user)

      disabled_rules = FlagsGenerator.disabled_rules()
      assert_push "flag_created", %{flag: name, rules: ^disabled_rules}
      assert to_string(name) == "checkout"
    end

    test "pushes flag_deleted when a flag becomes hidden", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "checkout", %{client_visible: true})

      Flags.update_flag!(flag, %{client_visible: false}, tenant: ctx.org.id, actor: ctx.user)

      assert_push "flag_deleted", %{flag: name}
      assert to_string(name) == "checkout"
    end

    test "pushes nothing when an update leaves a hidden flag hidden", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "internal")

      Flags.update_flag!(flag, %{client_visible: false}, tenant: ctx.org.id, actor: ctx.user)

      refute_push "flag_deleted", %{}
    end

    test "join replies with only the client-visible flags", ctx do
      create_flag!(ctx, "checkout", %{client_visible: true})
      create_flag!(ctx, "internal")

      {%{flags: flags}, _socket} = join_as_client!(ctx)

      assert Enum.map(flags, fn {name, _rules} -> to_string(name) end) == ["checkout"]
    end

    test "pushes flag_created for a visible flag", ctx do
      join_as_client!(ctx)

      create_flag!(ctx, "checkout", %{client_visible: true})

      assert_push "flag_created", %{flag: name}
      assert to_string(name) == "checkout"
    end

    test "does not push flag_created for a hidden flag", ctx do
      join_as_client!(ctx)

      create_flag!(ctx, "internal")

      refute_push "flag_created", %{}
    end

    test "pushes flag_updated for a visible flag", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "checkout", %{client_visible: true})

      Flags.update_flag_environment!(
        flag_environment!(ctx, flag),
        %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      disabled_rules = FlagsGenerator.disabled_rules()
      assert_push "flag_updated", %{flag: name, rules: ^disabled_rules}
      assert to_string(name) == "checkout"
    end

    test "does not push flag_updated for a hidden flag", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "internal")

      Flags.update_flag_environment!(
        flag_environment!(ctx, flag),
        %{rules: FlagsGenerator.disabled_rules()},
        tenant: ctx.org.id,
        actor: ctx.user
      )

      refute_push "flag_updated", %{}
    end

    test "pushes flag_deleted for a visible flag", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "checkout", %{client_visible: true})

      Flags.delete_flag!(flag, tenant: ctx.org.id, actor: ctx.user)

      assert_push "flag_deleted", %{flag: name}
      assert to_string(name) == "checkout"
    end

    test "does not push flag_deleted for a hidden flag", ctx do
      join_as_client!(ctx)
      flag = create_flag!(ctx, "internal")

      Flags.delete_flag!(flag, tenant: ctx.org.id, actor: ctx.user)

      refute_push "flag_deleted", %{}
    end

    test "pushes only the visible flag's events when both change", ctx do
      join_as_client!(ctx)

      hidden = create_flag!(ctx, "internal")
      visible = create_flag!(ctx, "checkout", %{client_visible: true})

      for flag <- [hidden, visible] do
        Flags.update_flag_environment!(
          flag_environment!(ctx, flag),
          %{rules: FlagsGenerator.disabled_rules()},
          tenant: ctx.org.id,
          actor: ctx.user
        )

        Flags.delete_flag!(flag, tenant: ctx.org.id, actor: ctx.user)
      end

      for event <- ["flag_created", "flag_updated", "flag_deleted"] do
        assert_push ^event, %{flag: name}
        assert to_string(name) == "checkout"
      end

      refute_push _event, %{}
    end
  end

  describe "unexpected messages" do
    setup ctx do
      {:ok, _reply, socket} = subscribe_and_join(ctx.socket, "environment")
      %{socket: socket}
    end

    test "ignores pushes from the client", ctx do
      push(ctx.socket, "unsupported", %{"some" => "payload"})

      create_flag!(ctx, "checkout")

      assert_push "flag_created", %{flag: name}
      assert to_string(name) == "checkout"
    end

    test "ignores internal events it does not forward", ctx do
      send(
        ctx.socket.channel_pid,
        %Phoenix.Socket.Broadcast{
          topic: "flags:#{ctx.project.id}",
          event: "unknown",
          payload: nil
        }
      )

      create_flag!(ctx, "checkout")

      assert_push "flag_created", %{flag: name}
      assert to_string(name) == "checkout"
    end
  end
end
