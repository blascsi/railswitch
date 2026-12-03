defmodule RailswitchBackend.Flags.EnvironmentApiKey.Changes.GenerateTypedApiKey do
  @moduledoc """
  Generates the API key with the correct prefix, based on it's type.
  """

  use Ash.Resource.Change

  alias AshAuthentication.Strategy.ApiKey.GenerateApiKey

  @prefixes %{server: :rs, client: :rsc}

  @impl true
  def change(changeset, _opts, context) do
    case Map.fetch(@prefixes, Ash.Changeset.get_attribute(changeset, :type)) do
      {:ok, prefix} ->
        GenerateApiKey.change(changeset, [prefix: prefix, hash: :api_key_hash], context)

      :error ->
        changeset
    end
  end
end
