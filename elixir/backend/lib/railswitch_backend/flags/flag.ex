defmodule RailswitchBackend.Flags.Flag do
  @moduledoc false
  use Ash.Resource,
    otp_app: :railswitch_backend,
    domain: RailswitchBackend.Flags,
    extensions: [AshGraphql.Resource],
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias RailswitchBackend.Orgs.Validations.RelationshipInTenant

  graphql do
    type :flag
  end

  postgres do
    table "flags"
    repo RailswitchBackend.Repo

    references do
      reference :organization, on_delete: :delete
      reference :project, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    read :get_by_name do
      get? true

      argument :project_name, :string, allow_nil?: false
      argument :flag_name, :string, allow_nil?: false

      filter expr(
               name == ^arg(:flag_name) and
                 project.name == ^arg(:project_name)
             )
    end

    create :create do
      accept [:name, :client_visible]

      argument :project_id, :uuid, allow_nil?: false

      validate {RelationshipInTenant, relationships: [:project]}

      change set_attribute(:project_id, arg(:project_id))
      change {RailswitchBackend.Flags.Changes.CreateFlagEnvironments, type: :flag}
    end

    update :update do
      accept [:client_visible]
      require_atomic? false
    end
  end

  policies do
    policy always() do
      description "Only members of the owning organization can act on flags"
      forbid_unless RailswitchBackend.Orgs.Checks.ActorInTenant
      authorize_if expr(exists(organization.accepted_memberships, user_id == ^actor(:id)))
    end
  end

  pub_sub do
    module RailswitchBackendWeb.Endpoint
    prefix "flags"

    publish :update, [:project_id], load: [flag_environments: [:environment_id, :rules]]
    publish :destroy, [:project_id]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :ci_string do
      allow_nil? false

      constraints casing: :lower,
                  trim?: true,
                  match: RailswitchBackend.AttributeRegexes.lowercase_letters_and_underscores()

      public? true
    end

    attribute :client_visible, :boolean do
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, RailswitchBackend.Orgs.Organization do
      allow_nil? false
    end

    belongs_to :project, RailswitchBackend.Flags.Project do
      allow_nil? false
      public? true
    end

    has_many :flag_environments, RailswitchBackend.Flags.FlagEnvironment do
      public? true
    end
  end

  identities do
    identity :unique_name, [:project_id, :name],
      field_names: [:name],
      message: "A flag with this name already exists in this project"
  end
end
