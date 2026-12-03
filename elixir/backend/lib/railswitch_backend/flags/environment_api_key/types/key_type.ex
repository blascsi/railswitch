defmodule RailswitchBackend.Flags.EnvironmentApiKey.Types.ApiKeyType do
  @moduledoc false
  use Ash.Type.Enum, values: [:server, :client]

  def graphql_type(_), do: :environment_api_key_type
end
